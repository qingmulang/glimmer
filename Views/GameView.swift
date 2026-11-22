import SwiftUI

/// 游戏主界面：顶部状态 + 图例 + 棋盘 + 底部操作。单列竖向流，留白舒展。
///
/// M10 薄暮 / 操作区重做：
///  · 补上「退出本关」出口（fullScreenCover 不支持下拉关闭，之前没有任何返回路径）；
///  · 图例从底部移到棋盘上方，底部只剩一行四个等宽控件，解决拥挤；
///  · 去掉系统 .switch（占宽、语义不明），四个控件统一「图标 + 文字 + 状态色」；
///  · 音效 / 禁放提示在薄暮下改用深金与深墨，不再用浅黄图标贴浅底。
struct GameView: View {
    @StateObject private var state: GameState
    @AppStorage("glow_assist") private var glowEnabled = true
    /// 全局音效开关（M11 起）：同时控制落子反馈与结算仪式音。
    /// 与 SoundEngine.sfxEnabled 共用同一个 UserDefaults key，避免新增控件。
    @AppStorage("sfx.place") private var placeSound = true
    @State private var showingResult = false
    @State private var showingTuning = false
    @State private var showingExitConfirm = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var isTwilight: Bool { Theme.mode == .twilight }
    /// iPad 专属视觉规格的开关。各子视图（header / legend / controls）都要读，
    /// 因此提成属性而不是 body 里的局部 let。iPhone 分支所有数值保持原样。
    /// 断点来自 Environment：iPad 分屏 / Slide Over 会自动变回 compact → 落回手机基线。
    @Environment(\.horizontalSizeClass) private var hSize
    private var isPad: Bool { FFAdapt.isRegular(hSize) }

    /// 关卡标题本地化：地名与「第 N 关」分别查表，中文环境原样、其他语言走 Localizable。
    static func localizedLevelTitle(name: String?, ordinal: Int) -> String {
        let place = name.map { NSLocalizedString($0, comment: "") } ?? ""
        let pattern = NSLocalizedString("%@ · 第 %lld 关", comment: "")
        return String(format: pattern, place, ordinal)
    }

    let levelTitle: String
    /// M35 尺寸升级关：标题下方那行改成暖色提示，让玩家知道格子变大是设计而非 bug。
    let isUpgrade: Bool
    /// M38 竞速关：标题下方显示倒计时，超时不失败只影响星级。
    let isTimed: Bool
    let onLevelComplete: (GameResult) -> Void
    /// 主线通关后切下一关；nil（每日题 / 最后一关）时结算页主按钮回退为「再来一局」。
    let onNextLevel: (() -> Void)?
    /// M32：透传给结算页，跨地标时把主按钮写成「前往 {下一处}」。
    var nextLabel: String? = nil
    /// M33：刚点亮的地标名。结算页在标题下补一枚「已点亮」徽标——
    /// 玩家在这一屏停留的几秒里，先知道自己"完成了一个地方"，再决定"去哪"。
    var finishedLandmark: String? = nil

    init(puzzle: Puzzle, isDaily: Bool, levelTitle: String,
         isUpgrade: Bool = false,
         isTimed: Bool = false,
         onLevelComplete: @escaping (GameResult) -> Void,
         onNextLevel: (() -> Void)? = nil,
         nextLabel: String? = nil,
         finishedLandmark: String? = nil) {
        _state = StateObject(wrappedValue: GameState(puzzle: puzzle, isDaily: isDaily, isTimed: isTimed))
        self.levelTitle = levelTitle
        self.isUpgrade = isUpgrade
        self.isTimed = isTimed
        self.onLevelComplete = onLevelComplete
        self.onNextLevel = onNextLevel
        self.nextLabel = nextLabel
        self.finishedLandmark = finishedLandmark
    }

    var body: some View {
        ZStack {
            GeometryReader { geo in
                // iPad 布局原则（M39）：
                //  1) 棋盘宽度是唯一对齐基准 —— 标题 / 进度条 / 图例 / 提示 / 工具条
                //     全部收到同一列，消除"内容贴屏幕两端、棋盘孤零零在中间"的割裂。
                //  2) 内容成组、整体垂直居中：组间用固定呼吸间距，剩余留白推到内容组外侧，
                //     不再让 Spacer 把空白塞进棋盘与标题/按钮之间。
                //  3) iPhone 分支：全宽、Spacer 撑开、所有数值一字未改。
                let board = FFLayout.board(width: geo.size.width.ffSafe,
                                            height: geo.size.height.ffSafe,
                                            hSize).ffSafe
                let contentWidth = FFLayout.contentWidth(geo.size.width.ffSafe, board: board, hSize)
                // M46：顶部导航块（关卡名 / 心数 / 退出）是独立信息块，改由屏宽驱动贴边；
                // 夜色条 / 图例 / 提示 / 工具条与棋盘是同一个操作回路，仍锁在
                // contentWidth（= 棋盘宽，M39 原则不动）。两个基准和引导页 M45 一样解耦。
                // compact 时 outerWidth == contentWidth == 全宽，与原排布逐像素一致。
                let outerWidth = isPad ? FFLayout.infoWidth(geo.size.width.ffSafe) : contentWidth
                let hPad = FFLayout.horizontalInset(hSize)
                let cPad = FFMetric.value(20, 0, hSize)
                let stackHeight = FFLayout.stackHeight(geo.size.height.ffSafe, hSize)
                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, hPad)
                        // M52：三段式贴顶但留出与状态栏的呼吸（regular 24pt），不再贴死顶边。
                        .padding(.top, FFMetric.value(8, 24, hSize))

                    // M54：顶部三段信息（标题 / 进度条 / 图例）收成一个紧密信息组贴顶，
                    // 中间不插弹性间隔——M52 把 Spacer 放在 header 后，把标题与它下方
                    // 的进度条/图例撕开，红框里出现一整块空带（用户「框中内容体验差」）。
                    // 夜色条与图例的 padding-top 就是组内统一间距，compact 分支不动。
                    nightBar
                        .padding(.horizontal, hPad)
                        .padding(.top, FFMetric.value(18, 22, hSize))
                        .frame(width: contentWidth)

                    // 图例紧贴它解释的对象（棋盘）上方；底部因此只剩一行操作，不再拥挤
                    legend
                        .padding(.horizontal, hPad)
                        .padding(.top, FFMetric.value(16, 14, hSize))
                        .frame(width: contentWidth)

                    // M54：弹性间隔移到整组之后——把「标题+进度+图例」信息组顶到上方，
                    // 余下空间全给棋盘居中；compact 仍走原 Spacer(minLength:10) 分支。
                    if isPad {
                        Spacer(minLength: 12)
                        Color.clear.frame(height: FFLayout.gapAboveBoard)
                    } else {
                        Spacer(minLength: 10)
                    }

                    // 棋盘：限宽，正方形。
                    // M9：首帧 board < 1 时根本不构造棋盘，避免把负的 cellSize 传给 CellView
                    if board >= 1 {
                        BoardView(state: state, glowEnabled: glowEnabled, boardSize: board)
                            .frame(width: board, height: board)
                    } else {
                        Color.clear.frame(height: 1)
                    }

                    if isPad {
                        // 提示区是恒定占位（M14 防棋盘抖动），但它常驻透明，
                        // 与棋盘间距一起收窄，避免工具条被推得离棋盘过远。
                        Color.clear.frame(height: FFLayout.gapBelowBoard)
                    } else {
                        Spacer(minLength: 8)
                    }

                    hintArea
                        .frame(height: FFMetric.value(52, 40, hSize))
                        .padding(.horizontal, hPad)
                        .frame(width: contentWidth)

                    // M52：三段式第三段弹性间隔——把工具条压到屏幕底部，与顶部对称。
                    if isPad { Spacer(minLength: 12) }

                    controls
                        .padding(.horizontal, cPad)
                        // M54：regular 工具条给 28pt 底部呼吸——M52 传 0 让它贴死屏幕底边，
                        // 红框里工具条被挤在最下沿、文字贴边（用户「框中内容体验差」）。
                        // compact 保持原 24pt，逐像素不变。
                        .padding(.bottom, FFMetric.value(24, 28, hSize))
                        .frame(width: contentWidth)
                }
                .frame(width: outerWidth, height: stackHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }

            // 失败过场：3 心耗尽后的"萤火熄灭"渐暗遮罩（1.4s 后进结算）
            if state.isFailing {
                FailCurtain()
                    .transition(.opacity)
            }

            // M10 退出确认：用游戏内自定义面板而不是系统 .alert。
            // GameView 本身已在 fullScreenCover 里，再叠系统 alert 会被呈现层级吞掉（实测不弹）。
            // 自定义面板同时能和薄暮/夜色两套外观保持一致，不会突然跳出系统白卡片。
            if showingExitConfirm {
                ExitConfirmPanel(
                    onConfirm: { dismiss() },
                    onCancel: { showingExitConfirm = false }
                )
                .transition(.opacity)
            }

            // M34 暂停：接电话、切到别的 App 时把棋盘盖住并停表。
            // 以前只有 onDisappear 停表——那在切后台时不一定触发，回来时计时已经跑了几分钟。
            if scenePhase != .active && !showingResult {
                ZStack {
                    Theme.nightDeep.opacity(0.62).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Image(systemName: "pause.fill")
                            .ffFont(30, weight: .semibold)
                            .foregroundColor(Theme.glowSoft)
                        Text("已暂停")
                            .ffFont(20, weight: .bold, design: .rounded)
                            .foregroundColor(Theme.textPrimary)
                        Text("计时停在这里，回来接着点。")
                            .ffFont(12)
                            .foregroundColor(Theme.textSecondary)
                    }
                }
                .transition(.opacity)
                .zIndex(4)
            }
        }
        .animation(.easeIn(duration: 0.6), value: state.isFailing)
        .animation(.easeInOut(duration: 0.2), value: showingExitConfirm)
        .animation(.easeInOut(duration: 0.18), value: scenePhase)
        .nightBackground(state.nightLevel)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { state.resume() } else { state.pause() }
        }
        .onAppear {
            // M9 反馈预热线：Taptic Engine 与 AVAudioSession 都需提前唤醒
            Haptics.prepare()
            SoundEngine.shared.warmUp()
            state.start()
            #if DEBUG
            if ProcessInfo.processInfo.environment["FF_DEBUG_SOLVE"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { state.autoSolveForDebug() }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_TUNING"] == "1" {
                showingTuning = true
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_FAIL"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { state.failForDebug() }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_DEADLOCK"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { state.deadlockForDebug() }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_STROKE"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    state.markStroke((0..<5).map { GridCell(row: 0, col: $0) })
                }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_STROKE_MIX"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    state.toggleCross(at: GridCell(row: 0, col: 2))
                    state.markStroke((0..<state.size).map { GridCell(row: 0, col: $0) })
                }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_EXIT"] == "1" {
                // M10 回归：验证「退出本关」确认弹窗的渲染与文案
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    showingExitConfirm = true
                }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_MISTAKE"] == "1" {
                // M14 回归：触发一次真实错误落子，验证「格子红 ✕ / 无底部横幅 / 棋盘不位移」
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let bad = state.wrongCellForDebug() { state.placeFly(at: bad) }
                }
            }
            if ProcessInfo.processInfo.environment["FF_DEBUG_HINT"] == "1" {
                // M14 回归：提示气泡出现时棋盘位置也必须完全不变
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { state.showHint() }
            }
            // M15 场景实验室：UI 按钮 / 深链 → arm → 本页 consume → 自动跑一遍。
            // 不读 SIMCTL_CHILD_*，彻底绕开本机实测失效的环境变量转发。
            if let scenario = DebugLab.shared.consume() {
                applyDebugScenario(scenario)
            }
            #endif
        }
        .onDisappear { state.pause() }
        .onChange(of: state.result) { _, newValue in
            if let r = newValue {
                if r.won { Haptics.success() }
                onLevelComplete(r)
                showingResult = true
            }
        }
        .sheet(isPresented: $showingResult) {
            if let r = state.result {
                ResultView(result: r, onReplay: {
                    state.restart()
                    showingResult = false
                }, onNextLevel: onNextLevel == nil ? nil : {
                    // 先收起结算 sheet，再让上层替换 currentLevel（cover 不 dismiss）。
                    // M16：上层靠 .id(level.id) 声明式重建 GameView，不在关闭的 cover 上换内容。
                    // 延迟让 sheet 的 dismiss 动画先走完，避免与棋盘重建叠在同一帧。
                    showingResult = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        onNextLevel?()
                    }
                }, nextLabel: nextLabel, finishedLandmark: finishedLandmark, onExit: {
                    showingResult = false
                    dismiss()
                })
            }
        }
        #if DEBUG
        .sheet(isPresented: $showingTuning) {
            TuningPanel()
        }
        #endif
    }

    #if DEBUG
    /// M15：把实验室选中的场景在关卡打开后自动跑一遍。
    /// 延迟 0.8s 是等 fullScreenCover 转场结束，避免场景在视图还没布局时触发。
    private func applyDebugScenario(_ scenario: DebugScenario) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            switch scenario {
            case .plain:
                break   // 空白对照组：只打开关卡，不触发任何状态
            case .mistake, .mistakeHold:
                if let bad = state.wrongCellForDebug() { state.placeFly(at: bad) }
            case .mistakeTwice:
                if let bad = state.wrongCellForDebug() { state.placeFly(at: bad) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    if let bad = state.wrongCellForDebug() { state.placeFly(at: bad) }
                }
            case .hint:
                state.showHint()
            case .strokeMix:
                state.toggleCross(at: GridCell(row: 0, col: 2))
                state.markStroke((0..<state.size).map { GridCell(row: 0, col: $0) })
            case .deadlock:
                state.deadlockForDebug()
            case .solve:
                state.autoSolveForDebug()
            case .fail:
                state.failForDebug()
            case .exitConfirm:
                showingExitConfirm = true
            case .tuning:
                showingTuning = true
            }
        }
    }
    #endif

    /// M38：副标题三档——竞速关显示倒计时挑战说明，升级关显示棋盘升级，其余是常规规则。
    private var subtitleText: LocalizedStringKey {
        if isTimed { return "竞速关 · \(Int(state.timeLimit ?? 0)) 秒内解开拿三星" }
        if isUpgrade { return "棋盘升级 \(state.size)×\(state.size) · 收尾挑战" }
        return "\(state.size)×\(state.size) · 每行每列每区各一只"
    }

    // MARK: 顶部：关卡名 + 心数 + 明确出口
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(levelTitle)
                    // iPad 观看距离更远，标题要有"当前关卡的身份感"，不能像角落里的注释。
                    .ffFont(22, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                    // M32：标题带上地标名后变长（「神殿石柱 · 第 1 关」），单行缩放而不是换行挤掉心数。
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(subtitleText)
                    .ffFont(12, weight: (isUpgrade || isTimed) ? .semibold : .regular)
                    .foregroundColor((isUpgrade || isTimed) ? Theme.glow : Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 6)
            // M32：标题带上地标名后变长（「神殿石柱 · 第 1 关」），而 Text 不会自己让位——
            // 不给右侧更高优先级，它会把「调参/心数/关闭」整体压扁。让控件先拿到空间，
            // 标题再用 minimumScaleFactor 缩字号。
            HStack(spacing: 10) {
                #if DEBUG
                Button { showingTuning = true } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "slider.horizontal.3")
                            .ffFont(12, weight: .semibold)
                        Text("调参")
                            .ffFont(11, weight: .medium)
                    }
                    .foregroundColor(Theme.glowSoft)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Theme.glow.opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Theme.glow.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                #endif
                // M38 竞速关倒计时：剩余秒数，超时归零后停在 0（不失败，只是拿不到三星）。
                if isTimed, let limit = state.timeLimit {
                    let remain = max(0, limit - state.elapsed)
                    HStack(spacing: 4) {
                        Image(systemName: "timer").ffFont(12, weight: .semibold)
                        Text("\(Int(remain))s")
                            .ffFont(13, weight: .semibold, design: .rounded)
                            .monospacedDigit()
                    }
                    .foregroundColor(remain <= 10 ? .pink : Theme.glowSoft)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Theme.textPrimary.opacity(0.07)).clipShape(Capsule())
                    .accessibilityLabel("剩余 \(Int(remain)) 秒")
                }
                heartsView
                // M10：fullScreenCover 没有系统返回手势，这里是唯一的退出出口；
                // 用确认弹窗防误触（右上角靠近状态栏，且一局进度会丢）。
                Button { showingExitConfirm = true } label: {
                    Image(systemName: "xmark")
                        .ffFont(13, weight: .semibold)
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: FFMetric.value(30, 36, hSize), height: FFMetric.value(30, 36, hSize))
                        .background(Theme.textPrimary.opacity(0.07))
                        .clipShape(Circle())
                        // 热区 ≥44pt：视觉仍是 30pt 圆钮，透明命中层向外扩，不影响 HStack 布局。
                        .overlay {
                            Color.white.opacity(0.001)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出本关")
            }
            .layoutPriority(1)
        }
    }

    /// 心数：扣心时整组抖动 + 掉落的那一颗放大闪红
    private var heartsView: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { i in
                let justLost = state.heartPulse > 0 && i == state.hearts
                Image(systemName: i < state.hearts ? "heart.fill" : "heart")
                    .foregroundColor(justLost ? .red : (i < state.hearts ? .pink : Theme.textSecondary.opacity(0.4)))
                    .ffFont(16)
                    .scaleEffect(justLost ? 1.5 : 1.0)
            }
        }
        .modifier(Shake(animatableData: CGFloat(state.heartPulse)))
        .animation(.spring(response: 0.3, dampingFraction: 0.35), value: state.heartPulse)
    }

    // MARK: 夜色条（只用画面感知，不显示数字）
    private var nightBar: some View {
        VStack(alignment: .leading, spacing: FFSpace.s(6, hSize)) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    // 薄暮下白轨道贴在浅底上等于隐形，改用极淡墨色轨道
                    Capsule().fill(isTwilight ? Color.black.opacity(0.08) : Color.white.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [Theme.glowSoft, Theme.strongForbidden],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width.ffSafe * CGFloat(max(0, min(100, state.nightLevel)) / 100))
                        .animation(.linear(duration: TuneConfig.shared.barAnim), value: state.nightLevel)
                }
            }
            .frame(height: FFSpace.s(5, hSize))
            Text(nightMoodText)
                .ffFont(11)
                .foregroundColor(Theme.textSecondary)
        }
    }

    private var nightMoodText: LocalizedStringKey {
        let n = state.nightLevel
        if n < 30 { return "夜色尚浅" }
        if n < 60 { return "萤光渐起" }
        if n < 85 { return "夜深了" }
        return "星光渐远"
    }

    // MARK: 图例：四项等宽分布，不再挤成一小撮
    private var legend: some View {
        HStack(spacing: 0) {
            legendItem(color: Theme.glow, shape: .dot, label: "萤火虫")
                .frame(maxWidth: .infinity)
            legendItem(color: Theme.strongForbidden, shape: .solidBox, label: "紧邻·禁放")
                .frame(maxWidth: .infinity)
                .opacity(glowEnabled ? 1 : 0.4)
            legendItem(color: Theme.weakForbidden, shape: .dashBox, label: "同行列区")
                .frame(maxWidth: .infinity)
                .opacity(glowEnabled ? 1 : 0.4)
            legendItem(color: Theme.crossed, shape: .dot, label: "你排除的")
                .frame(maxWidth: .infinity)
        }
        // iPad 上 10pt 图例不可读；放大并收到棋盘同宽列内，四项左右边缘与棋盘对齐。
        .ffFont(10)
        .foregroundColor(Theme.textSecondary)
        .frame(height: FFMetric.value(18, 28, hSize))
    }

    private enum LegendShape { case dot, solidBox, dashBox }

    private func legendItem(color: Color, shape: LegendShape, label: LocalizedStringKey) -> some View {
        HStack(spacing: FFMetric.value(4, 6, hSize)) {
            Group {
                switch shape {
                case .dot:
                    // 冷白排除点在薄暮浅底上要有一圈深色轮廓才看得见
                    Circle()
                        .fill(color)
                        .frame(width: FFMetric.value(9, 11, hSize), height: FFMetric.value(9, 11, hSize))
                        .overlay(Circle().stroke(Theme.textSecondary.opacity(0.5), lineWidth: 0.8))
                case .solidBox:
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(color, lineWidth: 2)
                        .frame(width: FFMetric.value(11, 13, hSize), height: FFMetric.value(11, 13, hSize))
                case .dashBox:
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        .frame(width: FFMetric.value(11, 13, hSize), height: FFMetric.value(11, 13, hSize))
                }
            }
            Text(label)
                // es/fr 文案比中文长，等分列里必须单行缩放，否则会把同排图例挤换行。
                .lineLimit(1)
                .minimumScaleFactor(FFMetric.value(1, 0.78, hSize))
        }
    }

    // MARK: 提示区（M14：恒定占位，不参与布局动画）
    ///
    /// 用户真机反馈「点错后底部提示太重，且它消失时上面的色块板会重新绘制导致上下抖动」。
    /// 根因：旧版用 `if let error { 红色横幅 } else if let hint { 气泡 }` 条件插入，
    /// 配合 `.transition(.scale)` 与 `.animation(value: errorText)`，横幅移除时
    /// SwiftUI 会把布局动画事务向上传播到 VStack 的 Spacer 重分配，棋盘在 0.2s 内上下位移。
    ///
    /// M14 修法（两条一起做，缺一不可）：
    ///  1) 错误横幅整体删除 —— 反馈收敛到出错的那个格子（就近反馈，HIG 原则），
    ///     心数变化 + 红 ✕ + 触感 + 错误音效已构成完整闭环，不需要再来一条红字；
    ///  2) 视图树结构恒定：容器永远存在、高度恒定，只改 opacity，零插入 / 零移除 / 零 transition。
    private var hintArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Theme.glow.opacity(0.08))
                .opacity(state.hintText == nil ? 0 : 1)
            Text(state.hintText ?? " ")
                .ffFont(13)
                .foregroundColor(Theme.glowSoft)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 14)
                .opacity(state.hintText == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.18), value: state.hintText)
    }

    // MARK: 底部操作区：四个等宽、同一视觉语言
    ///
    /// M39 iPad：原来用「有没有背景块」表达开关状态，结果是两个裸图标 + 两个连成一片的
    /// 深色胶囊，视觉权重失衡、看起来像没做完。改成一条有边界的工具条，四个控件统一
    /// 语言，状态只用 tint + 图标表达；中间一根细分隔线把「动作」和「开关」分成两组。
    /// iPhone 分支：背景全透明、描边宽度 0、内边距 0 —— 渲染结果与改动前完全一致。
    private var controls: some View {
        HStack(spacing: 0) {
            controlItem(icon: "arrow.uturn.backward", title: "撤销",
                        tint: Theme.textPrimary, active: false,
                        enabled: !state.undoStack.isEmpty) { state.undo() }
            controlItem(icon: "lightbulb", title: "提示",
                        tint: Theme.textPrimary, active: false,
                        enabled: true) { state.showHint() }
            if isPad {
                Rectangle()
                    .fill(Theme.textPrimary.opacity(0.12))
                    .frame(width: 1, height: 32)
                    .padding(.vertical, 10)
                    .accessibilityHidden(true)
            }
            controlItem(icon: glowEnabled ? "square.dashed.inset.filled" : "square.dashed",
                        title: "禁放提示",
                        tint: glowEnabled ? Theme.glowSoft : Theme.textSecondary,
                        active: glowEnabled, enabled: true) { glowEnabled.toggle() }
            controlItem(icon: placeSound ? "speaker.wave.2.fill" : "speaker.slash.fill",
                        title: placeSound ? "音效开" : "音效关",
                        tint: placeSound ? Theme.glowSoft : Theme.textSecondary,
                        active: placeSound, enabled: true) { placeSound.toggle() }
        }
        .padding(.vertical, isPad ? 6 : 0)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Theme.textPrimary.opacity(isPad ? 0.045 : 0))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Theme.textPrimary.opacity(isPad ? 0.09 : 0), lineWidth: isPad ? 1 : 0)
        )
    }

    private func controlItem(icon: String, title: LocalizedStringKey, tint: Color,
                             active: Bool, enabled: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: FFMetric.value(6, 8, hSize)) {
                Image(systemName: FFSymbol.safe(icon))
                    .ffFont(19, weight: .medium)
                    .frame(height: FFMetric.value(22, 30, hSize))
                Text(title)
                    .ffFont(11, weight: .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundColor(tint)
            .frame(maxWidth: .infinity, minHeight: FFMetric.value(56, 76, hSize))
            // iPad 工具条已有统一底色，单项不再叠背景块；状态靠 tint 表达，四项权重一致。
            .background(active && !isPad ? Theme.glowSoft.opacity(0.10) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(title)
    }
}

/// 退出确认面板：游戏内自定义，避免系统弹窗打破夜森林/薄暮的整体气质。
/// 文案用「先歇一歇？」而不是冷冰冰的「退出」，符合 Zen 主线的情绪。
private struct ExitConfirmPanel: View {
    let onConfirm: () -> Void
    let onCancel: () -> Void
    /// M46：弹窗在 iPad 上不能还是 320pt 的手机卡片。
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        ZStack {
            Theme.nightDeep.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)

            VStack(spacing: 14) {
                Image(systemName: "moon.stars")
                    .ffFont(30)
                    .foregroundColor(Theme.glowSoft)
                Text("先歇一歇？")
                    .ffFont(20, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Text("退出后这一局的进度不会保存。")
                    .ffFont(13)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button(action: onCancel) {
                        Text("继续游戏")
                            .ffFont(14, weight: .medium)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .foregroundColor(Theme.textPrimary)
                            .background(Theme.textPrimary.opacity(0.07))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)

                    Button(action: onConfirm) {
                        Text("退出本关")
                            .ffFont(14, weight: .medium)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .foregroundColor(.white)
                            .background(Theme.glowSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)
            }
            .ffPadding(24)
            .frame(maxWidth: FFLayout.cardWidth(320, regular: 460, hSize))
            .background(Theme.nightTop)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Theme.glowSoft.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 24, y: 8)
            .ffPadding(.horizontal, 32)
        }
    }
}

/// 失败过场遮罩：萤火渐次熄灭 + 文案，给玩家明确的情绪落点再进结算。
private struct FailCurtain: View {
    @State private var appeared = false
    var body: some View {
        ZStack {
            Theme.nightDeep.opacity(0.90).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "flame.fill")
                    .ffFont(52)
                    .foregroundColor(Theme.glow.opacity(appeared ? 0.25 : 0.9))
                    .scaleEffect(appeared ? 0.8 : 1.0)
                    .rotationEffect(.degrees(appeared ? 18 : 0))
                    .animation(.easeInOut(duration: 1.1), value: appeared)
                Text("萤火熄灭了")
                    .ffFont(20, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textSecondary)
                Text("三颗心用完了 · 再试一次")
                    .ffFont(13)
                    .foregroundColor(Theme.textSecondary.opacity(0.7))
            }
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
            .animation(.easeOut(duration: 0.5).delay(0.15), value: appeared)
        }
        .onAppear { appeared = true }
    }
}

/// 抖动动画：animatableData 每次 +1，sin 完成 1.5 个来回后归位（sin(3π)=0）。
private struct Shake: GeometryEffect {
    var amount: CGFloat = 6
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(
            translationX: amount * sin(animatableData * .pi * 3), y: 0))
    }
}
