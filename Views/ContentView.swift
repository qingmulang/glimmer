import SwiftUI

/// 主容器：底部 Tab（森林 / 每晚），管理关卡进入与通关记录。
struct ContentView: View {
    @StateObject private var bank = PuzzleBank.shared
    @ObservedObject private var theme = ThemeStore.shared
    @State private var tab = 0
    /// M52：iPad 上 TabView 被系统渲染成偏小的浮动胶囊（~13pt 字），无法用公开 API 调尺寸。
    /// regular 隐藏系统 tabBar、自绘放大版胶囊；compact（iPhone）原样保留系统 tabBar。
    @Environment(\.horizontalSizeClass) private var hSize
    private var isPad: Bool { FFAdapt.isRegular(hSize) }
    /// M16-D 换关最终解：cover 开关（showLevel）与关卡游标（currentLevelID）彻底分层。
    ///  · showLevel 只管 cover 开/关，换关绝不碰它 → cover 全程不 dismiss → 不闪回地图；
    ///  · currentLevelID 是非可选 Int，交给 LevelHostView 按 id 取关卡 → content 永远有内容，
    ///    不会因可选状态时序缝而黑屏；
    ///  · LevelHostView 里 GameView 挂 .id(level.id)，换关 id 变化 → 声明式重建 → 棋盘归零。
    @State private var showLevel = false
    @State private var currentLevelID = 0
    @State private var activeDaily: Puzzle? = nil
    /// M18 千人千面：首次启动展示「选择故乡」引导，完成后写入 PlayerProfile 存档。
    @StateObject private var profile = PlayerProfile.shared
    @State private var showOnboarding = !PlayerProfile.shared.hasOnboarded
    /// M40：规则引导独立于选故乡引导；老用户（已 onboarded）升级后也会补看一次。
    @State private var showRulesGuide = !PlayerProfile.shared.hasSeenRulesGuide
    #if DEBUG
    /// M15：场景实验室入口。用 @AppStorage 而不是 @State —— App.init() 早于 ContentView
    /// 创建，通知可能在订阅者出现前就发完；持久化标志让视图创建时就能读到。
    @AppStorage("ff_debug_open_lab") private var debugLabOpen = false
    /// M19：剪影画廊（深链 glimmerwood://gallery 触发）。
    @State private var showGallery = false
    #endif

    /// M52：两个 tab 页抽成计算属性，供 iPhone 的 TabView 与 iPad 的条件切换共用。
    /// 只重构承载方式，页面内容一行未改。
    private var forestPage: some View {
        NavigationStack {
            ForestMapView(bank: bank, onSelect: { idx in
                currentLevelID = idx
                showLevel = true
            })
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var dailyPage: some View {
        NavigationStack {
            DailyView(bank: bank) { puzzle in
                activeDaily = puzzle
            }
            .navigationTitle("")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    var body: some View {
        ZStack {
            // M52：iPadOS 26 的 TabView 浮动胶囊字太小，且 .toolbar(.hidden,for:.tabBar)
            // 对它无效（实测仍渲染）。iPad 改用条件切换 + 自绘放大胶囊；iPhone 保留原 TabView。
            if isPad {
                // M60：iPad 移除「每晚」tab——每日题入口已并入首页卡（ForestMapView.dailyCard），
                // 顶部胶囊随之移除（一个选项的切换控件没有存在意义）。页面只剩森林主线，
                // 顶栏也不再有「胶囊/标题/按钮」三组错位的问题。iPhone 分支 TabView 原样保留。
                forestPage
            } else {
                TabView(selection: $tab) {
                    forestPage.tabItem { Label("森林", systemImage: "tree.fill") }.tag(0)
                    dailyPage.tabItem { Label("每晚", systemImage: "moon.stars.fill") }.tag(1)
                }
                .tint(Theme.glowSoft)
            }

            // M18 开局引导：首次进入先让玩家选起点、给故乡命名（千人千面的表达层）。
            if showOnboarding {
                OnboardingView(profile: profile) {
                    withAnimation(.easeInOut(duration: 0.4)) { showOnboarding = false }
                }
                .zIndex(10)
            } else if showRulesGuide {
                RulesGuideView(profile: profile) {
                    withAnimation(.easeInOut(duration: 0.3)) { showRulesGuide = false }
                }
                .zIndex(9)
            }

            // M60：iPad 顶部胶囊已移除（每日 tab 并入首页卡）。zIndex 层级保留给引导页。
        }
        // M52：cover 移到 ZStack 外层链式——ZStack 内以 if/else 开头，内部无法再链式挂 modifier。
        .fullScreenCover(isPresented: $showLevel, onDismiss: {
            NotificationCenter.default.post(name: .ffMapReveal, object: currentLevelID)
        }) {
            LevelHostView(bank: bank, levelID: $currentLevelID)
        }
        .fullScreenCover(item: $activeDaily) { puzzle in
            GameView(puzzle: puzzle, isDaily: true,
                     levelTitle: NSLocalizedString("今晚的萤火", comment: "")) { result in
                if result.won { DailyRecord.shared.record(seconds: result.seconds) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: DeepLink.notification)) { note in
            guard let payload = note.object as? String else { return }
            if payload.hasPrefix("level:"), let idx = Int(payload.replacingOccurrences(of: "level:", with: "")),
               bank.level(at: idx) != nil {
                // M17：正式玩法遵守线性解锁；Debug 场景实验室需直达任意关（含第 37 关）。
                // guard 分支整块区分编译——Debug 下不生成解锁检查，Release 下无法跳关，
                // 也避免 `let allowed = true` 触发「will never be executed」警告。
                #if !DEBUG
                guard bank.isUnlocked(idx) else { return }
                #endif
                currentLevelID = idx
                showLevel = true
            } else if payload == "daily" {
                activeDaily = bank.dailyPuzzle().puzzle
            }
            #if DEBUG
            // M62：close / debuglab 是场景实验室专用载荷，纯调试用途。
            // 此前裸在 Release 的 else-if 链里（debuglab 分支体虽包了 #if DEBUG，分支本身仍在），
            // 等于正式包保留了字符串比较入口。改成链后的独立 DEBUG 块，行为不变、正式包零残留。
            // 不放进 if/else-if 链中间：条件编译块必须是完整语句（M46 踩过坑）。
            if payload == "close" {
                // M15/M16-D：场景实验室连续跑同一关时，levelID 不变 → .id 不触发重建。
                // 关 cover 再开 → LevelHostView 重建 → GameView.onAppear 重跑、场景被消费。
                showLevel = false
                activeDaily = nil
            } else if payload == "debuglab" {
                debugLabOpen = true
            }
            #endif
            #if FF_SHOT
            // M46：截图构建专用，切到「每晚」页走查 iPhone 三段式。
            // M60：iPad 已无每日 tab，此分支只对 iPhone（TabView）有意义，保留供截图走查。
            // 条件编译块内必须是完整语句，不能插在 if / else-if 链中间。
            if payload == "tab:1" { tab = 1 }
            #endif
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .ffOpenGallery)) { _ in
            showGallery = true
        }
        #endif
        // M40：设置页「玩法说明」→ 重看规则引导（Release 也需生效，故放在 DEBUG 块外）。
        .onReceive(NotificationCenter.default.publisher(for: .ffOpenRulesGuide)) { _ in
            showRulesGuide = true
        }
        // 主题切换：重建视图树，让所有 Theme.xxx 计算属性按新主题重新求值
        .id(theme.version)
        // M10：系统外观跟随主题。以前 App 层写死 .dark，薄暮浅底下
        // TabView 底栏、sheet 抓手指、alert 全是深灰，和纸感页面硬割裂。
        .preferredColorScheme(theme.mode == .twilight ? .light : .dark)
        // M34：题库打不开时给一页可读说明，而不是一张 0/0、点哪都没反应的地图。
        // 放在最上层而不是替换 body：不改动主界面结构，只在异常时盖住。
        .overlay {
            if bank.loadFailed {
                PuzzleLoadFailureView().transition(.opacity)
            }
        }
        #if DEBUG
        .sheet(isPresented: $debugLabOpen) { DebugLabView() }
        .sheet(isPresented: $showGallery) { LandmarkGalleryView() }
        #endif
    }
}

/// M34：题库加载失败的兜底页。
/// 只有安装包损坏/资源被裁掉才会出现；文案不吓人、不报错码，给一个玩家能执行的动作。
private struct PuzzleLoadFailureView: View {
    var body: some View {
        ZStack {
            Theme.nightTop.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .ffFont(34)
                    .foregroundColor(Theme.glowSoft)
                Text("题库没能打开")
                    .ffFont(22, weight: .bold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Text("安装包可能不完整。删掉这个 App 再装一次就好——这是一次性的问题，不是你的进度出了错。")
                    .ffFont(13)
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .ffPadding(.horizontal, 36)
            }
        }
        .preferredColorScheme(Theme.mode == .twilight ? .light : .dark)
    }
}

/// 主线关卡宿主：把「当前第几关」与「GameView 实例」绑在一起。
///
/// 为什么要有这一层（M16-D）：
///  · cover 的开关留在 ContentView（showLevel），换关时绝不关闭 → 不会闪回地图；
///  · 关卡用非可选 levelID 取，content 永远有内容 → 不会像上一版 `if let` 那样黑屏；
///  · GameView 挂 `.id(level.id)` —— 换关时 id 变化，SwiftUI 声明式销毁旧实例、建全新
///    GameState（棋盘/心数/计时/撤销栈全部归零），不需要任何 nil 往返或延迟技巧。
private struct LevelHostView: View {
    @ObservedObject var bank: PuzzleBank
    @Binding var levelID: Int
    @Environment(\.dismiss) private var dismiss

    /// M33：跨地标的「抵达」过场。非 nil 时整屏盖住棋盘，玩家点「开始第 1 关」才真正换关。
    /// 为什么不在结算页里做：结算 sheet 收起只需要 0.35s，而"换了一片森林"这件事
    /// 需要一个属于自己的画面；叠在 sheet 上会被读成"结算页的一部分"，关掉就忘了。
    @State private var arrival: ArrivalPayload?

    var body: some View {
        // levelID 始终指向题库内合法关卡（入口与深链都已校验）；万一路库异常，兜底第 0 关，
        // 绝不返回空视图 —— 空视图就是上一轮的黑屏。
        let idx = bank.levels.indices.contains(levelID) ? levelID : 0
        if let level = bank.level(at: idx) {
            // M32：标题带地标名。旧版只有「第 33 关」——玩家点「下一关」跨过地标边界后，
            // 界面上没有任何变化，等于悄悄换了一片森林。地标名 + 本地标内序号把这件事说清楚。
            let lm = bank.landmark(containing: level.id)
            let ordinal = lm.map { level.id - $0.range.lowerBound + 1 } ?? (level.id + 1)
            // M32：下一关若已跨进另一座地标，结算页的主按钮改写成「前往 {地标名}」。
            // 同一座地标内继续闯关时仍是「下一关」——只有换地方才值得改口。
            let nextLm = bank.landmark(containing: level.id + 1)
            let crossing = nextLm != nil && nextLm?.id != lm?.id
            let crossLabel: String? = crossing ? "前往 \(nextLm!.name)" : nil

            ZStack {
                GameView(puzzle: level.puzzle, isDaily: false,
                         levelTitle: GameView.localizedLevelTitle(name: lm?.name, ordinal: ordinal),
                         isUpgrade: bank.upgradeLevelIDs.contains(level.id),
                         isTimed: bank.timedLevelIDs.contains(level.id),
                         onLevelComplete: { result in
                    if result.stars > 0 {
                        bank.recordStars(levelID: level.id, stars: result.stars)
                    }
                }, onNextLevel: bank.level(at: level.id + 1) != nil ? {
                    // 严格顺序下一关：只换游标，cover 不关 → 无闪图；.id 变化 → 棋盘重建。
                    // 最后一关时表达式取 nil → 结算页主按钮自动回退为「再来一局」。
                    // M33：跨地标则先给出场——不直接换 levelID，棋盘保持原样被过场盖住，
                    // 玩家确认「这是新地方」之后才重建。同一地标内继续不打断。
                    if crossing, let nextLm, let lm {
                        withAnimation(.easeOut(duration: 0.24)) {
                            arrival = ArrivalPayload(landmark: nextLm, previous: lm,
                                                     targetLevelID: level.id + 1)
                        }
                    } else {
                        levelID = level.id + 1
                    }
                } : nil, nextLabel: crossLabel,
                         finishedLandmark: crossing ? lm?.name : nil)
                .id(level.id)

                if let p = arrival {
                    LandmarkArrivalView(landmark: p.landmark,
                                        previous: p.previous,
                                        onStart: {
                        Haptics.tick()
                        levelID = p.targetLevelID
                        withAnimation(.easeOut(duration: 0.26)) { arrival = nil }
                    },
                                        onBackToForest: {
                        // 先前进一关再退出：过场已经宣告"你在苔痕石径"，退出后却落回上一片森林
                        // 会自相矛盾。只移游标、不记星，进度语义不变。
                        Haptics.tick()
                        levelID = p.targetLevelID
                        arrival = nil
                        dismiss()
                    })
                    .transition(.opacity)
                    .zIndex(2)
                }
            }
        } else {
            // 题库完全为空的极端兜底：给一个可点击的退出，而不是黑屏死路。
            Button("返回森林") { dismiss() }
                .buttonStyle(.plain)
        }
    }
}

/// M60：PadTabCapsule 已移除——iPad 的「每晚」tab 并入首页每日卡，胶囊失去存在意义。
/// （M52–M59 的自绘胶囊实现已删除；iPhone 仍用系统 TabView，不受影响。）

/// M33：过场载荷。带上「上一座」是为了判断是否换了区域，也让过场顶部能承接"刚点亮的那处"。
private struct ArrivalPayload: Identifiable {
    let id = UUID()
    let landmark: Landmark
    let previous: Landmark
    let targetLevelID: Int
}

/// M18 开局引导：选一张起点卡、给故乡命名。千人千面放在表达层，内容/进度统一。
/// 心理学依据：自己选的、自己命名的东西依恋感更强（宜家效应），零合规风险、零额外内容。
private struct OnboardingView: View {
    @ObservedObject var profile: PlayerProfile
    let onDone: () -> Void
    /// M46：iPad 上开局表单限宽居中，不能拉成 1032pt 的超长行。
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var chosen = 0
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    /// DEBUG 自动化：容器里存在 ff_skip_onboarding 文件时，onAppear 自动完成引导，
    /// 便于模拟器截图走查后续世界地图（本机 System Events 点击受权限限制）。
    #if DEBUG
    @State private var autoSkipDone = false
    #endif

    private let starts: [(String, String, String)] = [
        ("萤火溪谷", "water.waves", "溪水与倒影"),
        ("林间木屋", "house.fill", "有人留了灯"),
        ("月照湖畔", "moon.fill", "安静的湖"),
        ("苔痕石径", "leaf.fill", "通向深处")
    ]

    var body: some View {
        ZStack {
            Theme.nightTop.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 26) {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles").ffFont(44).foregroundColor(Theme.glowSoft)
                        Text("世界暗了很久").ffFont(28, weight: .bold, design: .rounded)
                            .foregroundColor(Theme.textPrimary)
                        Text("你是一只萤火虫。选一个出发的地方，从那里开始，把光一点点还给世界。")
                            .ffFont(14).foregroundColor(Theme.textSecondary)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .ffPadding(.horizontal, 20)
                    }
                    .ffPadding(.top, 50)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("选择你的起点").ffFont(13, weight: .semibold)
                            .foregroundColor(Theme.textSecondary).ffPadding(.leading, 4)
                        ForEach(Array(starts.enumerated()), id: \.offset) { idx, item in
                            Button {
                                chosen = idx
                                if name.isEmpty { name = item.0 }
                                hideKeyboard()
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: FFSymbol.safe(item.1)).ffFont(22)
                                        .foregroundColor(Theme.glowSoft).frame(width: 34)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.0).ffFont(15, weight: .semibold)
                                            .foregroundColor(Theme.textPrimary)
                                        Text(item.2).ffFont(12).foregroundColor(Theme.textSecondary)
                                    }
                                    Spacer()
                                    if chosen == idx {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(Theme.glowSoft)
                                    }
                                }
                                .ffPadding(14)
                                .background(chosen == idx ? Theme.glow.opacity(0.18) : Theme.textPrimary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .stroke(chosen == idx ? Theme.glowSoft.opacity(0.6) : Color.clear, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("给它起个名字（可选）").ffFont(13, weight: .semibold)
                            .foregroundColor(Theme.textSecondary).ffPadding(.leading, 4)
                        TextField(starts[chosen].0, text: $name)
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .ffFont(16)
                            .foregroundColor(Theme.textPrimary)
                            .ffPadding(14)
                            .background(Theme.textPrimary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .stroke(Theme.glowSoft.opacity(0.3), lineWidth: 1))
                        Text("揭幕时会读到这个名字——这是你的故事。")
                            .ffFont(11).foregroundColor(Theme.textSecondary.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        profile.hometown = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? starts[chosen].0 : name.trimmingCharacters(in: .whitespacesAndNewlines)
                        profile.hasOnboarded = true
                        hideKeyboard()
                        onDone()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles")
                            Text("从这里出发").ffFont(16, weight: .semibold)
                        }
                        .foregroundColor(Theme.onAccent).frame(maxWidth: .infinity)
                        .ffPadding(.vertical, 15)
                        .background(Theme.glowSoft).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .ffPadding(.bottom, 40)
                }
                .ffPadding(.horizontal, 20)
                // M46：compact 传 .infinity（屏宽本就小于 620，等于无约束），逐像素不变。
                .frame(maxWidth: FFLayout.cardWidth(.infinity, regular: 620, hSize))
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                name = starts[0].0
                #if DEBUG
                if !autoSkipDone,
                   let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
                   FileManager.default.fileExists(atPath: docs.appendingPathComponent("ff_skip_onboarding").path) {
                    autoSkipDone = true
                    profile.hometown = "萤火溪谷"
                    profile.hasOnboarded = true
                    onDone()
                }
                #endif
            }
        }
        .preferredColorScheme(Theme.mode == .twilight ? .light : .dark)
    }

    private func hideKeyboard() { nameFocused = false }
}
