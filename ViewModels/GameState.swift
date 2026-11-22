import Foundation
import SwiftUI

/// 单局游戏状态机（对应方案 11.2）。
/// 夜色值主线软应用：随时间上升只影响星级，不阻断、不失败。
@MainActor
final class GameState: ObservableObject {

    let puzzle: Puzzle
    let isDaily: Bool
    /// M38：竞速关——带倒计时、超时不失败只降星。
    let isTimed: Bool
    let size: Int
    /// 竞速关的限时秒数（= 3 星时间预算）；非竞速关为 nil。UI 据此显示倒计时。
    let timeLimit: Double?

    /// M38 三星预算（绝对秒数，不随 tune.v2.nightPace 漂移）：
    /// 快档内、零失误才 3 星；每错一次降一档；通关保底 1 星。
    static func starBudget(for size: Int) -> (three: Double, two: Double) {
        switch size {
        case 6:  return (90, 180)
        case 7:  return (180, 330)
        default: return (300, 540)
        }
    }

    /// 每格标记
    @Published private(set) var marks: [[CellMark]]
    /// 冲突闪红的格子（短暂显示后清除）
    @Published var conflictCells: Set<GridCell> = []
    /// 剩余心数
    @Published private(set) var hearts = 3
    /// 扣心动画触发计数（每次扣心 +1，View 据此播放心碎抖动）
    @Published private(set) var heartPulse = 0
    /// 失败过场中（3 心耗尽，萤火熄灭动画期间为 true，遮住棋盘）
    @Published private(set) var isFailing = false
    /// 夜色值 0→100
    @Published private(set) var nightLevel: Double = 0
    /// 已用秒数
    @Published private(set) var elapsed: Double = 0
    /// 历史操作栈（用于撤销）
    @Published private(set) var undoStack: [BoardAction] = []
    /// 当前 L1 提示文案（可选）
    /// M49：改为 LocalizedStringKey —— 原来是 String，运行时拼中文，
    /// Text(变量) 走 verbatim，en/es/fr 下提示气泡漏中文。
    @Published var hintText: LocalizedStringKey? = nil
    /// 结算结果（非 nil 表示本局结束）
    @Published private(set) var result: GameResult? = nil

    private var timer: Timer?
    private var startTime: Date = Date()
    /// 已累计的计时（切后台/接电话时暂停）。旧版 resume() 直接重设 startTime，
    /// 导致回前台后「已用时间」从 0 重新算、夜色条倒退——那是把暂停做成了重开。
    private var accumulated: Double = 0
    private var solved = false
    private var mistakes = 0
    /// 冲突态版本号：连续点错时，只有最后一次的延时清理有权清掉红 ✕。
    /// 旧实现每次都起一个 Task 各自清空，第 2 次点错会被第 1 次的 Task 提前抹掉。
    private var conflictToken = 0
    /// 唯一解坐标集合（M5：对错直接对照题库唯一解，零误判、零计算开销）
    private let solutionSet: Set<GridCell>

    /// 夜色值走满的基准时长（秒），按尺寸给；主线纯计分用。
    /// 从 TuneConfig 读取，真机试玩可调（M3）。
    private let nightDuration: Double

    init(puzzle: Puzzle, isDaily: Bool = false, isTimed: Bool = false) {
        self.puzzle = puzzle
        self.isDaily = isDaily
        self.isTimed = isTimed
        self.size = puzzle.size
        self.timeLimit = isTimed ? Self.starBudget(for: puzzle.size).three : nil
        self.marks = Array(repeating: Array(repeating: .empty, count: puzzle.size), count: puzzle.size)
        self.nightDuration = TuneConfig.shared.nightDuration(for: puzzle.size)
        self.solutionSet = Set(puzzle.solutionCells)
    }

    // MARK: - 生命周期

    func start() {
        guard timer == nil else { return }
        startTime = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func pause() {
        guard timer != nil else { return }
        accumulated = elapsed
        timer?.invalidate()
        timer = nil
    }
    func resume() { start() }

    private func tick() {
        guard result == nil else { return }
        elapsed = accumulated + Date().timeIntervalSince(startTime)
        nightLevel = min(100, elapsed / nightDuration * 100)
    }

    deinit { timer?.invalidate() }

    // MARK: - 玩家操作

    /// 单击格：单格切换「此处不可能」（可撤销）。保留作为精确取消某一格的入口。
    func toggleCross(at cell: GridCell) {
        guard result == nil, marks[cell.row][cell.col] != .fly else { return }
        let before = marks[cell.row][cell.col]
        let after: CellMark = before == .crossed ? .empty : .crossed
        marks[cell.row][cell.col] = after
        undoStack.append(.cross(cell: cell, from: before, to: after))
        hintText = nil
    }

    /// 滑动批量标记（M9 语义重做）：手指划过的格子一律「补标」为 .crossed，已标记的保持不变。
    ///
    /// 用户实测缺陷：预先标了第 3 格，再从第 1 格划到最后一格，结果整行全被取消。
    /// 旧实现有两个问题：① BoardView 用 Set 存笔画、转 Array 顺序随机，
    /// 状态机却「由首格决定整笔目标态」，随机到已标记格就把整笔判成反选；
    /// ② 批量标记本身不该是 toggle —— 玩家一划到底的意图是「把这一片都排掉」，不是切换。
    /// 现在：只有「整笔所有格子都已标记」才解释为擦除笔（保留批量清除能力），
    /// 其余一律幂等补标；整笔仍压一条 undo 记录，撤销一步还原。
    func markStroke(_ cells: [GridCell]) {
        guard result == nil else { return }
        let valid = cells.filter { marks[$0.row][$0.col] != .fly }
        guard !valid.isEmpty else { return }
        let erasing = valid.allSatisfy { marks[$0.row][$0.col] == .crossed }
        let target: CellMark = erasing ? .empty : .crossed

        var changes: [(cell: GridCell, from: CellMark, to: CellMark)] = []
        var seen = Set<GridCell>()
        for cell in valid {
            guard seen.insert(cell).inserted else { continue }
            let before = marks[cell.row][cell.col]
            if before != target {
                changes.append((cell, before, target))
                marks[cell.row][cell.col] = target
            }
        }
        guard !changes.isEmpty else { return }
        undoStack.append(.stroke(changes))
        hintText = nil
    }

    /// 双击格：放置萤火虫。M5 起直接对照题库唯一解——对则落子，错则该格红色 ✕ + 扣心。
    /// 题库为唯一解，故"是否与解一致"与"是否导致死局"完全等价，但对照法零计算、零误判。
    func placeFly(at cell: GridCell) {
        guard result == nil, marks[cell.row][cell.col] != .fly else { return }
        if solutionSet.contains(cell) {
            undoStack.append(.fly(cell: cell, from: marks[cell.row][cell.col]))
            marks[cell.row][cell.col] = .fly
            hintText = nil
            conflictToken += 1
            conflictCells = []

            // M7 落子反馈分层（资深 PM 判断：按"局内 / 局末"分级，避免感官轰炸）
            // · 普通落子：双层轻触感（落定+合翅）+ 格子内微动效，音效默认关、玩家可开
            // · 最后一子：让位给通关仪式——不播落子音、不播双层触感。
            //   通关成功触感由 GameView.onChange(result) 统一播一次，此处不能重复触发。
            //   这样 6–8 次落子形成「轻轻落定 ×N → 一记通关确认」的节奏递进。
            let flyCount = marks.flatMap { $0 }.filter { $0 == .fly }.count
            if flyCount < size {
                Haptics.place()
                // M11：总开关的判断统一收进 SoundEngine.play()，这里不再重复判断
                SoundEngine.shared.play(.place)
            }
            checkWin()
        } else {
            // M14 放错：反馈全部就地收敛到这个格子 —— 红 ✕ + 重警告触感 + 扣心 + 错误音效。
            // 底部红色横幅已删除：① 视觉太重；② 横幅移除时的布局动画会带动棋盘上下抖动。
            // 音效与触感同点触发，走全局开关，静音键/关音效时仍有红 ✕ 与心数变化兜底。
            Haptics.conflict()
            SoundEngine.shared.play(.conflict)
            hearts -= 1
            heartPulse += 1
            mistakes += 1
            conflictCells = [cell]
            conflictToken += 1
            let token = conflictToken
            // 红 ✕ 现在是错误的唯一视觉载体，需要比旧版「横幅 + 红闪」双载体更长的驻留时间；
            // TuneConfig 旧默认 0.45s 偏短，这里保底 0.62s。
            var flash = max(TuneConfig.shared.conflictFlash, 0.62)
            #if DEBUG
            // 回归截图用：把红 ✕ 钉住，避免 0.62s 闪完导致截不到。
            // M15 起优先读场景实验室的开关（simctl 环境变量转发本机实测失效）；
            // 旧环境变量钩子保留，便于 CI 等其他环境继续使用。
            if DebugLab.shared.holdConflict ||
                ProcessInfo.processInfo.environment["FF_DEBUG_HOLD_CONFLICT"] == "1" {
                flash = 6.0
            }
            #endif
            let flashNs = UInt64(flash * 1_000_000_000)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: flashNs)
                guard self.conflictToken == token else { return }
                self.conflictCells = []
            }
            if hearts <= 0 {
                // 3 心耗尽：不瞬间跳结算，先播"萤火熄灭"过场（1.4s）再结算
                failWithCurtain()
            }
        }
    }

    /// 失败过场：锁定交互 → 渐暗 → 延迟后结算。给玩家明确的"失败"情绪落点。
    private func failWithCurtain() {
        isFailing = true
        pause()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            self.finish()
        }
    }

    /// 冲突检测：同行/列/区已有 Fly，或八邻域有 Fly。
    private func conflictSet(for cell: GridCell) -> Set<GridCell> {
        var conflicts = Set<GridCell>()
        for r in 0..<size {
            for c in 0..<size {
                guard marks[r][c] == .fly else { continue }
                let sameRow = r == cell.row
                let sameCol = c == cell.col
                let sameRegion = puzzle.regions[r][c] == puzzle.regions[cell.row][cell.col]
                let adjacent = abs(r - cell.row) <= 1 && abs(c - cell.col) <= 1
                if sameRow || sameCol || sameRegion || adjacent {
                    conflicts.insert(GridCell(row: r, col: c))
                }
            }
        }
        return conflicts
    }

    /// 撤销一步（批量标记作为一条记录整体还原）。
    func undo() {
        guard result == nil, let action = undoStack.popLast() else { return }
        switch action {
        case .cross(let cell, let from, _):
            marks[cell.row][cell.col] = from
        case .stroke(let changes):
            for change in changes.reversed() {
                marks[change.cell.row][change.cell.col] = change.from
            }
        case .fly(let cell, let from):
            marks[cell.row][cell.col] = from
        }
        solved = false
        hintText = nil
        conflictToken += 1
        conflictCells = []
        // M14：撤销是「状态回滚」，视觉上格子变回去但玩家不确定回滚了几步
        // （M9 起整笔标记是一条 undo 记录），用一记极短下行音确认操作边界。
        // 刻意不加触感：避免与错误落子的 .error 重警告触感混在同一层级。
        SoundEngine.shared.play(.undo)
    }

    /// 本局重开。
    func restart() {
        marks = Array(repeating: Array(repeating: .empty, count: size), count: size)
        undoStack = []
        hearts = 3
        heartPulse = 0
        isFailing = false
        elapsed = 0
        nightLevel = 0
        conflictCells = []
        conflictToken += 1
        hintText = nil
        result = nil
        solved = false
        mistakes = 0
        accumulated = 0
        startTime = Date()
    }

    // MARK: - 提示（L1：讲推理思路，不直接落子）

    func showHint() {
        // 优先取 solveSteps 中第一个尚未落子的 place 步骤作为思路提示
        if let step = puzzle.solveSteps.first(where: { $0.type == "place" && marks[$0.cell[0]][$0.cell[1]] != .fly }) {
            let reason = hintReasonText(step.reason)
            // reason 用 NSLocalizedString 查成 String（LocalizedStringKey 类型插值会走
            // deprecated 的 debug-description 路径）；整句仍由 LocalizedStringKey 按
            // 模板「%@——试试看这一处为什么能放萤火虫。」查表，两语各自本地化。
            hintText = "\(reason)——试试看这一处为什么能放萤火虫。"
        } else {
            hintText = "每行、每列、每片区域各一只，且它们不能相邻（连斜角也不行）。"
        }
    }

    /// 返回已本地化的 String，而非 LocalizedStringKey——后者直接插值会触发
    /// `'appendInterpolation' is deprecated`（产生 debug description）。key 三语齐全。
    private func hintReasonText(_ reason: String) -> String {
        switch reason {
        case "T1": return NSLocalizedString("这一行（或列、区域）只剩下唯一的位置可以放了", comment: "")
        case "T2": return NSLocalizedString("这片区域只能落在同一行（或列）上", comment: "")
        case "T3": return NSLocalizedString("几片区域刚好占满了几行，其余位置可以排除", comment: "")
        case "T5": return NSLocalizedString("如果放在别处，会有区域无处可放", comment: "")
        default: return NSLocalizedString("顺着已知条件再排除一下", comment: "")
        }
    }

    // MARK: - 胜利与结算

    private func checkWin() {
        let flyCount = marks.flatMap { $0 }.filter { $0 == .fly }.count
        if flyCount == size && conflictSetOfAll().isEmpty {
            solved = true
            finish()
        }
    }

    private func conflictSetOfAll() -> Set<GridCell> {
        var seen = Set<GridCell>()
        for r in 0..<size {
            for c in 0..<size where marks[r][c] == .fly {
                let cell = GridCell(row: r, col: c)
                if seen.contains(cell) { return [cell] }
                for other in seen {
                    if abs(other.row - r) <= 1 && abs(other.col - c) <= 1 { return [cell, other] }
                }
                seen.insert(cell)
            }
        }
        return []
    }

    private func finish() {
        pause()
        tick()
        let earned = stars(seconds: elapsed, mistakes: mistakes)
        let lvl = Level(id: 0, puzzle: puzzle, stars: earned)
        result = GameResult(level: lvl, stars: solved ? earned : 0,
                            seconds: elapsed, mistakes: mistakes, isDaily: isDaily,
                            isTimed: isTimed)
    }

    /// M38 三星评价（用时 + 失误综合）：
    ///  · 先按绝对用时定基础档：≤3 秒预算=3 档，≤2 预算=2 档，否则 1 档；
    ///  · 每点错一次降一档（失误是主区分器——解谜游戏里"零失误"本身就是技巧）；
    ///  · 通关保底 1 星。旧版只用 nightLevel 百分比 + nightPace=1.6 太松，导致全 3 星。
    ///  竞速关沿用同一口径，只是 UI 多一个倒计时——限时≠额外惩罚，超时自然掉到低档。
    private func stars(seconds: Double, mistakes: Int) -> Int {
        let b = Self.starBudget(for: size)
        let tier = seconds <= b.three ? 3 : (seconds <= b.two ? 2 : 1)
        return max(1, tier - mistakes)
    }

    #if DEBUG
    /// M14 回归：返回一个「不在唯一解里」且尽量靠近棋盘中心的格子，
    /// 用于验证错误落子的红 ✕ / 错误音效 / 无底部横幅 / 棋盘不位移。
    func wrongCellForDebug() -> GridCell? {
        let mid = size / 2
        for ring in 0..<size {
            for r in 0..<size {
                for c in 0..<size {
                    guard max(abs(r - mid), abs(c - mid)) == ring else { continue }
                    let cell = GridCell(row: r, col: c)
                    if !solutionSet.contains(cell) { return cell }
                }
            }
        }
        return nil
    }

    /// 调试用：模拟 3 心耗尽，验证失败过场与失败结算页。
    func failForDebug() {
        hearts = 1
        heartPulse += 1
        mistakes = 3
        let cell = GridCell(row: 0, col: 0)
        let bad = conflictSet(for: cell)
        conflictCells = bad.isEmpty ? [cell] : bad
        hearts = 0
        failWithCurtain()
    }

    /// 调试用：按题库解逐步落子，验证光晕/呼吸/结算渲染链。
    func autoSolveForDebug() {
        let cells = puzzle.solutionCells
        for (i, cell) in cells.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.18) { [weak self] in
                guard let self else { return }
                if self.marks[cell.row][cell.col] != .fly {
                    self.undoStack.append(.fly(cell: cell, from: self.marks[cell.row][cell.col]))
                    self.marks[cell.row][cell.col] = .fly
                }
                if i == cells.count - 1 { self.checkWin() }
            }
        }
    }

    /// 调试用：找一个非解格落子，验证红色 ✕ + 扣心反馈（FF_DEBUG_DEADLOCK）。
    func deadlockForDebug() {
        for r in 0..<size {
            for c in 0..<size {
                let cell = GridCell(row: r, col: c)
                if !puzzle.solutionCells.contains(cell) && conflictSet(for: cell).isEmpty {
                    placeFly(at: cell)
                    return
                }
            }
        }
    }
    #endif

    /// 续命：心数耗尽后由 MockAdService 触发（主线半主动点）。
    func grantExtraHeart() {
        hearts += 1
        // 若是在失败后调用，需要撤销 result 让玩家继续
        if result != nil { result = nil; resume() }
    }
}

enum BoardAction {
    case cross(cell: GridCell, from: CellMark, to: CellMark)
    /// 一笔滑动标记：多个格子的变更，撤销时整体还原
    case stroke([(cell: GridCell, from: CellMark, to: CellMark)])
    case fly(cell: GridCell, from: CellMark)
}
