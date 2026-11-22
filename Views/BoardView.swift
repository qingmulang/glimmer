import SwiftUI

/// 单击/双击手势协调器：双击到达时取消尚未执行的单击排除，避免误标。
final class TapCoordinator: ObservableObject {
    private var pendingWork: DispatchWorkItem?
    private var lastCell: GridCell?

    func tap(_ cell: GridCell, window: Double, single: @escaping () -> Void, double: @escaping () -> Void) {
        if lastCell == cell && pendingWork != nil {
            pendingWork?.cancel()
            pendingWork = nil
            lastCell = nil
            double()
            return
        }
        lastCell = cell
        let work = DispatchWorkItem { [weak self] in
            single()
            self?.pendingWork = nil
            self?.lastCell = nil
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + window, execute: work)
    }

    /// 滑动开始时取消待执行的单击，避免"划过之后又误标起点"
    func cancelPending() {
        pendingWork?.cancel()
        pendingWork = nil
        lastCell = nil
    }
}

/// 棋盘网格容器：不规则区域 + 柔光禁区 + 滑动批量标记 / 单击排除 / 双击放置。
///
/// M9 滑动重做（用户实测：预先标了第 3 格，再从第 1 格划到最后一格，结果全部被取消）：
///  1) 笔画容器从 `Set<GridCell>` 改为「有序数组 + 去重 Set」——Set 转 Array 顺序随机，
///     会导致状态机把「恰好已标记的第 3 格」当成首格，进而把整笔判成反选；
///  2) 状态机语义改为「幂等补标」：只要不是全笔都已标记，一律补成 .crossed；
///  3) 手指快速滑动时 DragGesture 回调会跳过中间格，这里用线段插值补点，保证一划到底不漏格。
struct BoardView: View {
    @ObservedObject var state: GameState
    let glowEnabled: Bool
    let boardSize: CGFloat
    @StateObject private var tap = TapCoordinator()

    /// 当前笔画经过的格子（去重、按手指顺序）
    @State private var strokeCells: [GridCell] = []
    @State private var strokeSeen: Set<GridCell> = []
    /// 上一次采样的手指位置，用于线段插值
    @State private var lastPoint: CGPoint?
    /// 是否正在有效滑动（移动超阈值）
    @State private var isSwiping = false

    private var n: Int { state.size }
    private var spacing: CGFloat { 4 }
    private var safeBoard: CGFloat { boardSize.ffSafe }
    private var cellSize: CGFloat {
        let raw = (safeBoard - spacing * CGFloat(max(0, n - 1))) / CGFloat(max(1, n))
        return raw.ffSafe
    }
    /// 判定为"滑动"而非点击的移动阈值（points）
    private let swipeThreshold: CGFloat = 10

    private func forbidden(at r: Int, _ c: Int) -> (strong: Bool, weak: Bool) {
        var strong = false, weak = false
        for i in 0..<n {
            for j in 0..<n where state.marks[i][j] == .fly {
                if abs(i - r) <= 1 && abs(j - c) <= 1 { strong = true }
                if i == r || j == c || state.puzzle.regions[i][j] == state.puzzle.regions[r][c] { weak = true }
            }
        }
        return (strong, weak)
    }

    /// 坐标 → 格子索引（棋盘局部坐标，钳制到边界）
    private func cell(at point: CGPoint) -> GridCell? {
        let step = max(1, cellSize + spacing)
        let col = Int(point.x.ffSafe / step)
        let row = Int(point.y.ffSafe / step)
        guard row >= 0, row < n, col >= 0, col < n else { return nil }
        return GridCell(row: row, col: col)
    }

    /// 沿手指轨迹插值采样：以 0.35 个格距为步长，快速滑动也不漏中间格
    private func appendStroke(from a: CGPoint, to b: CGPoint) {
        let stride = max(1, (cellSize + spacing) * 0.35)
        let dist = hypot(b.x - a.x, b.y - a.y)
        let count = max(1, Int(ceil(dist.ffSafe / stride)))
        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            if let c = cell(at: p), state.marks[c.row][c.col] != .fly,
               strokeSeen.insert(c).inserted {
                strokeCells.append(c)
            }
        }
    }

    /// 整笔是否会被解释为「擦除」：仅当经过的格子全都已标记
    private var strokeWillErase: Bool {
        let valid = strokeCells.filter { state.marks[$0.row][$0.col] != .fly }
        guard !valid.isEmpty else { return false }
        return valid.allSatisfy { state.marks[$0.row][$0.col] == .crossed }
    }

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(0..<n, id: \.self) { r in
                HStack(spacing: spacing) {
                    ForEach(0..<n, id: \.self) { c in
                        let cell = GridCell(row: r, col: c)
                        let f = forbidden(at: r, c)
                        CellView(
                            mark: state.marks[r][c],
                            regionID: state.puzzle.regions[r][c],
                            isStrongForbidden: f.strong,
                            isWeakForbidden: f.weak,
                            isConflict: state.conflictCells.contains(cell),
                            isStrokePreview: isSwiping && strokeCells.contains(cell) && state.marks[r][c] != .fly,
                            isStrokeErasePreview: strokeWillErase,
                            glowEnabled: glowEnabled,
                            size: cellSize
                        )
                        .onTapGesture {
                            guard !isSwiping else { return }
                            tap.tap(cell, window: TuneConfig.shared.doubleTapWindow,
                                    single: { state.toggleCross(at: cell) },
                                    double: { state.placeFly(at: cell) })
                        }
                    }
                }
            }
        }
        .frame(width: safeBoard, height: safeBoard)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: swipeThreshold, coordinateSpace: .local)
                .onChanged { value in
                    if !isSwiping {
                        tap.cancelPending()
                        isSwiping = true
                        strokeCells = []
                        strokeSeen = []
                        lastPoint = value.startLocation
                    }
                    let from = lastPoint ?? value.startLocation
                    appendStroke(from: from, to: value.location)
                    lastPoint = value.location
                }
                .onEnded { _ in
                    if isSwiping, !strokeCells.isEmpty {
                        Haptics.tick()                       // 一笔完成的轻确认，不抢落子的双层触感
                        state.markStroke(strokeCells)        // 整笔一次提交，撤销一步还原
                    }
                    strokeCells = []
                    strokeSeen = []
                    lastPoint = nil
                    isSwiping = false
                }
        )
    }
}
