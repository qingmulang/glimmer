import SwiftUI

extension Notification.Name {
    static let ffOpenRulesGuide = Notification.Name("ff_open_rules_guide")
}

/// M40 / M41 规则新手引导。
///
/// 玩法（与 `GameState.isConflict` 完全一致）：
///  · 每行、每列、每个同色区域恰好一只萤火虫；
///  · 任意萤火虫的八邻域（九宫格）内不能有第二只。
///
/// 设计取向：不写大段文字，用真实棋盘把「哪里能放、哪里不能放」画出来。
/// 前三步讲规则，第四步讲**操作**：M41 起手势与游戏内逐字对齐——
/// 单击 = 标记排除（`.crossed`，可逆）、双击 = 放置萤火虫、判定窗口共用
/// `TuneConfig.doubleTapWindow`。此前第四步是「单击放萤火虫」，与 `BoardView`
/// 相反，用户学完进游戏第一下会得到 ✕，属于负迁移。
///
/// 练习门槛按「可逆操作宽容、不可逆操作严格」分层：标记只要求做过 2 次，
/// 放置才校验四条规则并就近说明踩中哪一条。
///
/// M43 iPad 尺度：GeometryReader 提到最外层，进度条 / 文案 / 棋盘 / 清单 /
/// 按钮共享同一个 `board` 值，列宽 = 棋盘宽（与 GameView M39 同一原则）。
/// 此前只有棋盘有自己的 GeometryReader，其余元素各自 padding，导致
/// 「列宽 720 / 棋盘 460」两套基准打架。尺度参数集中在 `FFGuideLayout`。
///
/// M44 三段式：用户明确要求 iPad / iPhone 两套 UI。M43 把三段拉近成组居中，
/// 在 13" 上仍是「一坨内容 + 上下各 200pt 空洞」。现改为顶部块贴顶、底部块
/// 贴底、棋盘保持 560pt 居中，两个弹性 Spacer 撑开，字号与间距按 regular 档
/// 放大。分叉只在外层 VStack 排布；子组件、手势、状态、本地化全部共享。
/// compact 分支逐项照搬 M41 / M43 数值，iPhone 逐像素不变。
///
/// M45 横向贴边：M43 的「column = board」把整页横向也锁进 560pt 中间列，
/// M44 只解了垂直。现把两个基准解耦——棋盘仍是 560pt 居中视觉锚，
/// 顶部 / 底部信息块改由 `FFGuideLayout.regularInfoWidth(width)` 按屏宽
/// 撑到左右边界（边距 28~64pt 随屏宽收敛），与 iPhone 参照一致。
struct RulesGuideView: View {
    @ObservedObject var profile: PlayerProfile
    let onDone: () -> Void

    @Environment(\.horizontalSizeClass) private var hSize
    @State private var step = 0
    @State private var flies: Set<Int> = [1]          // 练习页初始萤火虫 (0,1) → id 1
    /// M41：单击标记的排除格。游戏内单击是 `.crossed`，不是放萤火虫。
    @State private var crossed: Set<Int> = []
    @State private var wrongCell: Int? = nil
    @State private var feedback: LocalizedStringKey? = nil
    @State private var solved = false
    #if FF_SHOT
    /// 截图自动化：0~3 跳到对应步骤，4 = 第 4 步的「已完成」态。正式包不编译。
    @AppStorage("ff_guide_shot_step") private var shotStep = 0
    #endif

    private let totalSteps = 4
    /// 4×4 的一个合法解：(0,1) (1,3) (2,0) (3,2) —— 行列区各一只且互不相邻。
    private let solution: Set<Int> = [1, 7, 8, 14]
    /// 练习门槛：标记 2 格 + 双击放下 1 只。可逆操作只要求「做过」，放置才校验规则。
    private let markGoal = 2

    private var isRegular: Bool { FFAdapt.isRegular(hSize) }
    private var markDone: Bool { crossed.count >= markGoal }
    private var canFinish: Bool { markDone && solved }
    private var buttonEnabled: Bool { step < totalSteps - 1 || canFinish }

    private var title: LocalizedStringKey {
        switch step {
        case 0: return "规则一 · 每行每列各一只"
        case 1: return "规则二 · 同色区域各一只"
        case 2: return "规则三 · 九宫格不相邻"
        default: return "换你试试"
        }
    }

    private var detail: LocalizedStringKey {
        switch step {
        case 0: return "每一行、每一列都恰好停着一只萤火虫。先看一个点好的样子——高亮的是同一行与同一列。"
        case 1: return "颜色相同的一整片属于同一块林地，里面也只能有一只。高亮的是同一个色块区域。"
        case 2: return "萤火虫怕挤：上下左右、连斜对角的八格，都不能再落第二只。红框是绝对禁放区。"
        default: return "单击标记排除（再点可取消），双击放下萤火虫。完成下面两步就能开始。"
        }
    }

    private var buttonTitle: LocalizedStringKey {
        if step < totalSteps - 1 { return "下一步" }
        return canFinish ? "开始点灯" : "完成两步后继续"
    }

    /// 第二行清单：有反馈时复用这一行显示，错误红 / 成功金，避免再多占一层高度。
    private var row2Text: LocalizedStringKey {
        if let feedback { return feedback }
        return solved ? "已学会双击放置" : "双击放下第二只萤火虫"
    }

    private var row2Tone: Color {
        if solved { return Theme.glow }
        return feedback != nil ? Theme.strongForbidden : Theme.textPrimary
    }

    var body: some View {
        ZStack {
            Theme.nightTop.ignoresSafeArea()

            // M44：board / column 仍只算一次，两套布局共享同一左右基准。
            GeometryReader { geo in
                let width = geo.size.width.ffSafe
                let height = geo.size.height.ffSafe
                let board = FFGuideLayout.board(width: width, height: height, hSize).ffSafe
                let column = FFGuideLayout.column(width: width, board: board, hSize)
                let backSize = FFGuideLayout.backButton(hSize)
                let radius: CGFloat = isRegular ? 16 : 12

                if isRegular {
                    regularLayout(width: width, board: board,
                                  backSize: backSize, radius: radius)
                } else {
                    compactLayout(board: board, column: column,
                                  backSize: backSize, radius: radius)
                }
            }
        }
        .preferredColorScheme(Theme.mode == .twilight ? .light : .dark)
        .onAppear {
            #if FF_SHOT
            if shotStep >= 4 {
                // 截图钩子：直接呈现「两步都完成」的按钮亮起态，免去做点击模拟。
                step = totalSteps - 1
                crossed = [0, 2]
                flies = [1, 7]
                solved = true
                feedback = "放对了！记住：双击放萤火虫，单击做标记。"
            } else if shotStep > 0 {
                step = shotStep
            }
            #endif
        }
    }

    // MARK: - 两套垂直布局（M44）
    //
    // iPad：顶部信息 / 中间棋盘 / 底部操作分别锚定到屏幕上·中·下，用两个弹性
    //       Spacer 撑开。棋盘保持 M43 的 560pt，不放大也不缩小。
    // iPhone：完整保留 M41 / M43 的紧凑成组 VStack，数值逐项照搬，逐像素不变。
    // 两者复用下面同一批子组件，手势 / 状态 / 本地化只有一份实现。

    private func regularLayout(width: CGFloat, board: CGFloat,
                               backSize: CGSize, radius: CGFloat) -> some View {
        // M45：信息块按屏宽撑到左右边界；棋盘不参与这个宽度，仍是 560pt 居中。
        let info = FFGuideLayout.regularInfoWidth(width)

        return VStack(spacing: 0) {
            // 顶部块：进度点贴左、跳过贴右，标题与说明同步撑开
            VStack(spacing: 0) {
                progressRow(dotSpacing: FFGuideLayout.dotSpacing(hSize),
                            active: FFGuideLayout.dotActive(hSize),
                            dot: FFGuideLayout.dotSize(hSize),
                            skipSize: FFGuideLayout.skipSize(hSize))
                    .frame(width: info)
                    .padding(.top, FFGuideLayout.regularTopInset)
                Color.clear.frame(height: FFGuideLayout.regularProgressGap)
                headline(spacing: FFGuideLayout.headlineSpacing(hSize), horizontal: 0)
                    .frame(width: info)
            }

            Spacer(minLength: FFGuideLayout.regularBoardBreath)

            // 中间棋盘：尺寸不变，垂直居中于剩余空间
            boardBlock(size: board, area: FFGuideLayout.boardArea(board, hSize))

            Spacer(minLength: FFGuideLayout.regularBoardBreath)

            // 底部块：清单 / 返回 / 主按钮的左右端点与顶部块对齐到同一条边界线
            VStack(spacing: 0) {
                checklistBlock(height: FFGuideLayout.checklistHeight(hSize),
                               spacing: FFGuideLayout.checklistSpacing(hSize),
                               inner: 0, outer: 0)
                    .frame(width: info)
                Color.clear.frame(height: FFGuideLayout.regularChecklistGap)
                actionRow(spacing: FFGuideLayout.actionSpacing(hSize),
                          innerSpacing: 10, horizontal: 0,
                          backSize: backSize, radius: radius)
                    .frame(width: info)
                footnote(top: FFGuideLayout.regularFootnoteGap, bottom: 0)
            }
            .padding(.bottom, FFGuideLayout.regularBottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// iPhone：M41 / M43 原排布，逐项照搬，禁止改动任何数值。
    private func compactLayout(board: CGFloat, column: CGFloat,
                               backSize: CGSize, radius: CGFloat) -> some View {
        VStack(spacing: 0) {
            progressRow(dotSpacing: FFSpace.s(7, hSize),
                        active: FFSpace.s(20, hSize),
                        dot: FFSpace.s(7, hSize),
                        skipSize: 13)
                .padding(.horizontal, FFSpace.s(24, hSize))
                .padding(.top, FFSpace.s(16, hSize))

            Spacer(minLength: FFSpace.s(16, hSize))

            headline(spacing: FFSpace.s(10, hSize), horizontal: FFSpace.s(12, hSize))

            Spacer(minLength: FFSpace.s(20, hSize))

            boardBlock(size: board, area: FFGuideLayout.boardArea(board, hSize))

            checklistBlock(height: FFGuideLayout.checklistHeight(hSize),
                           spacing: FFSpace.s(8, hSize),
                           inner: FFSpace.s(8, hSize),
                           outer: FFSpace.s(24, hSize))

            Spacer(minLength: FFSpace.s(8, hSize))

            actionRow(spacing: FFSpace.s(12, hSize), innerSpacing: 8,
                      horizontal: FFSpace.s(24, hSize),
                      backSize: backSize, radius: radius)

            footnote(top: FFSpace.s(12, hSize), bottom: FFSpace.s(24, hSize))
        }
        .frame(width: column)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: - 共享子组件（两套布局复用）

    private func progressRow(dotSpacing: CGFloat, active: CGFloat,
                             dot: CGFloat, skipSize: CGFloat) -> some View {
        HStack {
            HStack(spacing: dotSpacing) {
                ForEach(0..<totalSteps, id: \.self) { i in
                    Capsule()
                        .fill(i == step ? Theme.glowSoft : Theme.textPrimary.opacity(0.18))
                        .frame(width: i == step ? active : dot, height: dot)
                }
            }
            Spacer()
            Button { finish() } label: {
                Text("跳过")
                    .ffFont(skipSize, weight: .medium)
                    .foregroundColor(Theme.textSecondary)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("跳过引导")
        }
    }

    private func headline(spacing: CGFloat, horizontal: CGFloat) -> some View {
        VStack(spacing: spacing) {
            if step == 0 {
                Text("先花一分钟，学会点灯")
                    .ffFont(FFMetric.value(13, 17, hSize), weight: .medium)
                    .foregroundColor(Theme.glowSoft)
            }
            Text(title)
                .ffFont(FFMetric.value(24, 32, hSize), weight: .bold, design: .rounded)
                .foregroundColor(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text(detail)
                .ffFont(FFMetric.value(14, 19, hSize))
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(4)
        }
        .padding(.horizontal, horizontal)
    }

    private func boardBlock(size: CGFloat, area: CGFloat) -> some View {
        GuideBoard(step: step,
                   // 第三步只放一只居中的虫，好让完整八邻域（8 格）都落在棋盘内；
                   // 贴边的虫会少显示 3 格，讲不清「九宫格」。
                   flies: step == 2 ? [5] : (step == 3 ? flies : solution),
                   crossed: step == 3 ? crossed : [],
                   wrongCell: wrongCell, solved: solved, size: size,
                   onSingle: singleTapped,
                   onDouble: doubleTapped)
            .frame(width: size, height: size)
            .frame(height: area, alignment: .center)
            .frame(maxWidth: .infinity)
    }

    /// M41 练习清单：恒定占位，切步骤不抖动（同 M14 的教训）。
    /// 反馈复用第二行，不再单独叠一层，避免棋盘下方越堆越高。
    private func checklistBlock(height: CGFloat, spacing: CGFloat,
                                inner: CGFloat, outer: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if step == totalSteps - 1 {
                VStack(spacing: spacing) {
                    checklistRow(
                        done: markDone,
                        text: markDone ? "已学会单击标记排除" : "单击标记 2 格",
                        tone: markDone ? Theme.glow : Theme.textPrimary,
                        count: markDone ? nil : "\(min(crossed.count, markGoal))/\(markGoal)"
                    )
                    checklistRow(done: solved, text: row2Text, tone: row2Tone, count: nil)
                }
                .padding(.horizontal, inner)
            }
        }
        .frame(height: height)
        .padding(.horizontal, outer)
    }

    private func actionRow(spacing: CGFloat, innerSpacing: CGFloat,
                           horizontal: CGFloat, backSize: CGSize,
                           radius: CGFloat) -> some View {
        HStack(spacing: spacing) {
            if step > 0 {
                Button { withAnimation(.easeInOut(duration: 0.22)) { back() } } label: {
                    Image(systemName: "chevron.left")
                        .ffFont(FFMetric.value(16, 20, hSize), weight: .semibold)
                        .foregroundColor(Theme.textPrimary)
                        .frame(width: backSize.width, height: backSize.height)
                        .background(
                            RoundedRectangle(cornerRadius: radius)
                                .fill(Theme.cardFill)
                                .overlay(RoundedRectangle(cornerRadius: radius)
                                    .stroke(Theme.cardStroke, lineWidth: 1))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一步")
            }

            Button { advance() } label: {
                HStack(spacing: innerSpacing) {
                    Text(buttonTitle)
                    if step < totalSteps - 1 {
                        Image(systemName: "chevron.right")
                    }
                }
                .ffFont(FFMetric.value(16, 21, hSize), weight: .semibold)
                // M41：禁用态不用「主色降透明度」——暗金压到 0.45 会在深蓝底上
                // 变成浑浊橄榄褐、深墨字也几乎读不出。改成诚实的幽灵按钮：
                // 淡玻璃底 + 细描边 + 次要文字，文案直接说明还差什么。
                .foregroundColor(buttonEnabled ? Theme.onAccent : Theme.textSecondary)
                .frame(maxWidth: .infinity,
                       minHeight: FFGuideLayout.primaryButtonHeight(hSize))
                .background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(buttonEnabled ? Theme.glow : Theme.cardFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius)
                        .stroke(buttonEnabled ? Color.clear : Theme.cardStroke, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            // 练习页必须真的完成两步才能进游戏；清单已把「还差什么」写清楚。
            .disabled(step == totalSteps - 1 && !canFinish)
            .animation(.easeInOut(duration: 0.2), value: canFinish)
        }
        .padding(.horizontal, horizontal)
    }

    private func footnote(top: CGFloat, bottom: CGFloat) -> some View {
        Text("随时可以在设置里再看一遍")
            .ffFont(FFMetric.value(11, 15, hSize))
            .foregroundColor(Theme.textSecondary.opacity(0.75))
            .padding(.top, top)
            .padding(.bottom, bottom)
    }

    // MARK: 清单

    private func checklistRow(done: Bool,
                              text: LocalizedStringKey,
                              tone: Color,
                              count: String?) -> some View {
        HStack(spacing: FFSpace.s(9, hSize)) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .ffFont(FFMetric.value(15, 21, hSize), weight: .medium)
                .foregroundColor(done ? Theme.glow : Theme.textSecondary.opacity(0.5))
                .frame(width: FFMetric.value(18, 30, hSize))
            Text(text)
                .ffFont(FFMetric.value(13, 19, hSize), weight: done ? .medium : .regular)
                .foregroundColor(tone)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Spacer(minLength: 4)
            if let count {
                Text(verbatim: count)
                    .font(.system(size: FFMetric.value(12, 17, hSize),
                                  weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .frame(minHeight: FFMetric.value(24, 44, hSize))
    }

    // MARK: 交互

    private func advance() {
        if step < totalSteps - 1 {
            withAnimation(.easeInOut(duration: 0.22)) { step += 1 }
            feedback = nil
            wrongCell = nil
        } else {
            guard canFinish else { return }
            finish()
        }
    }

    private func back() {
        step -= 1
        feedback = nil
        wrongCell = nil
        solved = false
        crossed = []
        flies = [1]
    }

    private func finish() {
        profile.hasSeenRulesGuide = true
        onDone()
    }

    /// 与游戏内完全相同的四条冲突判定，返回踩中的那一条。
    private func conflict(_ r: Int, _ c: Int) -> LocalizedStringKey? {
        for id in flies {
            let fr = id / 4, fc = id % 4
            if fr == r { return "同一行已经有萤火虫了" }
            if fc == c { return "同一列已经有萤火虫了" }
            if (fr / 2) * 2 + fc / 2 == (r / 2) * 2 + c / 2 {
                return "这个色块里已经有萤火虫了"
            }
            if abs(fr - r) <= 1 && abs(fc - c) <= 1 { return "九宫格里不能有第二只" }
        }
        return nil
    }

    /// 单击 = 切换「此处不可能」。与 `GameState.toggleCross` 同语义：可逆、不配音不震。
    private func singleTapped(_ r: Int, _ c: Int) {
        guard step == totalSteps - 1 else { return }
        let id = r * 4 + c
        guard !flies.contains(id) else { return }
        if crossed.contains(id) {
            crossed.remove(id)
        } else {
            crossed.insert(id)
        }
        if !solved {
            feedback = nil
            wrongCell = nil
        }
    }

    /// 双击 = 放置萤火虫。放错只讲原因、不扣心（教学场景不惩罚）。
    private func doubleTapped(_ r: Int, _ c: Int) {
        guard step == totalSteps - 1, !solved else { return }
        let id = r * 4 + c
        guard !flies.contains(id) else { return }
        if let reason = conflict(r, c) {
            wrongCell = id
            feedback = reason
            Haptics.conflict()
            let token = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if wrongCell == token { wrongCell = nil }
                if !solved { feedback = nil }
            }
        } else {
            flies.insert(id)
            crossed.remove(id)
            solved = true
            wrongCell = nil
            feedback = "放对了！记住：双击放萤火虫，单击做标记。"
            Haptics.success()
        }
    }
}

// MARK: - 4×4 示意棋盘
private struct GuideBoard: View {
    let step: Int
    let flies: Set<Int>
    let crossed: Set<Int>
    let wrongCell: Int?
    let solved: Bool
    let size: CGFloat
    let onSingle: (Int, Int) -> Void
    let onDouble: (Int, Int) -> Void

    /// M41：复用游戏内的单击/双击协调器与同一个判定窗口，
    /// 保证引导里练到的手势和进游戏后完全一致（含「双击取消待执行单击」）。
    @StateObject private var tap = TapCoordinator()

    private let spacing: CGFloat = 4
    private var cell: CGFloat { (size - spacing * 3) / 4 }

    private func region(_ r: Int, _ c: Int) -> Int { (r / 2) * 2 + c / 2 }

    /// 每步高亮的对象：行/列、同色区、九宫格禁区。
    private func highlight(_ r: Int, _ c: Int) -> Highlight {
        switch step {
        case 0:  return (r == 0 || c == 1) ? .rowCol : .none
        case 1:  return region(r, c) == 0 ? .region : .none
        case 2:
            // 中心 (1,1)：上下左右 + 四个斜角共 8 格全部可见。
            if r == 1 && c == 1 { return .none }
            return (abs(r - 1) <= 1 && abs(c - 1) <= 1) ? .forbidden : .none
        default: return .none
        }
    }

    private enum Highlight { case none, rowCol, region, forbidden }

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(0..<4, id: \.self) { r in
                HStack(spacing: spacing) {
                    ForEach(0..<4, id: \.self) { c in
                        cellView(r, c)
                    }
                }
            }
        }
    }

    private func cellView(_ r: Int, _ c: Int) -> some View {
        let id = r * 4 + c
        let h = highlight(r, c)
        let isFly = flies.contains(id)
        let isWrong = wrongCell == id
        return ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.regionColors[region(r, c) % Theme.regionColors.count])
            // 色块之间的细缝：让「同一片林地」在视觉上连成一体
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Theme.nightTop.opacity(0.25), lineWidth: 1)

            switch h {
            case .rowCol:
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Theme.glowSoft, lineWidth: 2.5)
            case .region:
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Theme.glowStrong, lineWidth: 2.5)
            case .forbidden:
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Theme.strongForbidden, lineWidth: 2.5)
                Image(systemName: "xmark")
                    .font(.system(size: cell * 0.26, weight: .bold))
                    .foregroundColor(Theme.strongForbidden.opacity(0.85))
            case .none:
                EmptyView()
            }

            if crossed.contains(id) { crossedMark }
            if isFly { flyMark }
            if isWrong {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Theme.strongForbidden, lineWidth: 3)
                Image(systemName: "xmark")
                    .font(.system(size: cell * 0.34, weight: .heavy))
                    .foregroundColor(.white)
            }
            if solved, step == 3, isFly, id != 1 {
                Image(systemName: "checkmark")
                    .font(.system(size: cell * 0.26, weight: .bold))
                    .foregroundColor(Theme.nightDeep)
            }
        }
        .frame(width: cell, height: cell)
        .contentShape(Rectangle())
        .onTapGesture {
            guard step == 3 else { return }
            let gridCell = GridCell(row: r, col: c)
            tap.tap(gridCell, window: TuneConfig.shared.doubleTapWindow,
                    single: { onSingle(r, c) },
                    double: { onDouble(r, c) })
        }
        .accessibilityLabel("第 \(r + 1) 行第 \(c + 1) 列")
    }

    /// 与棋盘内同一只萤火虫（`CellView` 用 `s * 0.86`），不用光点代替 IP 符号。
    private var flyMark: some View {
        FireflyCreature(size: cell * 0.86)
    }

    /// 与 `CellView` 的 `.crossed` 完全同款：实心点 + 外发光 + 细描边，
    /// 让用户「在引导里认得、进游戏还认得」。
    private var crossedMark: some View {
        let twilight = Theme.mode == .twilight
        return ZStack {
            Circle()
                .fill(twilight ? Color.white.opacity(0.55) : Theme.crossed.opacity(0.35))
                .frame(width: cell * 0.34, height: cell * 0.34)
                .blur(radius: cell * 0.06)
            Circle()
                .fill(Theme.crossed)
                .frame(width: cell * 0.22, height: cell * 0.22)
                .overlay(
                    Circle().stroke(twilight ? Color.white.opacity(0.85) : Color.black.opacity(0.45),
                                    lineWidth: max(0.9, cell * 0.028))
                )
        }
    }
}
