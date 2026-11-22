import SwiftUI

#if DEBUG
import os

/// M29 滚动定位诊断：只打控制台（os_log），Release 编译期剔除。
/// 抓取：xcrun simctl spawn <UDID> log stream --level debug --predicate 'subsystem == "com.glimmerwood.app"'
private let ffScrollLogger = Logger(subsystem: "com.glimmerwood.app", category: "scroll")
func FFScrollLog(_ msg: String) { ffScrollLogger.notice("\(msg, privacy: .public)") }
#else
func FFScrollLog(_ msg: String) {}
#endif

#if DEBUG
extension Notification.Name {
    static let ffMapNavigate = Notification.Name("ff_map_navigate")
}
#endif

extension Notification.Name {
    /// M29：全屏棋盘收起、地图重新可见。游戏期间地图被 cover 盖住，此时 `scrollTo` 不生效，
    /// 所以「通关后回到正确的当前关」必须等 dismiss 之后再定位一次。
    static let ffMapReveal = Notification.Name("ff_map_reveal")
}

/// 世界地图（M18）：一张被黑暗吞噬的平面世界，玩家从自己的故乡出发，逐关点亮。
/// 三级导航：世界(4 区域) → 区域(5 地标) → 地标(50 关，复用 RegionTrail)。
///
/// M15：首页新增「场景实验室」入口（仅 DEBUG 构建）。
/// 起因：M10–M14 的多轮视觉回归依赖 `SIMCTL_CHILD_FF_DEBUG_*`，
/// 本机实测该转发整体失效；改为 App 内按钮 + 深链双通道，不依赖进程环境变量。
struct ForestMapView: View {
    @ObservedObject var bank: PuzzleBank
    @ObservedObject private var profile = PlayerProfile.shared
    /// M60：每日题完成态——首页入口卡（仅 iPad）显示「连续 N 天 / 已点亮」。
    /// iPhone 上首页卡不渲染，这个订阅只读不算渲染结果，逐像素不影响基线。
    @ObservedObject private var dailyRecord = DailyRecord.shared
    let onSelect: (Int) -> Void
    /// M46：iPad 布局断点（分屏 / Slide Over 自动落回手机基线）。
    @Environment(\.horizontalSizeClass) private var hSize

    /// 当前导航层级。世界 → 区域 → 地标，逐层深入；返回沿原路退回。
    @State private var viewMode: MapMode = .world
    @State private var selectedRegion: ForestRegion = .forest
    @State private var selectedLandmarkID = 0
    @State private var settingsOpen = false
    @State private var overviewOpen = false
    /// M22：进入地标页/通关后滚回当前关的锚点请求（递增触发）。
    @State private var recenterTick = 0
    /// M22：当前关锚点偏离视窗（用户手动滑动过），用于显隐「回到当前」。
    @State private var landmarkScrollAway = false
    /// M29：诊断用——上一次上报的当前关可视 y，用于限流打点。
    @State private var measuredAnchorY: CGFloat?
    #if DEBUG
    @State private var showingTuning = false
    @State private var showingDebugLab = false
    #endif

    enum MapMode: Equatable {
        case world
        case region
        case landmark
    }

    /// 进度文案：大于 0 但不足 1% 时显示 "<1%"，避免刚点亮 1 关显示成 0% 像没进度。
    static func percentText(_ pct: Double) -> String {
        if pct > 0 && pct < 0.01 { return "<1%" }
        return "\(Int(pct * 100))%"
    }

    var body: some View {
        ZStack(alignment: .top) {
            NightSkyBackground()
            VStack(spacing: 0) {
                pinnedBar
                GeometryReader { geo in
                    // M46：信息块宽度由屏宽驱动，与引导页 M45 落在同一条左右边界线。
                    let column = FFLayout.contentColumn(geo.size.width.ffSafe, hSize)
                    ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: FFSpace.s(24, hSize)) {
                            // M30：回顶锚点（8pt 而非 0，零高视图的布局/坐标不可靠）。
                            Color.clear.frame(height: 8).id("fftop")
                            // M30：世界页在内容里保留 28pt 大标题（首页门面）；
                            // 区域/地标页的「返回 + 页名」已固定在顶栏，内容从卡片起算。
                            if viewMode == .world { pageHeading }
                            #if DEBUG
                            if case .world = viewMode {
                                VStack(spacing: 8) {
                                    Button { showingDebugLab = true } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "testtube.2").ffFont(12, weight: .semibold)
                                            Text("DEBUG · 场景实验室").ffFont(12, weight: .medium)
                                        }
                                        .foregroundColor(Theme.textPrimary).ffPadding(.horizontal, 14).ffPadding(.vertical, 8)
                                        .background(Theme.glow.opacity(0.20)).clipShape(Capsule())
                                        .overlay(Capsule().stroke(Theme.glowSoft.opacity(0.65), lineWidth: 1))
                                    }.buttonStyle(.plain)
                                    Button { showingTuning = true } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "slider.horizontal.3").ffFont(12, weight: .semibold)
                                            Text("DEBUG · 手感调参").ffFont(12, weight: .medium)
                                        }
                                        .foregroundColor(Theme.glowSoft).ffPadding(.horizontal, 14).ffPadding(.vertical, 8)
                                        .background(Theme.glow.opacity(0.14)).clipShape(Capsule())
                                        .overlay(Capsule().stroke(Theme.glow.opacity(0.45), lineWidth: 1))
                                    }.buttonStyle(.plain)
                                    Button { NotificationCenter.default.post(name: .ffOpenGallery, object: nil) } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "sparkles").ffFont(12, weight: .semibold)
                                            Text("DEBUG · 剪影画廊").ffFont(12, weight: .medium)
                                        }
                                        .foregroundColor(Theme.glowSoft).ffPadding(.horizontal, 14).ffPadding(.vertical, 8)
                                        .background(Theme.glow.opacity(0.14)).clipShape(Capsule())
                                        .overlay(Capsule().stroke(Theme.glow.opacity(0.45), lineWidth: 1))
                                    }.buttonStyle(.plain)
                                }
                            }
                            #endif

                            switch viewMode {
                            case .world:
                                homeHero
                                // M60：恢复每日题入口卡，但只给 iPad——iPad 已移除「每晚」tab，
                                // 首页卡是唯一入口。iPhone 保留底部 TabView 的「每晚」，不显示此卡
                                // （逐像素不变）。点击发 `daily` 深链 → ContentView 统一打开每日题。
                                if FFAdapt.isRegular(hSize) { dailyCard }
                                worldMap
                            case .region:
                                regionLandmarks
                            case .landmark:
                                landmarkLevels(width: column)
                            }
                        }
                        .padding(.horizontal, FFLayout.innerPadding(16, hSize))
                        .padding(.top, 0)
                        .ffPadding(.bottom, 40)
                        // M46：内容列由屏宽驱动贴边（regular = infoWidth，compact 保持
                        // 改造前的 min(width,700)）；LandmarkTrail 的坐标也用同一宽度，
                        // 保证节点位置与容器一致。
                        .frame(width: column)
                        .frame(maxWidth: .infinity)
                    }
                    // M30：内容顶端 16pt 渐隐。滚动视图在栏底被硬裁，萤火节点会留下一条直边；
                    // 用遮罩让内容「融进」栏底，既保留整页自下而上的观感，也不出现切线。
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: min(0.35, 16 / max(geo.size.height.ffSafe, 1))),
                                .init(color: .black, location: 1)
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    // M29：坐标空间移到 ScrollView 上。旧位置（VStack 内）得到的是「内容坐标」，
                    // 滚动时恒定不变——`landmarkScrollAway` 的判定和定位测量因此全是废的。
                    // 挂在 ScrollView 上，子视图 y 才是「相对可视区顶部」的实时位置（滚出上方为负）。
                    .coordinateSpace(name: "ffScroll")
                    // M22：进入地标页后滚到当前关锚点；通关推进 lit 变化时再次归位。
                    // M28：返回上层时同样要归位——三级共用同一个 ScrollView，从 32 关长卷
                    // 退回 5 张卡片时，旧的 contentOffset（可能几千 pt）会被保留并 clamp 到
                    // 新内容底部，表现成「返回森林后直接停在列表中部」。切层即回顶修复。
                    .onChange(of: viewMode) { _, mode in
                        FFScrollLog("onChange viewMode → \(mode)  lit=\(bank.totalLit)  h=\(Int(geo.size.height))")
                        if mode == .landmark { scrollToCurrent(proxy: proxy) }
                        else { scrollToTop(proxy: proxy) }
                    }
                    .onChange(of: recenterTick) { _, _ in
                        FFScrollLog("onChange recenterTick=\(recenterTick)")
                        scrollToCurrent(proxy: proxy)
                    }
                    .onChange(of: bank.totalLit) { _, lit in
                        FFScrollLog("onChange totalLit=\(lit)  mode=\(viewMode)")
                        if viewMode == .landmark { scrollToCurrent(proxy: proxy) }
                    }
                    // M29：棋盘收起后重新定位。通关推进 lit 发生在 cover 期间，
                    // 那时的 scrollTo 是空转；真正有效的时机是这里。
                    .onReceive(NotificationCenter.default.publisher(for: .ffMapReveal)) { note in
                        // M33：跨地标连打后退出，选中的地标要跟着"最后玩的那一关"走。
                        // 只跟关卡号、不跟全局进度：玩家回头补一颗星时不该被弹到进度前沿。
                        if let played = note.object as? Int,
                           let lm = bank.landmark(containing: played),
                           lm.id != selectedLandmarkID {
                            FFScrollLog("ffMapReveal → 选中地标对齐到 lm=\(lm.id) \(lm.name)")
                            selectedLandmarkID = lm.id
                            selectedRegion = lm.region
                        }
                        FFScrollLog("onReceive ffMapReveal mode=\(viewMode) lit=\(bank.totalLit)")
                        if viewMode == .landmark { scrollToCurrent(proxy: proxy) }
                        else { scrollToTop(proxy: proxy) }
                    }
                    .onPreferenceChange(CurrentAnchorPref.self) { y in
                        guard viewMode == .landmark, let y else { return }
                        // 限流：只在位移超过 3pt 时打点，否则每次布局都刷屏。
                        if let last = measuredAnchorY, abs(last - y) < 3 { return }
                        FFScrollLog("anchorY=\(Int(y))  h=\(Int(geo.size.height))  away=\(landmarkScrollAway)")
                        measuredAnchorY = y
                        // M30：当前关节点顶部滑出视窗顶端（顶部 16pt 已渐隐）、或沉到可视区底部附近，
                        // 才算「滑离」。滚回当前点击后当前关落在 y≈200，不会误判。
                        landmarkScrollAway = y < 4 || y > geo.size.height - 90
                    }
                    .onAppear {
                        FFScrollLog("onAppear mode=\(viewMode) lit=\(bank.totalLit) h=\(Int(geo.size.height))")
                    }
                    }
                }
            }
            // M30：回锚浮到固定层。它原来排在整卷末端——32/66 关要滑到底才看得见，等于没有。
            // 和顶栏同理：操作不该跟着内容走。滑离当前关时浮出，一键回位。
            if viewMode == .landmark && landmarkScrollAway {
                Button { recenterTick &+= 1 } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.to.line").ffFont(11, weight: .semibold)
                        Text("回到当前").ffFont(11, weight: .medium)
                    }
                    .foregroundColor(Theme.nightTop)
                    .padding(.horizontal, 12).ffPadding(.vertical, 7)
                    .background(Theme.glow).clipShape(Capsule())
                    .shadow(color: Theme.glow.opacity(0.30), radius: 8)
                }
                .buttonStyle(.plain)
                .ffPadding(.trailing, 18)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $settingsOpen) { SettingsView(bank: bank).ffSheetSizing() }
        .sheet(isPresented: $overviewOpen) {
            GlobalOverviewView(bank: bank).environmentObject(profile).ffSheetSizing()
        }
        #if DEBUG
        .sheet(isPresented: $showingTuning) { TuningPanel() }
        .sheet(isPresented: $showingDebugLab) { DebugLabView() }
        #endif
        .onAppear {
            // 首次进入定位到玩家当前所在的区域（世界页默认视图）
            if case .world = viewMode {
                selectedRegion = bank.currentRegion
            }
        }
        #if FF_SHOT
        // M46：截图构建专用，从文件桥打开设置 / 世界总览 sheet 走查 iPad 表单宽度。
        .onReceive(NotificationCenter.default.publisher(for: DeepLink.notification)) { note in
            switch note.object as? String {
            case "settings": settingsOpen = true
            case "overview": overviewOpen = true
            // M47：区域页 / 地标页长文案走查（只在截图构建编译）。
            case "region":
                selectedRegion = .forest
                viewMode = .region
            case "landmark":
                selectedRegion = .forest
                selectedLandmarkID = 0
                viewMode = .landmark
            default: break
            }
        }
        #endif
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .ffMapNavigate)) { note in
            guard let payload = note.object as? String else { return }
            let parts = payload.split(separator: "/").map(String.init)
            // M28：单段（如 "0"）直达区域页，双段（"0/0"）直达地标页。
            guard let rid = parts.first.flatMap({ Int($0) }),
                  let region = ForestRegion(rawValue: rid) else { return }
            selectedRegion = region
            if parts.count >= 2, let lid = Int(parts[1]), bank.landmark(at: lid) != nil {
                selectedLandmarkID = lid
                viewMode = .landmark
            } else {
                viewMode = .region
            }
        }
        #endif
    }

    // MARK: - 世界页大标题
    /// M30：只有世界页在内容里保留 28pt 大标题——它是首页的门面，「萤火归途」值得一个开场。
    /// 区域 / 地标页的页名一律交给固定栏：这两页的标题原来只是「‹ 父级名 + 大标题 + 卡片同名」
    /// 的三层重复，去掉后既少了那块空带，页名也永远看得见。
    private var pageHeading: some View {
        VStack(alignment: .leading, spacing: FFSpace.s(14, hSize)) {
            VStack(alignment: .leading, spacing: 6) {
                Text("萤火归途")
                    .ffFont(28, weight: .bold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Text("从 \(profile.hometown) 出发，点亮整个世界")
                    .ffFont(13).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // 全局进度条（世界页常驻，让玩家永远知道还剩多远）
            globalProgressBar
        }
    }

    // MARK: - 固定顶栏（M30）
    /// 整块「返回 + 页名 + 总览/设置」固定在顶部，只有它下面的内容可滑。
    /// 起因：32/66 关的长卷整页一起滑，滑到中段就没有返回和设置可点，得先滑回顶部。
    private var pinnedTitle: String {
        switch viewMode {
        case .world: return ""
        case .region: return selectedRegion.name
        case .landmark: return bank.landmark(at: selectedLandmarkID)?.name ?? "地标"
        }
    }

    /// PM 标准：标题下补一行轻量进度，把「我在哪」升级成「我打到哪了」，不额外占控件。
    /// M47：必须是 `LocalizedStringKey` —— 之前返回 `String`，`Text(变量)` 是 verbatim，
    /// en/es/fr 下会整行显示中文「已点亮 x/y 盏」。key「已点亮 %lld / %lld 盏」三语已有。
    private var pinnedSubtitle: LocalizedStringKey? {
        switch viewMode {
        case .world: return nil
        case .region:
            let p = bank.regionProgress(selectedRegion)
            return "已点亮 \(p.lit) / \(p.total) 盏"
        case .landmark:
            guard let lm = bank.landmark(at: selectedLandmarkID) else { return nil }
            let p = bank.landmarkProgress(lm)
            return "已点亮 \(p.lit) / \(p.total) 盏"
        }
    }

    /// M58：顶栏呼吸。M47/M51 全局放大字号后，左侧「返回/标题/进度」三行涨到约 100pt，
    /// 右侧按钮与胶囊仍是单行，三者挤在一条 44pt 导航带里 → 主次不分、右上左下失衡。
    /// regular 增加顶栏距状态栏的呼吸、放大返回行到导航栏高度，让返回与右侧按钮/
    /// 胶囊落在同一条视觉带；compact 全部返回原值，iPhone 逐像素不变。
    private var pinnedBarTopInset: CGFloat { FFMetric.value(4, 14, hSize) }
    private var pinnedBarRowGap: CGFloat { FFMetric.value(3, 8, hSize) }
    private var pinnedBackRowHeight: CGFloat { FFMetric.value(18, 44, hSize) }

    private var pinnedBar: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: pinnedBarRowGap) {
                if viewMode != .world {
                    Button {
                        Haptics.tick()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            viewMode = viewMode == .landmark ? .region : .world
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left").ffFont(13, weight: .semibold)
                            Text(viewMode == .landmark
                                 ? LocalizedStringKey(selectedRegion.name)
                                 : "世界地图")
                                .ffFont(13, weight: .medium)
                        }
                        .foregroundColor(Theme.glowSoft)
                        // M58：返回行撑到导航栏高度，与右侧圆按钮/胶囊同一条视觉带。
                        .frame(height: pinnedBackRowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // 热区 ≥44pt：透明命中层贴在按钮底部向上扩，视觉保持原样、不盖住下面的标题。
                    .overlay(alignment: .bottom) {
                        Button {
                            Haptics.tick()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                viewMode = viewMode == .landmark ? .region : .world
                            }
                        } label: { Color.white.opacity(0.001) }
                        .frame(height: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                    }
                    .accessibilityLabel(viewMode == .landmark ? "返回\(selectedRegion.name)" : "返回世界地图")
                }
                if !pinnedTitle.isEmpty {
                    Text(pinnedTitle)
                        .ffFont(26, weight: .bold, design: .rounded)
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                if let subtitle = pinnedSubtitle {
                    Text(subtitle)
                        .ffFont(12, weight: .medium)
                        .foregroundColor(Theme.textSecondary)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 10) {
                // 全局总览打开的是进度总表，不是「回地图」：换掉地图图标，消除与左上角返回的语义重叠。
                Button { overviewOpen = true } label: {
                    Image(systemName: "square.grid.2x2.fill").ffFont(16, weight: .medium)
                        .foregroundColor(Theme.textPrimary).frame(width: FFMetric.value(44, 58, hSize), height: FFMetric.value(44, 58, hSize))
                        .background(Theme.glow.opacity(0.14)).clipShape(Circle())
                        .overlay(Circle().stroke(Theme.glowSoft.opacity(0.4), lineWidth: 1))
                }.buttonStyle(.plain).accessibilityLabel("全局总览")
                Button { settingsOpen = true } label: {
                    Image(systemName: "gearshape.fill").ffFont(18, weight: .medium)
                        .foregroundColor(Theme.textPrimary).frame(width: FFMetric.value(44, 58, hSize), height: FFMetric.value(44, 58, hSize))
                        .background(Theme.glow.opacity(0.14)).clipShape(Circle())
                        .overlay(Circle().stroke(Theme.glowSoft.opacity(0.4), lineWidth: 1))
                }.buttonStyle(.plain).accessibilityLabel("设置")
            }
        }
        .padding(.horizontal, FFLayout.barInset(hSize))
        // M58：regular 用定点 inset 统一三条元素的顶部基准（ffPadding 在 regular 会把 4→6，
        // 与胶囊的 `.padding(.top,6)` 已一致；这里直接写参数避免二次放大），compact 原值 4。
        .padding(.top, pinnedBarTopInset)
        .padding(.bottom, 10)
    }

    private var globalProgressBar: some View {
        let pct = bank.globalProgress
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("世界点亮进度").ffFont(12, weight: .medium).foregroundColor(Theme.textSecondary)
                Spacer()
                Text("\(bank.totalLit) / \(bank.levels.count) · \(Self.percentText(pct))")
                    .ffFont(12, weight: .semibold).foregroundColor(Theme.glowSoft)
                    .monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.textPrimary.opacity(0.10))
                    Capsule().fill(Theme.glowSoft)
                        .frame(width: max(0, g.size.width.ffSafe * CGFloat(pct)))
                }
            }
            .frame(height: FFMetric.value(6, 8, hSize))
        }
    }

    // MARK: - 首页首屏（M34）
    /// 世界地图就是首页：不做第二个"开始游戏"门面页。
    ///
    /// PM 依据：IAA 休闲解谜的每一次多余点击都直接换算成流失，而启动后第一屏要回答的只有
    /// 三个问题——我在哪、我下一步点哪里、今天有什么。这三件事世界地图本来就能答，
    /// 缺的只是"下一步"没有主 CTA：旧版把「继续」做成卡片右下角一枚 22pt 箭头，
    /// 视觉权重还不如 4 张区域卡。现在把「继续第 N 关」升成整屏唯一的实心按钮，
    /// 「全部 N 关」退成角标链接，区域列表退到第二屏——首页职责有了，页面数量没增加。
    private var homeHero: some View {
        let cur = bank.currentLandmark
        let p = bank.landmarkProgress(cur)
        let ordinal = min(p.lit + 1, max(1, p.total))
        return VStack(alignment: .leading, spacing: FFSpace.s(12, hSize)) {
            HStack(spacing: 8) {
                Text("继续")
                    .ffFont(11, weight: .semibold)
                    .tracking(1.4)
                    .foregroundColor(Theme.glowSoft)
                Spacer()
                Button {
                    Haptics.tick()
                    selectedRegion = cur.region
                    selectedLandmarkID = cur.id
                    withAnimation(.easeInOut(duration: 0.22)) { viewMode = .landmark }
                } label: {
                    HStack(spacing: 3) {
                        Text("全部 \(p.total) 关")
                            .ffFont(11, weight: .medium)
                        Image(systemName: "chevron.right")
                            .ffFont(9, weight: .semibold)
                    }
                    .foregroundColor(Theme.textSecondary)
                    .frame(height: FFMetric.value(18, 26, hSize))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看\(cur.name)全部 \(p.total) 关")
            }

            Text(cur.name)
                .ffFont(24, weight: .bold, design: .rounded)
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(p.lit == 0
                 ? "\(cur.intro)第一关从这里开始。"
                 : "已点亮 \(p.lit) 盏，还剩 \(p.total - p.lit) 盏。")
                .ffFont(12)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.textPrimary.opacity(0.10))
                    Capsule().fill(Theme.glowSoft)
                        .frame(width: max(0, g.size.width.ffSafe
                            * CGFloat(p.total > 0 ? Double(p.lit) / Double(p.total) : 0)))
                }
            }
            .frame(height: FFMetric.value(4, 6, hSize))
            .ffPadding(.top, 2)

            // M48：卡片被 ffCardHeight 撑到 294pt 后，若 5 行内容仍按 iPhone
            // 的紧凑间距居中排，就会「内容挤在中间、上下各留一大块」。regular
            // 下插入弹性间隔，把信息组推到卡顶、主按钮压到卡底，呼吸落在两段
            // 之间——Apple action card 的标准节奏。compact 不插入，逐像素不变。
            if FFAdapt.isRegular(hSize) { Spacer(minLength: 0) }

            Button {
                guard let next = bank.level(at: min(bank.currentLevelID, bank.levels.count - 1)) else { return }
                Haptics.tick()
                // 记下这条小径：退出棋盘后地图要落回「刚玩的那座地标」的关卡列表，
                // 而不是又弹回区域页——这是玩家最容易觉得"我的关卡列表不见了"的地方。
                selectedRegion = cur.region
                selectedLandmarkID = cur.id
                viewMode = .landmark
                onSelect(next.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill").ffFont(13, weight: .bold)
                    Text(p.lit == 0 ? "开始第 1 关" : "继续第 \(ordinal) 关")
                        .ffFont(15, weight: .semibold)
                }
                .foregroundColor(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .ffPadding(.vertical, 13)
                .background(Theme.glowSoft)
                .clipShape(Capsule())
                .shadow(color: Theme.glowSoft.opacity(0.28), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(p.lit == 0 ? "开始第 1 关" : "继续第 \(ordinal) 关")
        }
        .ffPadding(16)
        // M47：宽度贴边到 918pt 之后，纵向必须同步长，避免「宽扁条」。
        .ffCardHeight(210)
        .background(Theme.glow.opacity(Theme.mode == .night ? 0.12 : 0.16))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.glowSoft.opacity(0.30), lineWidth: 1))
    }

    /// M60：iPad 首页每日题入口卡（替代已移除的「每晚」tab）。仅 regular 显示。
    /// 与 homeHero 同一套卡片语言，但用「夜色 + 月亮」区别于闯关主线的暖黄。
    /// 完成后显示连续天数（留存钩子），未完成显示「全球同题」引导——文案 key 全部复用
    /// DailyView 已有字符串，不新增本地化条目。点击发 `daily` 深链统一走 ContentView。
    private var dailyCard: some View {
        let done = dailyRecord.isDone()
        return Button {
            Haptics.tick()
            NotificationCenter.default.post(name: DeepLink.notification, object: "daily")
        } label: {
            HStack(spacing: FFSpace.s(16, hSize)) {
                Image(systemName: "moon.stars.fill")
                    .ffFont(30)
                    .foregroundColor(Theme.glowSoft)
                    .frame(width: FFMetric.value(30, 48, hSize))

                VStack(alignment: .leading, spacing: FFSpace.s(6, hSize)) {
                    Text("今晚的萤火")
                        .ffFont(16, weight: .bold, design: .rounded)
                        .foregroundColor(Theme.textPrimary)
                    // 字面量分支而非三目：让系统按 `%lld` 模板查表（三目会退化成
                    // String 走 verbatim，西语/法语下会显示成中文）。
                    Group {
                        if done {
                            Text("今晚已点亮 · 连续 \(dailyRecord.streak) 天")
                        } else {
                            Text("全球同一道题，看看你今晚需要多久")
                        }
                    }
                    .ffFont(12)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .ffFont(13, weight: .semibold)
                    .foregroundColor(Theme.textSecondary)
            }
            .ffPadding(16)
            .ffCardHeight(78)
            .background(Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.04))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18)
                .stroke(Theme.glowSoft.opacity(done ? 0.30 : 0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("今晚的萤火"))
    }

    // MARK: - 世界地图：4 区域竖向卡片流
    private var worldMap: some View {
        VStack(spacing: FFSpace.s(14, hSize)) {
            // 首页第二屏从「4 张卡」变成「四片森林 + 4 张卡」：
            // 玩家需要知道这 4 个条目是同一层级的世界分区，而不是 4 个不同玩法入口。
            HStack {
                Text("四片森林")
                    .ffFont(12, weight: .semibold)
                    .foregroundColor(Theme.textSecondary)
                Spacer()
            }
            .ffPadding(.leading, 2)
            .ffPadding(.top, 4)
            ForEach(ForestRegion.allCases) { region in
                let unlocked = bank.isRegionUnlocked(region)
                let p = bank.regionProgress(region)
                let isCurrent = region == bank.currentRegion
                Button {
                    guard unlocked else { return }
                    Haptics.tick()
                    withAnimation(.easeInOut(duration: 0.22)) {
                        selectedRegion = region
                        viewMode = .region
                    }
                } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(unlocked ? Theme.glow.opacity(0.20) : Theme.textPrimary.opacity(0.06))
                                .frame(width: FFMetric.value(46, 64, hSize), height: FFMetric.value(46, 64, hSize))
                            Image(systemName: FFSymbol.safe(unlocked ? region.symbol : "lock.fill"))
                                .ffFont(20, weight: .medium)
                                .foregroundColor(unlocked ? Theme.glowSoft : Theme.textSecondary.opacity(0.6))
                        }
                        VStack(alignment: .leading, spacing: FFMetric.value(5, 10, hSize)) {
                            HStack(spacing: 6) {
                                Text(region.name).ffFont(FFMetric.value(16, 18, hSize), weight: .semibold)
                                    .foregroundColor(unlocked ? Theme.textPrimary : Theme.textSecondary.opacity(0.7))
                                if isCurrent && unlocked {
                                    Text("进行中").ffFont(FFMetric.value(10, 12, hSize), weight: .semibold)
                                        .foregroundColor(Theme.onAccent).ffPadding(.horizontal, 7).ffPadding(.vertical, 2)
                                        .background(Theme.glowSoft).clipShape(Capsule())
                                }
                            }
                            Text(LocalizedStringKey(unlocked ? region.subtitle : "点亮上一张地图后开启"))
                                .ffFont(FFMetric.value(12, 14, hSize)).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if unlocked {
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.textPrimary.opacity(0.10))
                                        Capsule().fill(Theme.glowSoft.opacity(0.8))
                                            .frame(width: max(0, g.size.width.ffSafe * CGFloat(p.total > 0 ? Double(p.lit) / Double(p.total) : 0)))
                                    }
                                }.frame(height: FFMetric.value(4, 6, hSize))
                                Text("已点亮 \(p.lit)/\(p.total)")
                                    .ffFont(FFMetric.value(11, 13, hSize)).foregroundColor(Theme.glowSoft).monospacedDigit()
                            }
                        }
                        Spacer()
                        if unlocked {
                            Image(systemName: "chevron.right").ffFont(14, weight: .semibold)
                                .foregroundColor(Theme.textSecondary.opacity(0.6))
                        }
                    }
                    .ffPadding(14)
                    .ffCardHeight(96)
                    .background(Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.03))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(isCurrent && unlocked ? Theme.glowSoft.opacity(0.5) : Theme.textPrimary.opacity(0.06), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!unlocked)
            }
        }
    }

    // MARK: - 区域页：5 地标竖向卡片流（迷雾点亮）
    private var regionLandmarks: some View {
        VStack(spacing: FFSpace.s(14, hSize)) {
            let p = bank.regionProgress(selectedRegion)
            Text("已点亮 \(p.lit)/\(p.total) 盏 · \(selectedRegion.subtitle)")
                .ffFont(FFMetric.value(13, 15, hSize)).foregroundColor(Theme.textSecondary)
            if bank.isRegionComplete(selectedRegion) {
                Text(selectedRegion.revealLine)
                    .ffFont(FFMetric.value(13, 15, hSize)).italic().foregroundColor(Theme.glowSoft)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }
            ForEach(bank.landmarks(in: selectedRegion)) { lm in
                let unlocked = bank.isLandmarkUnlocked(lm)
                let prog = bank.landmarkProgress(lm)
                let isCurrent = lm.id == bank.currentLandmark.id
                ZStack(alignment: .trailing) {
                    Button {
                        guard unlocked else { return }
                        Haptics.tick()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            selectedLandmarkID = lm.id
                            viewMode = .landmark
                        }
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                if unlocked {
                                    Circle().fill(prog.lit > 0 ? Theme.glow.opacity(0.20) : Theme.textPrimary.opacity(0.05))
                                        .frame(width: FFMetric.value(56, 76, hSize), height: FFMetric.value(56, 76, hSize))
                                    // M19：专属地标剪影替代通用 SF 符号；点亮态发光、当前站呼吸。
                                    LandmarkSilhouette(id: lm.id, lit: prog.lit > 0,
                                                       size: FFMetric.value(50, 64, hSize), highlighted: isCurrent)
                                } else {
                                    // M28：与地标页语义对齐——不是「禁止通行」，是「等待唤醒」的沉睡萤火。
                                    // 锁图标在同一个世界里有两套隐喻（锁=不许进 / 萤火=等你点亮），统一到后者。
                                    // 不再叠外层 56 底圆：两层同心圆在夜色里看着像一个空环。
                                    ZStack {
                                        Circle().fill(Theme.glow.opacity(Theme.mode == .night ? 0.07 : 0.09))
                                            .frame(width: 38, height: 38).blur(radius: 4)
                                        Circle().fill(Theme.nightTop.opacity(0.55))
                                            .frame(width: 32, height: 32)
                                            .overlay(Circle().stroke(Theme.glowSoft.opacity(0.30), lineWidth: 1))
                                        Circle().fill(Theme.glowSoft.opacity(0.55))
                                            .frame(width: 6, height: 6)
                                    }
                                }
                            }
                            VStack(alignment: .leading, spacing: FFMetric.value(5, 10, hSize)) {
                                HStack(spacing: 6) {
                                    Text(lm.name).ffFont(FFMetric.value(16, 18, hSize), weight: .semibold)
                                        .foregroundColor(unlocked ? Theme.textPrimary : Theme.textSecondary.opacity(0.85))
                                    // M32：完成了就要有「完成」的样子。区域页是玩家的选关目录，
                                    // 旧版已点亮的地标只有一个 32/32 的数字，扫过去和没完成的长得一样。
                                    if prog.total > 0 && prog.lit >= prog.total {
                                        Text("已点亮")
                                            .ffFont(10, weight: .semibold)
                                            .foregroundColor(Theme.onAccent).ffPadding(.horizontal, 7).ffPadding(.vertical, 2)
                                            .background(Theme.glowSoft).clipShape(Capsule())
                                    } else if isCurrent && unlocked {
                                        // M28：0 关时不叫「进行中」——还没开始，叫「开始」。
                                        Text(prog.lit > 0 ? "进行中" : "开始")
                                            .ffFont(10, weight: .semibold)
                                            .foregroundColor(Theme.onAccent).ffPadding(.horizontal, 7).ffPadding(.vertical, 2)
                                            .background(Theme.glowSoft).clipShape(Capsule())
                                    }
                                }
                                // M28：未解锁时描述退到名称之后（旧值 0.7 全亮，副文案比标题还响）。
                                Text(prog.lit > 0 ? lm.revealLine : lm.intro)
                                    .ffFont(FFMetric.value(12, 14, hSize))
                                    .foregroundColor(Theme.textSecondary.opacity(unlocked ? 1 : 0.55))
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                if unlocked {
                                    // M28：点条换成「细进度条 + 数字」。旧点条在 0 关时是一排灰点，
                                    // 读不出"这里有 32 关"，像装饰；数字才是玩家真正要的信息。
                                    HStack(spacing: 8) {
                                        GeometryReader { gg in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Theme.textPrimary.opacity(0.10))
                                                Capsule().fill(Theme.glowSoft.opacity(0.85))
                                                    .frame(width: max(0, gg.size.width.ffSafe
                                                        * CGFloat(prog.total > 0 ? Double(prog.lit) / Double(prog.total) : 0)))
                                            }
                                        }
                                        .frame(height: FFMetric.value(4, 6, hSize))
                                        Text("\(prog.lit) / \(prog.total)")
                                            .ffFont(FFMetric.value(11, 13, hSize), weight: .medium)
                                            .foregroundColor(Theme.glowSoft)
                                            .monospacedDigit()
                                            .fixedSize()
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        // M28：进行中的地标右侧要让出「继续」圆钮的位置。
                        .padding(.trailing, isCurrent && unlocked && prog.lit < prog.total ? 46 : 0)
                        .ffPadding(14)
                        .ffCardHeight(96)
                        .background(Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .stroke(isCurrent && unlocked ? Theme.glowSoft.opacity(0.5) : Theme.textPrimary.opacity(0.06), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(!unlocked)

                    // M28：主流关卡地图的「继续」捷径——整卡进详情看长卷，圆钮直进下一关。
                    // 只给进行中的地标：其它地标没有"下一关"语义，点卡进详情更合理。
                    // 冷启动继续玩从 3 次点击降到 2 次，同时详情入口一个都没少。
                    // M32：已全亮的地标不再给「继续」圆钮——它没有"下一关"了，
                    // 点卡进详情看收束卡才是正解（旧条件只看 isCurrent，最后一座全亮时会指回已通关的关）。
                    if unlocked && isCurrent && prog.lit < prog.total {
                        Button {
                            let idx = min(prog.lit, max(0, lm.range.count - 1))
                            guard let next = bank.level(at: lm.range.lowerBound + idx) else { return }
                            Haptics.tick()
                            // 记下这个地标：退出棋盘后若点卡片进详情，进的还是刚玩的那条河。
                            selectedLandmarkID = lm.id
                            onSelect(next.id)
                        } label: {
                            ZStack {
                                Circle().fill(Theme.glowSoft)
                                    .frame(width: 38, height: 38)
                                    .shadow(color: Theme.glowSoft.opacity(0.45), radius: 8)
                                Image(systemName: "play.fill")
                                    .ffFont(13, weight: .bold)
                                    .foregroundColor(Theme.onAccent)
                                    .offset(x: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .ffPadding(.trailing, 16)
                        .accessibilityLabel("继续第 \(min(prog.lit + 1, prog.total)) 关")
                    }
                }
            }
        }
    }

    // MARK: - 地标页：50 关蜿蜒小径（复用 RegionTrail）
    private func landmarkLevels(width: CGFloat) -> some View {
        let lm = bank.landmark(at: selectedLandmarkID) ?? bank.landmark(at: 0)!
        let r = lm.range
        let levels = r.compactMap { bank.level(at: $0) }
        let prog = bank.landmarkProgress(lm)
        return VStack(spacing: FFSpace.s(20, hSize)) {
            // M19 目的地画像：大剪影随点亮从暗沉到灯火通明，是"点亮这座地标"的情绪回报。
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.03))
                    // 底：暗剪影常驻；上：点亮剪影随进度渐显——进度数字之外的"看得见的成长"。
                    LandmarkSilhouette(id: lm.id, lit: false, size: FFMetric.value(78, 106, hSize))
                    LandmarkSilhouette(id: lm.id, lit: true, size: FFMetric.value(78, 106, hSize))
                        .opacity(prog.total > 0 ? CGFloat(prog.lit) / CGFloat(prog.total) : 0)
                        .animation(.easeInOut(duration: 0.5), value: prog.lit)
                }
                .frame(width: FFMetric.value(92, 124, hSize), height: FFMetric.value(92, 124, hSize))
                VStack(alignment: .leading, spacing: 6) {
                    Text(lm.name)
                        .ffFont(20, weight: .bold, design: .rounded)
                        .foregroundColor(Theme.textPrimary)
                    Text(bank.isLandmarkComplete(lm) ? profile.personalized(lm.revealLine) : lm.intro)
                        .ffFont(12).foregroundColor(Theme.glowSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("已点亮 \(prog.lit)/\(prog.total) · 每通一关，迷雾退去一寸")
                        .ffFont(11).foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            LandmarkTrail(landmark: lm, levels: levels, bank: bank, progress: prog, width: width,
                          tailInset: bank.isLandmarkComplete(lm) ? 92 : 210,
                          onSelect: { level in
                              guard bank.isUnlocked(level.id) else { return }
                              Haptics.tick()
                              onSelect(level.id)
                          })
            // M32：全亮收束卡。旧版全亮只在长卷末端点一颗 sparkles、标题改一行小字，
            // 玩家滑到底仍不知道「这地方结束了、接下来去哪」——完成既没被宣告，也没有出口。
            if bank.isLandmarkComplete(lm) {
                landmarkFinale(lm, prog: prog)
            }
            // 「回底」锚点：全亮时 scrollToCurrent 改滚这里，让收束卡在通关返回后立刻入屏。
            Color.clear.frame(height: 1).id("ffbottom")
            // 全局终章：整张世界全亮时的钩子旁白
            if bank.globalProgress >= 1.0 {
                VStack(spacing: 6) {
                    Image(systemName: "sparkles").ffFont(22).foregroundColor(Theme.glowSoft)
                    Text("从 \(profile.hometown) 的第一点微光，到照亮整个世界——故事还在继续。")
                        .ffFont(13).italic().foregroundColor(Theme.glowSoft)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .padding().background(Theme.glow.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    /// M32：地标全亮的收束卡（完成宣告 + 下一处出口）。
    ///
    /// PM 依据：一座地标是这个游戏最强的情绪单位——玩家点亮的不是一个点，是一整个地方。
    /// 但旧版把「点亮」拆成了三处小信号（标题改一行小字、末端一颗 sparkles、卡片进度 32/32），
    /// 没有一个足够响，也没有任何一个告诉玩家「下一站在哪」。于是玩家滑到底只觉得"没关卡了"。
    ///
    /// 现在把揭幕旁白（revealLine 本来就是为这一刻写的）升成主角，并给两个出口：
    /// 「前往 {下一座}」直进下一处，「回到 {区域}」退回区域页自己挑。
    @ViewBuilder
    private func landmarkFinale(_ lm: Landmark, prog: (lit: Int, total: Int)) -> some View {
        let next = bank.landmark(at: lm.id + 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles").ffFont(12, weight: .semibold)
                Text("\(lm.name) · 已点亮")
                    .ffFont(14, weight: .semibold, design: .rounded)
                Spacer(minLength: 4)
                Text("\(prog.total) / \(prog.total)")
                    .ffFont(11, weight: .medium).monospacedDigit()
            }
            .foregroundColor(Theme.glowSoft)

            // 揭幕旁白：千人千面替换故乡名，是这一座地标独有的那句台词。
            Text(profile.personalized(lm.revealLine))
                .ffFont(15)
                .foregroundColor(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let next {
                Button { travel(to: next) } label: {
                    HStack(spacing: 6) {
                        Text(next.region == lm.region ? "前往 \(next.name)" : "前往 \(next.region.name) · \(next.name)")
                            .ffFont(14, weight: .semibold)
                        Image(systemName: "arrow.right").ffFont(12, weight: .semibold)
                    }
                    .foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .ffPadding(.vertical, 12)
                    .background(Theme.glowSoft).clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("前往下一处：\(next.name)")
            } else {
                Text("从 \(profile.hometown) 的第一点微光，到照亮整个世界——故事还在继续。")
                    .ffFont(14).italic().foregroundColor(Theme.glowSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Haptics.tick()
                withAnimation(.easeInOut(duration: 0.22)) { viewMode = .region }
            } label: {
                Text(next == nil ? "回到世界地图" : "回到 \(lm.region.name)")
                    .ffFont(12, weight: .medium)
                    .foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .ffPadding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .ffPadding(16)
        .background(Theme.glow.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.glowSoft.opacity(0.35), lineWidth: 1))
        .ffPadding(.top, 4)
    }

    /// M32：从收束卡跳去下一座地标。viewMode 不变（地标→地标），所以靠 recenterTick
    /// 触发 `scrollToCurrent` 重新定位——新地标是 0 关，会自动回顶并露出它的地标卡。
    private func travel(to landmark: Landmark) {
        Haptics.tick()
        selectedLandmarkID = landmark.id
        if selectedRegion != landmark.region { selectedRegion = landmark.region }
        withAnimation(.easeInOut(duration: 0.25)) { viewMode = .landmark }
        recenterTick &+= 1
        FFScrollLog("travel → lm=\(landmark.id) \(landmark.name) region=\(landmark.region)")
    }


    /// 不做动画：此时内容高度刚骤减、系统已经在做 clamp，再叠动画会看到二次跳动。
    private func scrollToTop(proxy: ScrollViewProxy) {
        FFScrollLog("scrollToTop → fftop/.top")
        measuredAnchorY = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            proxy.scrollTo("fftop", anchor: .top)
        }
    }

    /// M22：滚动到当前地标的当前关锚点，让视窗默认停在该玩的那一关。
    private func scrollToCurrent(proxy: ScrollViewProxy) {
        let lm = bank.landmark(at: selectedLandmarkID) ?? bank.landmark(at: 0)!
        let idx = min(bank.landmarkProgress(lm).lit, max(0, lm.range.count - 1))
        FFScrollLog("scrollToCurrent lm=\(lm.id) lit=\(bank.landmarkProgress(lm).lit) idx=\(idx) total=\(lm.range.count)")
        measuredAnchorY = nil
        // M32：全亮后目标不再是"当前关"，而是"揭幕卡"。打通最后一关回到地图时，
        // 该看到的是「这里结束了 + 下一处在哪」，而不是停在最后一颗金珠上方的空白里。
        if bank.isLandmarkComplete(lm) {
            FFScrollLog("  → target=ffbottom (已全亮，滚到收束卡)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo("ffbottom", anchor: .bottom) }
                FFScrollLog("  ← scrollTo(ffbottom) fired")
            }
            return
        }
        // M29：前几关（0~3）一屏内本就装得下头部 + 前几关，直接回顶——
        // 让「这是哪条溪谷」永远先行，不把地标卡挤出屏幕。
        if idx <= 3 {
            FFScrollLog("  → target=fftop anchor=top (idx<=3)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("fftop", anchor: .top) }
                FFScrollLog("  ← scrollTo(fftop) fired")
            }
            return
        }
        // M29：不用 anchor 比例定位。实测在 `.position` 布局的画布里，anchor(0.5, 0.32)
        // 会落到 y≈44（等同 .top），比例被吞掉。改用几何：滚到「当前关上方第 3 关」的顶端，
        // 节点间距固定 64pt，于是当前关自然落在 顶部安全区 + 3×64 ≈ 236（屏幕上方 1/3）。
        let anchorIdx = max(0, idx - 3)
        let id = "ffnode-\(lm.id)-\(anchorIdx)"
        FFScrollLog("  → target=\(id) (当前关 idx=\(idx)) anchor=top")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .top) }
            FFScrollLog("  ← scrollTo(\(id)) fired")
        }
    }

    private func chunk<T>(_ array: [T], by size: Int) -> [[T]] {
        guard size > 0 else { return [array] }
        var result: [[T]] = []
        var idx = 0
        while idx < array.count {
            result.append(Array(array[idx..<min(idx + size, array.count)]))
            idx += size
        }
        return result
    }
}

/// 全局总览 sheet：整张世界的完成度 + 4 区域进度，玩家一眼知道还剩多远。
private struct GlobalOverviewView: View {
    @ObservedObject var bank: PuzzleBank
    @EnvironmentObject var profile: PlayerProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        ZStack(alignment: .top) {
            Theme.nightTop.ignoresSafeArea()
            GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("世界总览").ffFont(28, weight: .bold, design: .rounded)
                            .foregroundColor(Theme.textPrimary)
                        Text("从 \(profile.hometown) 出发，已点亮 \(bank.totalLit) / \(bank.levels.count) 盏")
                            .ffFont(13).foregroundColor(Theme.textSecondary)
                    }
                    // 完成度环
                    // M57：环直径/线宽写死 110/14，在放大后的 sheet 里偏小；regular 同步放大。
                    HStack {
                        ZStack {
                            Circle().stroke(Theme.textPrimary.opacity(0.10),
                                            lineWidth: FFMetric.value(14, 20, hSize))
                                .frame(width: FFMetric.value(110, 170, hSize),
                                       height: FFMetric.value(110, 170, hSize))
                            Circle().trim(from: 0, to: CGFloat(bank.globalProgress))
                                .stroke(Theme.glowSoft,
                                        style: StrokeStyle(lineWidth: FFMetric.value(14, 20, hSize), lineCap: .round))
                                .frame(width: FFMetric.value(110, 170, hSize),
                                       height: FFMetric.value(110, 170, hSize))
                                .rotationEffect(.degrees(-90))
                            VStack(spacing: 0) {
                                Text(ForestMapView.percentText(bank.globalProgress))
                                    .ffFont(26, weight: .bold, design: .rounded)
                                    .foregroundColor(Theme.textPrimary).monospacedDigit()
                                Text("已完成").ffFont(11).foregroundColor(Theme.textSecondary)
                            }
                        }
                        Spacer()
                    }
                    .ffPadding(.vertical, 4)

                    VStack(spacing: 12) {
                        ForEach(ForestRegion.allCases) { region in
                            let p = bank.regionProgress(region)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: FFSymbol.safe(region.symbol)).foregroundColor(Theme.glowSoft)
                                    Text(region.name).ffFont(14, weight: .semibold)
                                        .foregroundColor(Theme.textPrimary)
                                    Spacer()
                                    Text("\(p.lit)/\(p.total)").ffFont(13, weight: .medium)
                                        .foregroundColor(Theme.glowSoft).monospacedDigit()
                                }
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Theme.textPrimary.opacity(0.10))
                                        Capsule().fill(Theme.glowSoft)
                                            .frame(width: max(0, g.size.width.ffSafe * CGFloat(p.total > 0 ? Double(p.lit) / Double(p.total) : 0)))
                                    }
                                }.frame(height: FFMetric.value(6, 8, hSize))
                            }
                            .ffPadding(12)
                            .background(Theme.textPrimary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .ffPadding(.horizontal, 20).ffPadding(.top, 70).ffPadding(.bottom, 40)
                // M46：sheet 放宽后限制阅读行宽，外层撑满居中。
                .frame(maxWidth: FFLayout.sheetMaxWidth(hSize))
                .frame(maxWidth: .infinity)
                // M57：iPad page sheet 近全屏高，内容自然高度不足会顶部对齐、下半空一大块。
                // 撑到视口最小高 + 垂直居中（内容超高时照常滚动）；compact 传 0 等价原样。
                .frame(minHeight: FFAdapt.isRegular(hSize) ? geo.size.height : 0, alignment: .center)
            }
            }
            HStack {
                Text("世界总览").ffFont(17, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Button("完成") { dismiss() }.ffFont(14, weight: .medium).foregroundColor(Theme.glowSoft)
            }
            .ffPadding(.horizontal, 20).ffPadding(.vertical, 14)
            .background(Theme.nightTop.opacity(0.94))
        }
        .preferredColorScheme(Theme.mode == .twilight ? .light : .dark)
    }
}

/// 星星点点的夜空背景。
private struct NightSkyBackground: View {
    private let dots: [(CGFloat, CGFloat, CGFloat)] = (0..<40).map { _ in
        (CGFloat.random(in: 0...1), CGFloat.random(in: 0...1), CGFloat.random(in: 0.5...1.8))
    }
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors: [Theme.nightTop, Theme.nightBottom, Theme.nightDeep],
                               startPoint: .top, endPoint: .bottom)
                // 薄暮是黎明微光，不显示星星（浅底上金色点会像脏点）
                if Theme.mode == .night {
                    ForEach(0..<dots.count, id: \.self) { i in
                        Circle()
                            .fill(Theme.glow.opacity(0.5))
                            .frame(width: dots[i].2, height: dots[i].2)
                            .position(x: dots[i].0 * g.size.width.ffSafe, y: dots[i].1 * g.size.height.ffSafe)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 地标专属路径（M20）
/// 核心理念：关卡不再排在通用蛇形网格里，而是沿地标自身的形态分布。
/// 玩家推进的顺序 = 水流/路径延展的顺序；全部点亮后，留下的是一幅「被光勾勒出的地标」。
/// 20 个地标共享一套布局引擎，按 id 选形态；萤火溪谷（id 0）是精做的溪谷样板。

private enum TrailShape {
    case creek        // 溪谷：蜿蜒水流 + 河岸（id 0 重点）
    case stonePath    // 石径：轻微起伏的台阶
    case dunes        // 沙丘/极光：大幅波浪
    case river        // 大河：横向摆动的河道
    case ascent       // 金字塔/塔：底宽顶窄向上收拢
    case rings        // 广场/湖/钟楼：同心环
    case spiral       // 花园/灯塔/天空城：螺旋
    case wall         // 长城：阶梯折线
    case columns      // 神殿石柱：对称双列

    /// 每个地标的形态。按 id 映射（id 即题库顺序，与名字解耦）。
    static func forLandmark(_ id: Int) -> TrailShape {
        switch id {
        case 0: return .creek
        case 1, 3, 11: return .stonePath
        case 2, 4, 10, 14, 19: return .rings
        case 5: return .river
        case 6, 12, 13: return .ascent
        case 7, 15, 16: return .spiral
        case 8: return .wall
        case 9: return .columns
        case 17, 18: return .dunes
        default: return .creek
        }
    }

    /// 这条路径在全亮时叫什么——作为「完成后留下的地图」的文案落点。
    /// M49：这是纯展示文案，必须走本地化。原来返回中文字面量 String，
    /// 被拼进 Text 后走 verbatim，西语/法语界面会漏出中文。
    /// 用 LocalizedStringKey 包住 key（中文 key 本身即 strings 的键）。
    var finishedNameKey: LocalizedStringKey {
        switch self {
        case .creek: return "溪谷"
        case .river: return "长河"
        case .stonePath: return "石径"
        case .dunes: return "沙丘"
        case .ascent: return "塔阶"
        case .rings: return "环场"
        case .spiral: return "旋梯"
        case .wall: return "烽火台"
        case .columns: return "柱廊"
        }
    }

    /// 未点亮时的地形底色（河床 / 山体），双主题各一套。
    /// M23：压暗到"暗流"级别——河是配角，不该比萤火还亮；两端明暗交给 terrain 的遮罩。
    func bedColor(night: Bool) -> Color {
        if night {
            switch self {
            case .creek, .river: return Color(red: 0.11, green: 0.23, blue: 0.26)
            case .dunes: return Color(red: 0.19, green: 0.16, blue: 0.12)
            default: return Theme.glow.opacity(0.10)
            }
        }
        switch self {
        case .creek, .river: return Color(red: 0.46, green: 0.55, blue: 0.53)
        case .dunes: return Color(red: 0.62, green: 0.57, blue: 0.46)
        default: return Theme.glow.opacity(0.12)
        }
    }

    /// 谷壁 / 地形轮廓线颜色。M23：去掉旧的高光描边（夜色下 white 0.28 像塑料管反光），
    /// 只留一层极淡的暗影勾出"谷"的形状，不抢萤火焦点。
    func bankColor(night: Bool) -> Color {
        night ? Color.white.opacity(0.08) : Color(red: 0.56, green: 0.61, blue: 0.59)
    }
}

private struct LandmarkTrail: View {
    let landmark: Landmark
    let levels: [Level]
    @ObservedObject var bank: PuzzleBank
    let progress: (lit: Int, total: Int)
    let width: CGFloat
    /// M32：末端留白。全亮时下方要接揭幕卡，尾巴收短到 92，卡片才不会孤零零浮在空白里。
    var tailInset: CGFloat = 210
    let onSelect: (Level) -> Void

    /// M49：断点从环境读，用来算轨道尺度（分屏落回手机规则）。
    @Environment(\.horizontalSizeClass) private var hSize
    /// M22 视窗：点已完成关弹回忆卡（不进棋盘、不刷星）；偏离视窗时浮出回锚。
    @State private var recallLevel: Level?
    private var shape: TrailShape { TrailShape.forLandmark(landmark.id) }
    /// 节点/轨道/间距的统一放大系数（compact 恒为 1）。
    private var scale: CGFloat { FFLayout.trailScale(width.ffSafe, hSize) }
    private var layout: (points: [CGPoint], height: CGFloat) {
        Self.makeLayout(shape: shape, count: levels.count, width: width.ffSafe,
                        tailInset: tailInset, scale: scale)
    }
    private var points: [CGPoint] { layout.points }
    private var canvasH: CGFloat { layout.height }
    private var lit: Int { min(max(0, progress.lit), levels.count) }
    private var night: Bool { Theme.mode == .night }
    /// 地形/雾洞的基准尺度（取近端尺寸），节点本身再按远近单独缩放。
    private var baseNodeSize: CGFloat { 46 * scale }

    // MARK: - M25 状态分档（全程可见，不再靠渐隐藏节点）
    /// 当前该玩的关（0-based）。已点亮数即下一关序号；全亮则锁在最后一关。
    private var currentIndex: Int { min(lit, max(0, levels.count - 1)) }
    /// 已完成关点开回忆卡；未完成（可玩/未解锁）直接进关。全程可见，不再分"远方隐藏"。
    private func tier(at i: Int) -> Int { i < lit ? 0 : 1 }

    /// M25 主流化：节点全程等大，严格坐在等宽轨道中央。
    /// 旧版近大远小的透视缩放是"飘逸"元凶——远端节点缩到 28 比轨道(37.7)还窄，
    /// 看着像浮在河外。主流关卡地图都是等大节点串在一条路上，靠颜色/呼吸分状态。
    /// M49：节点随列宽放大，iPad 上不再比 iPhone 小一半。
    private func nodeSize(at i: Int) -> CGFloat { (44 * scale).ffSafe }

    /// 分章：按关卡数动态切成若干"程"（约 5 程），每程全亮退一层雾。
    private var chapterSize: Int { max(6, (levels.count + 4) / 5) }
    private var chapterCount: Int { max(1, (levels.count + chapterSize - 1) / chapterSize) }
    private var currentChapter: Int {
        let i = max(0, min(lit, max(0, levels.count - 1)))
        return min(i / chapterSize, chapterCount - 1)
    }
    private func chapterCleared(_ c: Int) -> Bool {
        let s = c * chapterSize, e = min(s + chapterSize, levels.count)
        guard e > s else { return false }
        return (s..<e).allSatisfy { levels[$0].stars > 0 }
    }

    /// M27：画布内的幽灵剪影已移除。上方地标卡（缩略图 + 名称 + 一句话）已经把"这是什么"
    /// 讲清楚了，画布里再来一张 120pt 的同款剪影 = 重复信息 + 一屏 1/4 的无效留白。
    /// 目标感改由「地标卡 + 轨道本身」承担，玩家不必在两张剪影之间来回对比。

    var body: some View {
        let pts = points
        let h = canvasH
        VStack(spacing: 10) {
            // 路径身份：未完成时提示"沿着它走 + 当前第几程"，完成后宣告"它已亮起"。
            HStack(spacing: 6) {
                Image(systemName: lit == levels.count && levels.count > 0 ? "sparkles" : "waveform.path.ecg")
                    .ffFont(11, weight: .semibold)
                // M49：拆成三段 Text 各自查表 —— 直接拼字符串会走 verbatim 漏中文。
                Group {
                    if lit == levels.count && levels.count > 0 {
                        Text("一条") + Text(shape.finishedNameKey) + Text("已被点亮")
                    } else {
                        Text("一条") + Text(shape.finishedNameKey)
                        + Text(" · 第 \(currentChapter + 1)/\(chapterCount) 程")
                    }
                }
                .ffFont(11, weight: .medium)
                Spacer(minLength: 4)
                Text("\(lit)/\(levels.count)")
                    .ffFont(11, weight: .semibold).monospacedDigit()
            }
            .foregroundColor(Theme.glowSoft)
            .frame(maxWidth: .infinity, alignment: .leading)

            ZStack(alignment: .topLeading) {
                fogBase(pts: pts, h: h)
                terrain(pts: pts, lit: lit)
                // 氛围层：微萤 + 河面碎光，让夜是"活的"而非死黑。
                ambientLayer(pts: pts, h: h)
                // 汇流：全亮时的终章标记，沿终点法线外移，避免压在末关节点上。
                if lit == levels.count, levels.count > 0, pts.count >= 2 {
                    let a = pts[pts.count - 2], b = pts[pts.count - 1]
                    let len = max(1, hypot(b.x - a.x, b.y - a.y))
                    let mark = CGPoint(x: b.x + (b.x - a.x) / len * 22 * scale,
                                       y: b.y + (b.y - a.y) / len * 22 * scale)
                    endpoint(mark, kind: "sparkles", active: true)
                }
                // M25 主流化：全程等大节点串在轨道上，状态靠自身颜色/呼吸区分，不再缩放或隐藏。
                // 已完成 → 点开回忆卡；可玩/未解锁 → 直接进关。
                // M29 关键修正：节点层改为**真实纵向流式布局**。
                // 旧写法 `.position(pts[i])` 只改变渲染位置、不改布局帧，而 `scrollTo`
                // 依据布局帧——于是所有节点的 id 在布局上都堆在画布原点，scrollTo(任意关)
                // 一律滚到画布顶部（实测锚点 y=547，目标 236，差 311pt 正是 5 关的间距）。
                // 现在每关占一行、行高 = 相邻节点 y 差，布局帧与视觉位置一致，scrollTo 才准。
                VStack(spacing: 0) {
                    ForEach(0..<min(levels.count, pts.count), id: \.self) { i in
                        let n = nodeSize(at: i)
                        let rowH = i + 1 < pts.count ? max(1, pts[i + 1].y - pts[i].y) : 80 * scale
                        let done = tier(at: i) == 0
                        Color.clear
                            .frame(width: width.ffSafe, height: rowH)
                            .overlay(alignment: .topLeading) {
                                TrailNode(level: levels[i], bank: bank,
                                          onSelect: { lv in
                                              if done { recallLevel = lv }
                                              else { onSelect(lv) }
                                          })
                                    .frame(width: n, height: n)
                                    // 水平按轨道摆动（offset 只挪渲染位置）；垂直由行布局决定，
                                    // 行顶 = pts[i].y - n/2，节点中心正好落在 pts[i].y。
                                    .offset(x: pts[i].x - n / 2)
                                    .id("ffnode-\(landmark.id)-\(i)")
                                    .overlay {
                                        if i == currentIndex {
                                            GeometryReader { g in
                                                Color.clear.preference(
                                                    key: CurrentAnchorPref.self,
                                                    value: g.frame(in: .named("ffScroll")).minY
                                                )
                                            }
                                        }
                                    }
                                    .animation(.easeInOut(duration: 0.3), value: lit)
                            }
                    }
                }
                // 首行前留出画布顶部呼吸位，使行 0 的顶 = pts[0].y - n/2。
                .padding(.top, max(0, (pts.first?.y ?? 0) - nodeSize(at: 0) / 2))
            }
            .frame(width: width.ffSafe, height: h)
        }
        .sheet(item: $recallLevel) { lv in
            RecallCardView(level: lv, landmark: landmark, bank: bank)
        }
    }

    /// 地形（M25 主流化）：一条等宽轨道全程可见，节点严格坐在轨道中央。
    /// 旧版"河床随距离动态渐隐 + 节点透视缩放"是空旷与飘逸的根源——两套独立计算永远对不齐。
    /// 现在轨道从头到尾都在，只在画布首尾做轻微羽化避免硬切；状态交给节点自身的颜色/呼吸。
    private func terrain(pts: [CGPoint], lit: Int) -> some View {
        ZStack {
            if pts.count > 1 {
                // 等宽暗流轨道：宽度固定，和等大节点同尺度，节点落在正中不会飘。
                // M49：线宽/岸线/亮段随 scale 放大，与节点同步变粗，避免"小节点细线"。
                smoothPath(pts).stroke(shape.bedColor(night: night),
                                       lineWidth: (36 * scale).ffSafe)
                // 溪谷/大河：两条极淡水岸线勾出"流"的方向。
                if shape == .creek || shape == .river {
                    bankPath(pts, offset: 18 * scale)
                        .stroke(Theme.glow.opacity(night ? 0.10 : 0.16), lineWidth: 0.8)
                    bankPath(pts, offset: -18 * scale)
                        .stroke(Theme.glow.opacity(night ? 0.10 : 0.16), lineWidth: 0.8)
                }
                // 身后已点亮段：暖金光沿轨道铺过去，是"进度"的直观回报。
                if lit > 1 {
                    smoothPath(Array(pts[0..<lit]))
                        .stroke(Theme.glow.opacity(night ? 0.92 : 0.78), lineWidth: 3.0 * scale)
                        .shadow(color: Theme.glow.opacity(night ? 0.75 : 0.30), radius: night ? 7 : 3)
                }
                // M27 尾流：末关之后不是一刀平切，而是沿最后一段方向渐窄、渐隐入夜色。
                tailWash(pts)
            }
        }
        // 首尾固定羽化：顶部从入画处淡淡起笔、底部收在尾流消散之后。不再随当前关移动。
        .mask(terrainMask(h: canvasH))
    }

    /// 尾流（M27）：从最后一关沿行进方向延伸约 150pt，宽度由 36 线性收到 0，
    /// 再叠一层同方向渐隐——真实溪流是"流进夜色"而不是被剪断的平口。
    /// 旧实现里 stroke 的平端头露在末关正下方，看上去像个直角断口。
    private func tailWash(_ pts: [CGPoint]) -> some View {
        let w = width.ffSafe, h = canvasH
        guard pts.count >= 2, w > 0, h > 0 else { return AnyView(EmptyView()) }
        let p0 = pts[pts.count - 2], p1 = pts[pts.count - 1]
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let len = max(1, hypot(dx, dy))
        let ux = dx / len, uy = dy / len          // 行进方向
        let nx = -uy, ny = ux                     // 法线
        let tailLen: CGFloat = 150 * scale
        let halfW: CGFloat = 18 * scale
        // 锥形：中心线沿方向延伸，半宽线性收到 0，形成自然的"水流收尖"。
        var path = Path()
        var lefts: [CGPoint] = [], rights: [CGPoint] = []
        let steps = 14
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let cx = p1.x + ux * tailLen * t
            let cy = p1.y + uy * tailLen * t
            // 收束曲线：宽处先缓、尾段加快，像水流散开而不是几何锥体。
            let hw = halfW * pow(1 - t, 0.78)
            lefts.append(CGPoint(x: cx + nx * hw, y: cy + ny * hw))
            rights.append(CGPoint(x: cx - nx * hw, y: cy - ny * hw))
        }
        path.move(to: lefts[0])
        for p in lefts.dropFirst() { path.addLine(to: p) }
        for p in rights.reversed() { path.addLine(to: p) }
        path.closeSubpath()
        // 掩膜：从末关到尾尖渐隐，让尖端真正"化"进夜色，而不是留一个可见的收尖。
        let mask = LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black.opacity(0.80), location: 0.22),
                .init(color: .black.opacity(0.30), location: 0.50),
                .init(color: .clear, location: 0.78)
            ],
            startPoint: UnitPoint(x: p1.x / w, y: p1.y / h),
            endPoint: UnitPoint(x: (p1.x + ux * tailLen) / w, y: (p1.y + uy * tailLen) / h)
        )
        // 关键：先给到画布尺寸的 frame，掩膜的 UnitPoint 才是"画布坐标"。
        // 直接对 Path 施加 mask 会用路径自身包围盒做坐标系，渐变落点全错、整片被遮掉。
        return AnyView(
            path.fill(shape.bedColor(night: night))
                .frame(width: w, height: h, alignment: .topLeading)
                .mask(mask)
        )
    }

    /// 首尾羽化遮罩（M26）：只做极短的口部收边，轨道从第一关到最后一关全程完整可见。
    /// 旧值 0.035/0.94 在长卷上会吃掉首尾各 ~80pt 的轨道，视觉上像"路在两头消失"。
    private func terrainMask(h: CGFloat) -> LinearGradient {
        LinearGradient(
            gradient: Gradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.015),
                .init(color: .black, location: 0.985),
                .init(color: .clear, location: 1)
            ]), startPoint: .top, endPoint: .bottom
        )
    }

    /// 氛围层（M23）：沿河缓慢飘动的微萤 + 河面碎光点，让"死黑"变成"活的夜"。
    /// 亮度严格低于当前关（更暗、更小、不用 glowStrong），不抢主角；纯程序化、双主题自适应。
    private func ambientLayer(pts: [CGPoint], h: CGFloat) -> some View {
        ZStack {
            // 稀疏的常驻微萤（不闪烁，只缓慢漂），沿路径法线两侧散布。
            ForEach(0..<min(pts.count, 40), id: \.self) { i in
                let p = pts[i]
                let seed = (i * 37) % 11
                let side: CGFloat = (i % 2 == 0 ? -1 : 1) * (14 + CGFloat(seed) * 2.2)
                let dy = -10 - CGFloat(seed % 5) * 4
                Circle()
                    .fill(Theme.glow.opacity(night ? 0.22 : 0.20))
                    .frame(width: 2.4, height: 2.4)
                    .shadow(color: Theme.glow.opacity(night ? 0.35 : 0), radius: 3)
                    .position(x: p.x + side, y: p.y + dy)
            }
            // 河面碎光：已点亮段上几粒稍亮的浮光，暗示"水在流、萤在飞"。
            if lit > 1 {
                ForEach(0..<min(lit, 32), id: \.self) { i in
                    let p = pts[i]
                    let seed = (i * 17) % 7
                    Circle()
                        .fill(Theme.glowStrong.opacity(night ? 0.5 : 0.42))
                        .frame(width: 2.0, height: 2.0)
                        .shadow(color: Theme.glow.opacity(night ? 0.6 : 0.2), radius: 2.5)
                        .position(x: p.x + (i % 2 == 0 ? -5 : 5), y: p.y - 6 - CGFloat(seed))
                }
            }
        }
        .allowsHitTesting(false)
        .mask(terrainMask(h: h))
    }

    /// M25 主流化：去掉压黑整条轨道的大暗幕（那是"死黑留白"的来源），
    /// 只保留每个已点亮节点处的暖洞，作为"这里亮过"的柔和光晕。
    private func fogBase(pts: [CGPoint], h: CGFloat) -> some View {
        ZStack {
            ForEach(0..<min(levels.count, pts.count), id: \.self) { i in
                if levels[i].stars > 0 {
                    let s = nodeSize(at: i)
                    RadialGradient(
                        gradient: Gradient(colors: [
                            Theme.glow.opacity(night ? 0.30 : 0.15), Theme.glow.opacity(0)
                        ]),
                        center: .center, startRadius: 0, endRadius: s * 1.8
                    )
                    .frame(width: s * 3.6, height: s * 3.6)
                    .position(pts[i])
                }
            }
        }
        .animation(.easeInOut(duration: 0.5), value: lit)
    }

    private func endpoint(_ p: CGPoint, kind: String, active: Bool) -> some View {
        Image(systemName: kind)
            .ffFont(12, weight: .semibold)
            .foregroundColor(active ? Theme.glow : Theme.textSecondary.opacity(0.5))
            .frame(width: 18 * scale, height: 18 * scale)
            .position(p)
    }

    /// Catmull-Rom 转三次贝塞尔：路径精确穿过每个节点，转弯自然圆滑。
    private func smoothPath(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 { path.addLine(to: pts[1]); return path }
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i]
            let p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    /// 河岸：沿路径法线方向偏移整条曲线。
    private func bankPath(_ pts: [CGPoint], offset: CGFloat) -> Path {
        var path = Path()
        guard pts.count > 1 else { return path }
        let shifted = pts.enumerated().map { i, p -> CGPoint in
            let prev = pts[max(i - 1, 0)], next = pts[min(i + 1, pts.count - 1)]
            let dx = next.x - prev.x, dy = next.y - prev.y
            let len = max(1, hypot(dx, dy))
            return CGPoint(x: p.x - dy / len * offset, y: p.y + dx / len * offset)
        }
        path.move(to: shifted[0])
        for i in 0..<(shifted.count - 1) {
            let p0 = shifted[max(i - 1, 0)], p1 = shifted[i]
            let p2 = shifted[i + 1], p3 = shifted[min(i + 2, shifted.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    /// 纵向布局引擎（M25 主流化）：一条等宽、等距、全程可见的蜿蜒路，节点严格坐中央。
    /// 旧版的透视收拢（taper 让远端摆幅塌成直线）+ 节点递减缩放 = 飘逸+棱角的根源，全部去掉。
    /// 现在每关等间距 64pt、横向等幅摆动，轨道是平滑的连续曲线，不收窄不变直。
    static func makeLayout(shape: TrailShape, count: Int, width: CGFloat,
                           tailInset: CGFloat = 210,
                           scale: CGFloat = 1) -> ([CGPoint], CGFloat) {
        let w = width.ffSafe
        let s = max(1, scale)
        // M27：画布内不再放剪影（上方地标卡已有），顶部只留一点呼吸位——
        // 旧值 218 是为 120pt 幽灵剪影腾的场地，剪影删掉后就成了纯空白。
        // M49：起点/尾留白与每关间距按 scale 放大，保持节点密度与 iPhone 一致。
        let startY: CGFloat = 40 * s
        // M27：末端留白 210pt —— 尾流（150pt）在这段空间里渐窄渐隐，
        // 且让"末关 + 尾流"滚到底时落在悬浮标签栏（约 42pt 高）上方，
        // 不然收尾永远被标签栏吞掉，玩家只看到路忽然没了。
        // M32：全亮时下面接了揭幕卡，这段尾巴不再承担"露出收尾"的职责，
        // 传进来的 tailInset 会收到 92，避免卡上方空出近一屏的断口。
        let endY: CGFloat = tailInset * s
        let steps = max(1, count - 1)
        // M26：每关固定 64px（旧 72）——一屏（可视约 680pt）呈现约 10 关，
        // 首屏就能看到"剪影 + 当前关 + 后续若干关"，接近主流单屏地图的观感，
        // 同时仍是长卷结构，能容纳 32/46/66 关而不把节点压到不可点。
        // M49：间距随 scale 放大，让 13″ 上每屏看到的关卡数与 iPhone 接近。
        let span = CGFloat(count) * 64 * s
        let h = startY + span + endY
        var pts: [CGPoint] = []
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(steps)
            let y = startY + t * span
            // M25：全程等幅摆动，无 taper 收拢。横向幅度统一按 w 比例，轨道不塌成直线。
            let mid = w / 2
            var x = mid
            let f = CGFloat(i)
            switch shape {
            case .creek:
                // 溪谷：主流蜿蜒 + 细碎摆动，像水在谷底左右洄游（全程等幅）。
                x += sin(f * 0.62) * w * 0.30
                   + sin(f * 1.9 + 0.6) * w * 0.045
            case .stonePath:
                x += (i % 2 == 0 ? -1 : 1) * w * 0.10
                   + sin(f * 0.42) * w * 0.14
            case .dunes:
                x += sin(f * 0.50) * w * 0.32
            case .river:
                x += sin(f * 0.48) * w * 0.34
                   + cos(f * 0.21) * w * 0.06
            case .ascent:
                x += sin(f * 0.55) * w * 0.26
            case .wall:
                x += (i % 2 == 0 ? -1 : 1) * w * 0.12
                   + sin(f * 0.30) * w * 0.10
            case .columns:
                x = mid + (i % 2 == 0 ? -1 : 1) * w * 0.26
            case .rings:
                x += cos(f * 0.72) * w * 0.30
            case .spiral:
                x += cos(f * 0.80) * w * 0.32
            }
            pts.append(CGPoint(x: x.ffSafe, y: y.ffSafe))
        }
        return (pts, h)
    }
}

/// M22：当前关锚点在 ffScroll 坐标空间的 y，供「回到当前」按钮判断显隐。
private struct CurrentAnchorPref: PreferenceKey {
    static var defaultValue: CGFloat? { nil }
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

/// M22 回忆卡：点已完成的关只回看当时成绩，不进棋盘、不重复加星。
private struct RecallCardView: View {
    let level: Level
    let landmark: Landmark
    @ObservedObject var bank: PuzzleBank
    @Environment(\.dismiss) private var dismiss

    private var ordinal: Int { level.id - landmark.range.lowerBound + 1 }

    var body: some View {
        ZStack {
            Theme.nightTop.ignoresSafeArea()
            VStack(spacing: 18) {
                LandmarkSilhouette(id: landmark.id, lit: true, size: 88)
                VStack(spacing: 6) {
                    Text(landmark.name)
                        .ffFont(20, weight: .bold, design: .rounded)
                        .foregroundColor(Theme.textPrimary)
                    Text("第 \(ordinal) 关 · 已点亮")
                        .ffFont(13).foregroundColor(Theme.glowSoft)
                }
                HStack(spacing: 6) {
                    ForEach(0..<max(1, level.stars), id: \.self) { _ in
                        Image(systemName: "star.fill").ffFont(18).foregroundColor(Theme.glow)
                    }
                }
                Text(landmark.revealLine)
                    .ffFont(13).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                Button { dismiss() } label: {
                    Text("继续旅程")
                        .ffFont(14, weight: .semibold)
                        .foregroundColor(Theme.nightTop)
                        .padding(.horizontal, 28).ffPadding(.vertical, 11)
                        .background(Theme.glow).clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            .ffPadding(24)
        }
        .presentationDetents([.height(300)])
    }
}

/// 蜿蜒小径（M17）：一张环境一条蛇形光路。已点亮节点向外发光、驱散周围迷雾；
/// 未解锁节点被迷雾盖住带锁；当前该玩的节点呼吸脉动、永远一眼可辨。
/// 迷雾用「底层暗色 + 每个已点亮节点一个径向暖光洞」合成，纯 SwiftUI 程序化绘制，
/// 不依赖图片资产（零版权风险、双主题自适应）。
private struct RegionTrail: View {
    let rows: [[Level]]
    @ObservedObject var bank: PuzzleBank
    let progress: (lit: Int, total: Int)
    let width: CGFloat
    let onSelect: (Level) -> Void

    /// 每行节点数：森林 16 关 → 4 列（4 行），小镇 14 / 小岛 10 → 5 列。
    /// 列数直接取每行实际节点数，避免分组数与列数不一致导致节点溢出裁切。
    private var cols: Int { max(1, rows.first?.count ?? 5) }
    private var nodeSize: CGFloat {
        min(50, max(30, (width - 40 - CGFloat(cols - 1) * 10) / CGFloat(cols))).ffSafe
    }
    private var rowHeight: CGFloat { nodeSize * 1.85 }
    private var litCount: Int { progress.lit }
    private var total: Int { progress.total }

    var body: some View {
        let w = width.ffSafe
        let h = CGFloat(max(1, rows.count)) * rowHeight + 20
        ZStack(alignment: .topLeading) {
            // 迷雾底：越暗表示越未探索；已点亮比例越高，整体雾越淡
            fogBase
                .frame(width: w, height: h)
            // 蜿蜒小径连线（在雾之上、节点之下）
            trails(in: w)
                .stroke(Theme.glowSoft.opacity(0.35), lineWidth: 2)
            // 节点
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                ForEach(Array(row.enumerated()), id: \.offset) { colIdx, level in
                    let pos = point(row: rowIdx, col: colIdx, width: w)
                    TrailNode(level: level, bank: bank, onSelect: onSelect)
                        .frame(width: nodeSize, height: nodeSize)
                        .position(x: pos.x, y: pos.y)
                }
            }
        }
        .frame(width: w, height: h)
    }

    /// 迷雾底：整体暗幕 + 每个已点亮节点处一个径向暖洞（用 alpha 反过来挖）。
    private var fogBase: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20)
                .fill(Theme.nightDeep.opacity(Theme.mode == .night ? 0.55 : 0.10))
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                ForEach(Array(row.enumerated()), id: \.offset) { colIdx, level in
                    if level.stars > 0 {
                        let pos = point(row: rowIdx, col: colIdx, width: width.ffSafe)
                        RadialGradient(
                            gradient: Gradient(colors: [
                                Theme.glow.opacity(Theme.mode == .night ? 0.42 : 0.20),
                                Theme.glow.opacity(0.0)
                            ]),
                            center: .center, startRadius: 0,
                            endRadius: nodeSize * 2.2
                        )
                        .frame(width: nodeSize * 4.4, height: nodeSize * 4.4)
                        .position(x: pos.x, y: pos.y)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .animation(.easeInOut(duration: 0.5), value: litCount)
    }

    /// 蛇形路径：按 rows 顺序把相邻节点中心连起来，拐角走圆角折线。
    private func trails(in w: CGFloat) -> Path {
        var path = Path()
        let points = rows.enumerated().flatMap { rowIdx, row in
            row.indices.map { colIdx in point(row: rowIdx, col: colIdx, width: w) }
        }
        guard let first = points.first else { return path }
        path.move(to: first)
        for p in points.dropFirst() { path.addLine(to: p) }
        return path
    }

    private func point(row: Int, col: Int, width w: CGFloat) -> CGPoint {
        let countInRow = rows[row].count
        let spacing = (w - 40) / CGFloat(cols)
        let totalRowW = spacing * CGFloat(max(countInRow - 1, 0))
        // 奇数行视觉左右翻转 → 路径蛇形连续；数据顺序不变，星/解锁仍按关卡 id。
        let visualCol = row % 2 == 1 ? (countInRow - 1 - col) : col
        let x = (w - totalRowW) / 2 + spacing * CGFloat(visualCol)
        let y = rowHeight * CGFloat(row) + rowHeight / 2 + 10
        return CGPoint(x: x.ffSafe, y: y.ffSafe)
    }
}

/// 小径上的单个节点，三态：
///  · 已点亮（stars>0）：暖金萤火 + 星；
///  · 当前可玩（未点亮但已解锁）：呼吸脉动的描边光点（玩家永远知道下一关）；
///  · 未解锁（M23）：沉睡的萤火（暗金光点 + 光茧），不再是锁。
private struct TrailNode: View {
    let level: Level
    @ObservedObject var bank: PuzzleBank
    let onSelect: (Level) -> Void
    @State private var pulsing = false
    /// M58：星星偏移 / 星间距按断点分开。节点随 trailScale 放大到 66pt 后，
    /// 旧的 `.offset(y:4)` / `spacing:1` 不跟随 → 三星紧贴光团下巴（图4）。
    @Environment(\.horizontalSizeClass) private var hSize

    private var lit: Bool { level.stars > 0 }
    private var unlocked: Bool { bank.isUnlocked(level.id) }
    private var isCurrent: Bool { !lit && unlocked }
    /// 地标内序号（长卷上玩家看到的"第 n 关"），不是全局关卡号。
    private var ordinal: Int {
        guard let lm = bank.landmark(containing: level.id) else { return level.id + 1 }
        return level.id - lm.range.lowerBound + 1
    }

    var body: some View {
        Button { onSelect(level) } label: {
            ZStack {
                if lit {
                    // M26：辉光收敛（旧 blur 6 + shadow 8 会让相邻已完成节点糊成一串）。
                    // 视觉直径 34 落在 44 的触控框里——既保 HIG 可点，又留出节点间隙。
                    Circle().fill(Theme.glow.opacity(0.22)).blur(radius: 5)
                    Circle().fill(Theme.glowStrong)
                        .overlay(Circle().stroke(Theme.glow, lineWidth: 1.2))
                        .shadow(color: Theme.glow.opacity(0.55), radius: 5)
                } else if isCurrent {
                    Circle().fill(Theme.glow.opacity(0.18))
                        .scaleEffect(pulsing ? 1.22 : 1.0)
                        .opacity(pulsing ? 0.5 : 0.9)
                    Circle().fill(Theme.nightTop)
                        .overlay(Circle().stroke(Theme.glowSoft, lineWidth: 2))
                    Image(systemName: "play.fill")
                        .ffFont(10, weight: .semibold)
                        .foregroundColor(Theme.glowSoft)
                } else {
                    // M23：沉睡的萤火（非锁）——一枚收拢的暗金光点，外面裹着薄薄的光茧。
                    // 语义从"禁止通行"翻成"等待唤醒"：看得见、想点亮，和萤火世界观一致。
                    Circle().fill(Theme.glow.opacity(Theme.mode == .night ? 0.10 : 0.14))
                        .blur(radius: 4)
                    Circle().fill(Theme.nightTop.opacity(0.55))
                        .overlay(Circle().stroke(Theme.glowSoft.opacity(0.42), lineWidth: 1))
                    Circle().fill(Theme.glowSoft.opacity(0.85))
                        .frame(width: 4, height: 4)
                }
            }
            .ffPadding(5)      // 视觉直径 34 / 触控 44
        }
        .buttonStyle(.plain)
        .disabled(!unlocked)
        // M34：节点本身没有文字，VoiceOver 默认只会读出"按钮"。
        // 用「第几关 + 状态」两个字段把长卷读成一条可导航的列表。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(ordinal) 关\(bank.upgradeLevelIDs.contains(level.id) ? "，棋盘升级关" : "")\(bank.timedLevelIDs.contains(level.id) ? "，竞速关" : "")")
        .accessibilityValue(lit ? "已点亮，\(level.stars) 星" : (unlocked ? "可挑战" : "尚未点亮"))
        .onAppear {
            if isCurrent {
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulsing = true }
            }
        }
        .overlay(alignment: .bottom) {
            if lit {
                HStack(spacing: FFMetric.value(1, 4, hSize)) {
                    ForEach(0..<level.stars, id: \.self) { _ in
                        Image(systemName: "star.fill")
                            .ffFont(7)
                            .foregroundColor(Theme.glow)
                    }
                }
                .offset(y: FFMetric.value(4, 13, hSize))
            }
        }
        // M35 尺寸升级关：右上角小角标提示"这关格子会变大"。不用数字全写，
        // 一枚「✦+」足够在长卷里区别于普通节点；VoiceOver 另有完整播报。
        .overlay(alignment: .topTrailing) {
            if bank.upgradeLevelIDs.contains(level.id) {
                Text("+")
                    .ffFont(9, weight: .bold, design: .rounded)
                    .foregroundColor(Theme.nightTop)
                    .frame(width: 12, height: 12)
                    .background(Theme.glowSoft)
                    .clipShape(Circle())
                    .offset(x: 1, y: -1)
            }
        }
        // M38 竞速关：左上角小闹钟角标，与右上角的升级角标分居两侧、互不遮挡。
        .overlay(alignment: .topLeading) {
            if bank.timedLevelIDs.contains(level.id) {
                Image(systemName: "timer")
                    .ffFont(8, weight: .bold)
                    .foregroundColor(Theme.nightTop)
                    .frame(width: 12, height: 12)
                    .background(Theme.glowSoft)
                    .clipShape(Circle())
                    .offset(x: -1, y: -1)
            }
        }
    }
}

/// 全局设置（M17）：把散落在游戏页/首页的开关收口到一处，任何页面都能到达。
///  · 音效 —— 绑定 SoundEngine.sfxEnabled（即 sfx.place），同时控制落子/错误/通关仪式音；
///  · 触感 —— 绑定 Haptics.enabled；
///  · 外观 —— 夜色 / 薄暮二选一。
/// 单列竖向流、统一控件视觉权重，遵循 Apple 风格排版。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var hSize
    @ObservedObject var bank: PuzzleBank
    @ObservedObject private var theme = ThemeStore.shared
    @AppStorage("sfx.place") private var soundOn = true
    @AppStorage("haptics.enabled") private var hapticsOn = true
    /// 重置进度是不可撤销操作，必须二次确认（Apple HIG：破坏性动作不能一键完成）。
    @State private var confirmReset = false
    @State private var showPrivacy = false

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.nightTop.ignoresSafeArea()
            GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    // 页名已经在固定栏里（sheet 的标题位），正文不再重复一遍 28pt 大字：
                    // 同一屏出现两个「设置」只是把首屏高度让给了一句重复信息。
                    Text("一次设置，全游戏生效——包含结算页的通关音效。")
                        .ffFont(12)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .ffPadding(.top, 2)

                    settingsGroup("反馈") {
                        toggleRow(icon: soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill",
                                  title: "音效", subtitle: "落子、点错、通关仪式音",
                                  isOn: $soundOn, divider: true)
                        toggleRow(icon: "hand.tap.fill",
                                  title: "触感反馈", subtitle: "落子与点错的震动",
                                  isOn: $hapticsOn, divider: false)
                    }

                    settingsGroup("外观") {
                        VStack(alignment: .leading, spacing: 10) {
                            themeButton(.night, title: "夜色", subtitle: "深色星空，萤火最亮")
                            themeButton(.twilight, title: "薄暮", subtitle: "浅色纸感，黎明微光")
                        }
                        .ffPadding(14)
                    }

                    settingsGroup("游戏进度") {
                        plainRow(icon: "sparkles",
                                 title: "已点亮 \(bank.totalLit) / \(bank.levels.count) 盏",
                                 subtitle: "下一站 · \(bank.currentLandmark.name)",
                                 trailing: nil, divider: true) {}
                        plainRow(icon: "arrow.counterclockwise",
                                 title: "重置进度",
                                 subtitle: "清空所有星数与解锁，从头再点亮一次",
                                 trailing: nil, divider: false, tint: Theme.strongForbidden) {
                            confirmReset = true
                        }
                    }

                    settingsGroup("关于") {
                        plainRow(icon: "lightbulb.fill",
                                 title: "玩法说明",
                                 subtitle: "三条规则，随时再看一遍",
                                 trailing: nil, divider: true) {
                            // 先收起设置 sheet，再让 ContentView 把引导盖到最上层。
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                NotificationCenter.default.post(name: .ffOpenRulesGuide, object: nil)
                            }
                        }
                        plainRow(icon: "leaf.fill",
                                 title: "萤火密林",
                                 subtitle: "一款安静的点灯解谜",
                                 trailing: versionText, divider: true) {}
                        plainRow(icon: "hand.raised.fill",
                                 title: "隐私说明",
                                 subtitle: "不联网、不采集、不追踪",
                                 trailing: nil, divider: true) { showPrivacy = true }
                        plainRow(icon: "envelope.fill",
                                 title: "意见反馈",
                                 subtitle: "遇到卡关或想提建议，写信给我",
                                 trailing: nil, divider: false) {
                            if let url = URL(string: "mailto:feedback@glimmerwood.app?subject=萤火密林%20反馈") {
                                openURL(url)
                            }
                        }
                    }

                    Text("在夜里点亮 950 盏灯。慢慢来，光不会跑。")
                        .ffFont(11)
                        .foregroundColor(Theme.textSecondary.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .ffPadding(.top, 4)
                }
                .ffPadding(.horizontal, 20)
                .ffPadding(.top, 70)
                .ffPadding(.bottom, 40)
                // M46：sheet 放宽后限制阅读行宽（720pt），外层再撑满使其居中。
                .frame(maxWidth: FFLayout.sheetMaxWidth(hSize))
                .frame(maxWidth: .infinity)
                // M57：同世界总览，iPad 视口高内垂直居中；compact 传 0 等价原样。
                .frame(minHeight: FFAdapt.isRegular(hSize) ? geo.size.height : 0, alignment: .center)
            }
            }

            HStack {
                Text("设置")
                    .ffFont(17, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Button("完成") { dismiss() }
                    .ffFont(14, weight: .medium)
                    .foregroundColor(Theme.glowSoft)
            }
            .ffPadding(.horizontal, 20)
            .ffPadding(.vertical, 14)
            .background(Theme.nightTop.opacity(0.94))
        }
        .preferredColorScheme(theme.mode == .twilight ? .light : .dark)
        .alert("重置进度？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                Haptics.tick()
                bank.resetProgress()
            }
        } message: {
            Text("所有已点亮的关卡会重新暗下来，进度无法恢复。音效、主题和故乡名不受影响。")
        }
        // 二级弹窗保持系统 formSheet：page sheet 之上再盖一张 page sheet 会叠成全屏套全屏，
        // 不符合模态层级。内容同样受 720pt 阅读上限保护。
        .sheet(isPresented: $showPrivacy) { PrivacyView() }
    }

    private func settingsGroup<Content: View>(_ title: LocalizedStringKey,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .ffFont(12, weight: .semibold)
                .foregroundColor(Theme.textSecondary)
                .ffPadding(.leading, 2)
            VStack(spacing: 0) { content() }
                .background(Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.03))
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func toggleRow(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey,
                           isOn: Binding<Bool>, divider: Bool) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: FFSymbol.safe(icon))
                    .ffFont(16, weight: .medium)
                    .foregroundColor(Theme.glowSoft)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ffFont(14, weight: .medium)
                    Text(subtitle)
                        .ffFont(11)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
        .tint(Theme.glowSoft)
        .ffPadding(.horizontal, 14)
        .ffPadding(.vertical, 11)
        .overlay(alignment: .bottom) {
            if divider {
                Rectangle()
                    .fill(Theme.textPrimary.opacity(0.08))
                    .frame(height: 1)
                    .ffPadding(.leading, 50)
            }
        }
    }

    private func themeButton(_ mode: Theme.Mode, title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        let active = theme.mode == mode
        return Button { theme.set(mode) } label: {
            HStack(spacing: 12) {
                Image(systemName: mode == .night ? "moon.stars.fill" : "sun.max.fill")
                    .ffFont(16, weight: .medium)
                    .foregroundColor(Theme.glowSoft)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).ffFont(14, weight: .medium)
                    Text(subtitle)
                        .ffFont(11)
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Theme.glowSoft)
                }
            }
            .foregroundColor(Theme.textPrimary)
            .ffPadding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 设置页通用行：icon + 标题副标题 + 可选右侧值。
    /// tint 用于「重置进度」这类破坏性动作——只改图标与标题颜色，不额外加红色块，
    /// 与 Apple 设置里的危险项一致：靠文字色提示风险，不靠整行染色制造焦虑。
    private func plainRow(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey,
                          trailing: String?, divider: Bool, tint: Color? = nil,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: FFSymbol.safe(icon))
                    .ffFont(16, weight: .medium)
                    .foregroundColor(tint ?? Theme.glowSoft)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .ffFont(14, weight: .medium)
                        .foregroundColor(tint ?? Theme.textPrimary)
                    Text(subtitle)
                        .ffFont(11)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing)
                        .ffFont(12)
                        .foregroundColor(Theme.textSecondary)
                        .monospacedDigit()
                }
            }
            .ffPadding(.horizontal, 14)
            .ffPadding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if divider {
                Rectangle()
                    .fill(Theme.textPrimary.opacity(0.08))
                    .frame(height: 1)
                    .ffPadding(.leading, 50)
            }
        }
    }
}

/// 隐私说明：本地一页，不跳浏览器。
/// 「不联网、不采集」是这个产品的卖点之一，值得在 App 内说清楚，而不是只藏在商店页。
private struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSize
    @ObservedObject private var theme = ThemeStore.shared

    private let points: [(String, LocalizedStringKey)] = [
        ("wifi.slash", "不联网。所有谜题都在安装包里，没有服务器，也没有账号。"),
        ("person.crop.circle.badge.xmark", "不采集。没有统计 SDK、没有广告 SDK，也不知道你是谁。"),
        ("internaldrive", "只存在这台设备上。星数、解锁、主题、故乡名都写在本地，卸载即消失。"),
        ("hand.raised", "不追踪。不做跨 App 追踪，也不申请任何系统权限。")
    ]

    var body: some View {
        ZStack(alignment: .top) {
            Theme.nightTop.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("萤火密林不需要你的任何信息，也能玩完 950 关。")
                        .ffFont(13)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .ffPadding(.top, 2)
                    VStack(spacing: 0) {
                        ForEach(Array(points.enumerated()), id: \.offset) { idx, item in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: item.0)
                                    .ffFont(16, weight: .medium)
                                    .foregroundColor(Theme.glowSoft)
                                    .frame(width: 24)
                                    .padding(.top, 1)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.1)
                                        .ffFont(13)
                                        .foregroundColor(Theme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .ffPadding(14)
                            .overlay(alignment: .bottom) {
                                if idx < points.count - 1 {
                                    Rectangle().fill(Theme.textPrimary.opacity(0.08))
                                        .frame(height: 1).ffPadding(.leading, 50)
                                }
                            }
                        }
                    }
                    .background(Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.03))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .ffPadding(.horizontal, 20)
                .ffPadding(.top, 70)
                .ffPadding(.bottom, 40)
                // M46：sheet 放宽后限制阅读行宽，外层撑满居中。
                .frame(maxWidth: FFLayout.sheetMaxWidth(hSize))
                .frame(maxWidth: .infinity)
            }
            HStack {
                Text("隐私说明")
                    .ffFont(17, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Button("完成") { dismiss() }
                    .ffFont(14, weight: .medium)
                    .foregroundColor(Theme.glowSoft)
            }
            .ffPadding(.horizontal, 20)
            .ffPadding(.vertical, 14)
            .background(Theme.nightTop.opacity(0.94))
        }
        .preferredColorScheme(theme.mode == .twilight ? .light : .dark)
    }
}

// MARK: - M15 Debug 场景实验室（整块仅在 DEBUG 构建编译）
#if DEBUG

/// 可复现的验证场景。每个 case 都对应一段真实用户反馈或一次回归缺口，
/// 避免在模拟器里靠「手工点半天」才能凑出状态。
enum DebugScenario: String, CaseIterable, Identifiable {
    case plain          // 仅打开关卡，作为像素位置比对的空白对照组
    case mistake        // M14 错误落子红 ✕（此前截图回归欠账）
    case mistakeHold    // 定格 6s，供截图
    case mistakeTwice   // 验证 conflictToken 不会串扰
    case hint           // M14 提示气泡 + 棋盘不位移
    case strokeMix      // M9 预先标第 3 格再划整行
    case deadlock       // 非解格落子
    case solve          // 自动通关 → 成功结算
    case fail           // 三心耗尽 → 失败过场 + 失败结算
    case exitConfirm    // M10 退出确认面板
    case tuning         // M3 手感调参面板

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain:        return "仅打开关卡（对照组）"
        case .mistake:      return "错误落子 · 红 ✕"
        case .mistakeHold:  return "错误落子 · 定格 6 秒"
        case .mistakeTwice: return "连点两次错"
        case .hint:         return "提示气泡"
        case .strokeMix:    return "滑动标记回归"
        case .deadlock:     return "非解格落子"
        case .solve:        return "自动通关 · 成功结算"
        case .fail:         return "三心耗尽 · 失败结算"
        case .exitConfirm:  return "退出确认面板"
        case .tuning:       return "手感调参面板"
        }
    }

    var detail: String {
        switch self {
        case .plain:        return "不触发任何状态，用于比对棋盘像素位置、截空状态"
        case .mistake:      return "格子内单一红 ✕、扣一心、无底部横幅、棋盘不位移"
        case .mistakeHold:  return "同上，但驻留 6 秒，专门用来截图与逐帧检查"
        case .mistakeTwice: return "0.3 秒内连错两次，验证第 1 次的延时清理不抹掉第 2 次"
        case .hint:         return "提示气泡出现/消失时棋盘像素位置必须完全不动"
        case .strokeMix:    return "先标第 3 格，再一笔划过整行 → 应整行全标记"
        case .deadlock:     return "落一个不在唯一解里的格子，检查冲突反馈"
        case .solve:        return "按题库解逐步落子，验证汇聚动画与成功结算页"
        case .fail:         return "萤火熄灭过场 1.4s 后进入失败结算页"
        case .exitConfirm:  return "fullScreenCover 内自定义面板，不用系统 alert"
        case .tuning:       return "夜色节奏 / 星级阈值 / 冲突驻留时长"
        }
    }

    var icon: String {
        switch self {
        case .plain:        return "square.dashed"
        case .mistake, .mistakeHold, .mistakeTwice, .deadlock: return "xmark.circle"
        case .hint:         return "lightbulb"
        case .strokeMix:    return "hand.draw"
        case .solve:        return "sparkles"
        case .fail:         return "flame"
        case .exitConfirm:  return "door.left.hand.open"
        case .tuning:       return "slider.horizontal.3"
        }
    }
}

/// 场景调度器：UI 按钮与深链走完全相同的 arm → launch → consume 路径。
/// 用通知复用 ContentView 已有的深链监听，因此 ContentView 不需要新增任何状态。
@MainActor
final class DebugLab: ObservableObject {
    static let shared = DebugLab()

    @Published var pending: DebugScenario? = nil
    /// 定格红 ✕（供 GameState 读取）
    @Published private(set) var holdConflict = false

    func arm(_ scenario: DebugScenario) {
        pending = scenario
        holdConflict = (scenario == .mistakeHold)
    }

    func consume() -> DebugScenario? {
        let scenario = pending
        pending = nil
        return scenario
    }

    /// 打开指定关卡（复用 ContentView 的 level: 深链处理）。
    /// 先 post "close" 再 post "level:N"，强制重建 GameView —— 否则连续测同一关时
    /// fullScreenCover(item:) 的 item 不变，GameView.onAppear 不会跑，场景会被静默吞掉。
    func launch(level: Int) {
        NotificationCenter.default.post(name: DeepLink.notification, object: "close")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NotificationCenter.default.post(name: DeepLink.notification, object: "level:\(level)")
        }
    }

    /// 深链入口：glimmerwood://debug/<scenario>/<level>
    static func handle(_ path: String) {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, let scenario = DebugScenario(rawValue: parts[1]) else { return }
        shared.arm(scenario)
        shared.launch(level: parts.count >= 3 ? (Int(parts[2]) ?? 0) : 0)
    }
}

/// 场景实验室页面。单列竖向流、清晰分组、统一控件视觉权重（与游戏内操作区一致）。
/// 说明文字给足整行宽度，不在窄列里断句。
/// ContentView 也会通过 glimmerwood://debuglab 呈现本页，故为 internal 而非 file-private。
struct DebugLabView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var levelIndex = 0
    @State private var status: String = "选择一个场景，会自动进入所选关卡并触发。"

    private let levelOptions: [(Int, String)] = [
        (0, "1关 6×6"), (30, "31关 8×8"), (36, "37关 8×8")
    ]
    private var levelID: Int { levelOptions[levelIndex].0 }

    private let cueRows: [(SoundCue, String, String)] = [
        (.place,     "落子 · 清脆三连",   "M12 · 0.30s"),
        (.conflict,  "错误落子 · 双闷击", "M14 · 0.20s"),
        (.undo,      "撤销 · 极短下行",   "M14 · 0.14s"),
        (.bloom,     "通关 · 双峰长音",   "M11 · 1.50s"),
        (.dissolve,  "失败消散",          "M6 · 1.30s"),
        (.gather,    "漫天荧光铺开",      "M6 · 1.50s"),
        (.sparkle,   "汇聚闪光",          "M6 · 0.50s"),
        (.flutter,   "振翅",              "M6 · 0.50s"),
        (.pad,       "氛围音床",          "M6 · 2.90s"),
    ]

    var body: some View {
        ZStack(alignment: .top) {
            Theme.nightTop.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    introCard
                    section("测试关卡") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("测试关卡", selection: $levelIndex) {
                                ForEach(0..<levelOptions.count, id: \.self) { i in
                                    Text(levelOptions[i].1).tag(i)
                                }
                            }
                            .pickerStyle(.segmented)
                            Text("第 1 关是 6×6，第 31 / 37 关是 8×8；第 37 关是之前被怀疑「死局」、后经穷举证明唯一解的那关。")
                                .ffFont(11)
                                .foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .ffPadding(14)
                    }
                    section("错误与操作反馈 · M14 回归欠账") {
                        let cases: [DebugScenario] = [.plain, .mistake, .mistakeHold,
                                                      .mistakeTwice, .hint, .strokeMix, .deadlock]
                        ForEach(Array(cases.enumerated()), id: \.offset) { i, s in
                            sceneRow(s, divider: i < cases.count - 1)
                        }
                    }
                    section("结算 · 过场 · 面板") {
                        ForEach(Array([DebugScenario.solve, .fail, .exitConfirm, .tuning].enumerated()), id: \.offset) { i, s in
                            sceneRow(s, divider: i < 3)
                        }
                    }
                    section("音效试听 · 不进入关卡") {
                        ForEach(Array(cueRows.enumerated()), id: \.offset) { i, item in
                            cueRow(item.0, item.1, item.2, divider: i < cueRows.count - 1)
                        }
                    }
                    section("当前测试条件") {
                        VStack(alignment: .leading, spacing: 8) {
                            conditionRow("主题", Theme.mode == .twilight ? "薄暮（浅色）" : "夜色（深色）")
                            conditionRow("全局音效", SoundEngine.sfxEnabled ? "开" : "关（试听将无声）")
                            conditionRow("题库关卡", "\(PuzzleBank.shared.levels.count) 关")
                            conditionRow("构建", "DEBUG · Release 自动剔除本入口")
                        }
                        .ffPadding(14)
                    }

                    Text(status)
                        .ffFont(11)
                        .foregroundColor(Theme.textSecondary.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 30)
                }
                .ffPadding(.horizontal, 20)
                .ffPadding(.top, 66)
            }

            HStack {
                Text("Debug 实验室")
                    .ffFont(17, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Button("关闭") { dismiss() }
                    .ffFont(14, weight: .medium)
                    .foregroundColor(Theme.glowSoft)
            }
            .ffPadding(.horizontal, 20)
            .ffPadding(.vertical, 14)
            .background(Theme.nightTop.opacity(0.94))
        }
        .preferredColorScheme(Theme.mode == .twilight ? .light : .dark)
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("点一下，复现一个场景")
                .ffFont(15, weight: .semibold)
                .foregroundColor(Theme.textPrimary)
            Text("每个按钮会先关闭本页，再自动进入上方所选关卡并触发对应状态。音效组则就地播放，不跳页。本页与首页入口都包在 #if DEBUG 里，Release 构建会被编译器整块剔除，不需要上线前手动删。")
                .ffFont(11)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .ffPadding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.glow.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.glowSoft.opacity(0.35), lineWidth: 1))
    }

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .ffFont(12, weight: .semibold)
                .foregroundColor(Theme.textSecondary)
                .ffPadding(.leading, 2)
            VStack(spacing: 0) { content() }
                .background(Theme.textPrimary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func sceneRow(_ s: DebugScenario, divider: Bool) -> some View {
        Button {
            run(s)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: FFSymbol.safe(s.icon))
                    .ffFont(15, weight: .semibold)
                    .foregroundColor(Theme.glowSoft)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title)
                        .ffFont(14, weight: .medium)
                        .foregroundColor(Theme.textPrimary)
                    Text(s.detail)
                        .ffFont(11)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .ffFont(11, weight: .semibold)
                    .foregroundColor(Theme.textSecondary.opacity(0.5))
            }
            .ffPadding(.horizontal, 14)
            .ffPadding(.vertical, 11)
            .contentShape(Rectangle())
            .dividerIf(divider)
        }
        .buttonStyle(.plain)
    }

    private func cueRow(_ cue: SoundCue, _ title: String, _ detail: String,
                        divider: Bool) -> some View {
        Button {
            SoundEngine.shared.warmUp()
            SoundEngine.shared.play(cue)
            status = "已播放：\(title)　·　\(detail)"
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "speaker.wave.2")
                    .ffFont(14, weight: .semibold)
                    .foregroundColor(Theme.glowSoft)
                    .frame(width: 24)
                Text(title)
                    .ffFont(14, weight: .medium)
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 4)
                Text(detail)
                    .ffFont(11)
                    .foregroundColor(Theme.textSecondary)
            }
            .ffPadding(.horizontal, 14)
            .ffPadding(.vertical, 11)
            .contentShape(Rectangle())
            .dividerIf(divider)
        }
        .buttonStyle(.plain)
    }

    private func conditionRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).ffFont(12).foregroundColor(Theme.textSecondary)
            Spacer()
            Text(value).ffFont(12, weight: .medium).foregroundColor(Theme.textPrimary)
        }
    }

    private func run(_ s: DebugScenario) {
        DebugLab.shared.arm(s)
        status = "已触发：\(s.title)"
        dismiss()
        // 等 sheet 收起再呈现 fullScreenCover，避免两个 presented 层级互相吞掉
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            DebugLab.shared.launch(level: levelID)
        }
    }
}

private extension View {
    /// 列表行之间的内缩分隔线；最后一行不加。
    @ViewBuilder
    func dividerIf(_ show: Bool) -> some View {
        if show {
            self.overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Theme.textPrimary.opacity(0.08))
                    .frame(height: 1)
                    .ffPadding(.leading, 50)
            }
        } else {
            self
        }
    }
}
#endif
