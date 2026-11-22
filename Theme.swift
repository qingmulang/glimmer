import SwiftUI
import Combine

/// 主题状态广播器：Theme.mode 变更时发通知，驱动视图树重建重算所有 Theme.xxx。
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    @Published private(set) var version = 0
    /// 当前外观模式。以前只广播 version，系统的 preferredColorScheme 无法跟随主题，
    /// 导致薄暮（浅底）仍强制 .dark：tab bar、sheet 抓手指、alert 全是深灰，与页面割裂。
    @Published private(set) var mode: Theme.Mode

    private init() { self.mode = Theme.mode }

    func toggle() {
        set(mode == .night ? .twilight : .night)
    }

    /// 直接指定主题（设置页用：夜色 / 薄暮二选一）。同值不广播，避免无谓重建。
    func set(_ newMode: Theme.Mode) {
        guard newMode != mode else { return }
        mode = newMode
        Theme.mode = newMode
        version += 1
    }
}

/// 全局视觉主题：夜森林 + 暖光萤火。支持「夜色 / 薄暮」双主题动态切换。
/// 薄暮是浅色纸感主题——不是白天，而是黎明微光，解决暗背景下部分用户看不清的问题，
/// 同时保留萤火意象（金芯+深描边代替纯辉光）。所有 View 引用 Theme.xxx 不变，切换后自动重算。
enum Theme {
    // MARK: 主题模式（持久化，UserDefaults 默认夜色）
    enum Mode: String { case night = "night"; case twilight = "twilight" }
    static var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: "theme.mode") ?? "") ?? .night }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "theme.mode") }
    }
    private static var isTwilight: Bool { mode == .twilight }

    // M10 薄暮重做：以前是「夜色三色换成浅色」——EDE9E0 / DFE4EA / C9D2DC，
    // 冷灰蓝的 nightDeep 让地图下半部拉出一条明显色带、结算页整片发灰。
    // 现在薄暮是**同一暖白纸感的极轻层次**（ΔL* < 5），不出现色相跳变，
    // nightDeep 也作为结算/分享卡基底，保持全 App 一张纸的连续感。
    static var nightTop: Color { isTwilight ? Color(hex: "F8F6F0") : Color(hex: "0B1A2E") }
    static var nightBottom: Color { isTwilight ? Color(hex: "F3F1EA") : Color(hex: "0A1410") }
    static var nightDeep: Color { isTwilight ? Color(hex: "EAE7DE") : Color(hex: "050B12") }

    // 萤火暖光：夜色纯辉光；薄暮用更深的金+描边（在浅背景上仍醒目）
    static var glow: Color { isTwilight ? Color(hex: "F5A623") : Color(hex: "FFD76E") }
    static var glowStrong: Color { isTwilight ? Color(hex: "FFC14D") : Color(hex: "FFE9A8") }
    static var glowSoft: Color { isTwilight ? Color(hex: "B87C18") : Color(hex: "C7A94E") }
    /// 萤火虫描边色：夜色下与辉光同色（不可见），薄暮下深色保证浅背景上可辨。
    static var glowOutline: Color { isTwilight ? Color(hex: "8A5610") : Color.clear }
    /// 飞行光晕：夜色靠辉光；薄暮浅底上「发光」只会变成一圈脏黄雾，直接关掉，
    /// 改用实心高饱和暖金 + 深色细描边，把萤火做成清晰的图标而非光斑。
    static var glowHaloOpacity: Double { isTwilight ? 0.0 : 0.28 }

    // 禁区提示（M5 语义重设计：冷暖分离，杜绝与萤火暖光撞色的误读）
    // 强禁区=八邻域紧邻（绝对禁放）→ 冷警示红实线；弱禁区=同行/列/区 → 冷灰蓝虚线。
    // 萤火=暖金，禁区=冷色，玩家一眼区分"光"与"禁"，不再混淆。
    static var strongForbidden: Color { isTwilight ? Color(hex: "C0453A") : Color(hex: "F0665A") }
    static var weakForbidden: Color { isTwilight ? Color(hex: "60758A") : Color(hex: "94A9C4") }
    /// 玩家排除点：统一深墨蓝（图例里是实心点，语义明确）。
    /// 薄暮的深色块上靠 CellView 的白色外发光把它托出来，而不是改用白色填充——
    /// 否则图例会变成空心圈，玩家认不出这是「已排除」。
    static var crossed: Color { isTwilight ? Color(hex: "33404E") : Color(hex: "D6E2EC") }

    // 文本：薄暮下用深墨色保证浅背景可读
    static var textPrimary: Color { isTwilight ? Color(hex: "1C2530") : Color(hex: "F2EAD8") }
    static var textSecondary: Color { isTwilight ? Color(hex: "4A5560") : Color(hex: "9FB0AE") }

    // MARK: M11 结算信息卡 / 强调按钮
    /// 战绩分组卡：夜色用极淡白玻璃，薄暮用暖白纸片，都只比背景亮一档，
    /// 目的不是「做一张卡片」，而是给三行数字一个共同的对齐基准与视觉归属。
    static var cardFill: Color {
        isTwilight ? Color.white.opacity(0.62) : Color.white.opacity(0.045)
    }
    static var cardStroke: Color {
        isTwilight ? Color(hex: "1C2530").opacity(0.10) : Color.white.opacity(0.10)
    }
    static var cardDivider: Color {
        isTwilight ? Color(hex: "1C2530").opacity(0.08) : Color.white.opacity(0.08)
    }
    /// 强调按钮上的文字色：金底（C7A94E / B87C18）配白字只有约 2.3–3.4:1，
    /// 远低于 WCAG 4.5:1；统一改深墨，对比度升到 ~6–7:1，也更贴近 Apple 的 filled button。
    static var onAccent: Color { Color(hex: "171C18") }

    // 区域配色（8 色，色相环分散 + 明度错开 + 高饱和）
    // 夜色 v3（M4 修复"眼花"）：旧板 8 色明度挤在 L*42–57、最小 ΔE18（蓝/青难分）。
    // 新板 L*50–72、最小 ΔE33.6、对背景对比 ≥4.2:1，同时与萤火暖光保持 ΔE30.7（萤火仍最亮）。
    // 关键手法：第 8 色由冷灰蓝改为暖米灰，与第 1 色蓝拉开色相；整体提亮 + 加饱和。
    // 薄暮 v3：仅把青色 2E7A80→1C8A90，与蓝的最小 ΔE 由 20.5 提到 23.7。
    static var regionColors: [Color] {
        isTwilight ? twilightRegions : nightRegions
    }
    private static let nightRegions: [Color] = [
        Color(hex: "3E86CE"), Color(hex: "48A85C"),
        Color(hex: "9B62D4"), Color(hex: "C68A38"),
        Color(hex: "1CA6AA"), Color(hex: "A2B23E"),
        Color(hex: "C25880"), Color(hex: "BDB2A0"),
    ]
    // M10 薄暮色板重做：旧板是「把夜色板压暗降饱和」（3F6E90/6B4F9C/9C4A62…），
    // 铺在浅底上互相明度接近、又叠黑色内描边，于是发灰发糊，用户直观感受「不如夜色好看」。
    // 新板沿用用户已认可的夜色板色相与明度错开，只整体加深约 8% 保证对浅底 ≥3.5:1 对比，
    // 配合 CellView 的白色内描边 + 轻阴影，做成「彩色玻璃片」而不是暗色贴纸。
    private static let twilightRegions: [Color] = [
        Color(hex: "3579BE"), Color(hex: "419B54"),
        Color(hex: "8E58C2"), Color(hex: "B87E32"),
        Color(hex: "18989C"), Color(hex: "94A438"),
        Color(hex: "B34E75"), Color(hex: "ADA392"),
    ]
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: UInt64
        switch hex.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (255, 255, 255)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255,
                  blue: Double(b) / 255, opacity: 1)
    }
}

/// 夜色渐变背景（随夜色值加深）。
struct NightBackground: ViewModifier {
    let night: Double
    func body(content: Content) -> some View {
        let t = min(max(night / 100, 0), 1)
        let twilight = Theme.mode == .twilight
        // 薄暮：恒定极轻暖白层次，不随夜色值变（黎明微光不该有「越来越暗」的色带），
        // 也不叠 opacity 造成上下两截色块。夜色才保留随 night 加深的节奏。
        let colors: [Color] = twilight
            ? [Theme.nightTop, Theme.nightBottom, Theme.nightDeep]
            : [Theme.nightTop.opacity(1 - t * 0.5),
               Theme.nightBottom,
               Theme.nightDeep.opacity(0.6 + t * 0.4)]
        content.background(
            LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.5), value: night)
        )
    }
}

extension View {
    func nightBackground(_ night: Double) -> some View {
        modifier(NightBackground(night: night))
    }
}

// MARK: - M9 布局安全：根除 "Invalid frame dimension (negative or non-finite)"
/// SwiftUI 的 .frame / .blur / RadialGradient 只要收到负值或 NaN，就会在控制台持续打印
/// "Invalid frame dimension (negative or non-finite)"。
/// GeometryReader 在首帧、Navigation 转场、sheet 弹出、安全区变化、旋转时，geo.size 会短暂为 0 或负值；
/// 之前只钳制了 GameView 的 board，却让 BoardView.cellSize = (0 - spacing*(n-1))/n 变成负数，
/// 再传给 36~64 个 CellView 的每一个 .frame —— 于是真机上「一直出现」。
/// 规则：所有由几何量派生的尺寸，必须先经过 ffSafe / ffRadius 收敛。
extension CGFloat {
    /// 非负有限值：用于 width / height / lineWidth / blur radius / offset
    var ffSafe: CGFloat {
        guard isFinite else { return 0 }
        return Swift.max(0, self)
    }
    /// 严格为正的半径：RadialGradient 的 endRadius 必须 > startRadius，
    /// 尺寸为 0 时给 0.01 避免 CoreGraphics 退化。
    var ffRadius: CGFloat {
        guard isFinite else { return 0.01 }
        return Swift.max(0.01, self)
    }
}

// MARK: - M3 手感调优参数（真机可调）
/// 集中所有影响"手感"的魔法数字，DEBUG 面板可实时调整并经 UserDefaults 持久化。
/// 正式构建里这些值有合理默认值，用户无感；真机试玩时调完记下来回填默认值即可。
@MainActor
final class TuneConfig: ObservableObject {
    static let shared = TuneConfig()

    // 夜色：基准时长倍率（1.0 = 默认 180/300/480s）。调大 = 更宽松、更解压。
    @Published var nightPace: Double {
        didSet { UserDefaults.standard.set(nightPace, forKey: "tune.v2.nightPace") }
    }
    // 星级阈值：夜色值低于 star3 = 3 星；低于 star2 = 2 星；否则 1 星。
    @Published var star3: Double {
        didSet { UserDefaults.standard.set(star3, forKey: "tune.v2.star3") }
    }
    @Published var star2: Double {
        didSet { UserDefaults.standard.set(star2, forKey: "tune.v2.star2") }
    }
    // 呼吸动画周期（秒）：萤火虫明暗呼吸的快慢。
    @Published var breathDuration: Double {
        didSet { UserDefaults.standard.set(breathDuration, forKey: "tune.v2.breathDuration") }
    }
    // 双击判定窗口（秒）：两次点击间隔小于此值算双击放置，否则算两次单击排除。
    @Published var doubleTapWindow: Double {
        didSet { UserDefaults.standard.set(doubleTapWindow, forKey: "tune.v2.doubleTapWindow") }
    }
    // 冲突闪红时长（秒）：放错时红闪持续时间。
    @Published var conflictFlash: Double {
        didSet { UserDefaults.standard.set(conflictFlash, forKey: "tune.v2.conflictFlash") }
    }
    // 夜色条动画时长（秒）：进度条平滑过渡。
    @Published var barAnim: Double {
        didSet { UserDefaults.standard.set(barAnim, forKey: "tune.v2.barAnim") }
    }

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        self.nightPace = d.object(forKey: "tune.v2.nightPace") as? Double ?? 1.6
        self.star3 = d.object(forKey: "tune.v2.star3") as? Double ?? 50
        self.star2 = d.object(forKey: "tune.v2.star2") as? Double ?? 80
        self.breathDuration = d.object(forKey: "tune.v2.breathDuration") as? Double ?? 1.6
        self.doubleTapWindow = d.object(forKey: "tune.v2.doubleTapWindow") as? Double ?? 0.30
        self.conflictFlash = d.object(forKey: "tune.v2.conflictFlash") as? Double ?? 0.45
        self.barAnim = d.object(forKey: "tune.v2.barAnim") as? Double ?? 0.30
    }

    /// 按尺寸返回夜色走满基准秒数（已乘倍率）。
    func nightDuration(for size: Int) -> Double {
        let base: Double
        switch size {
        case 6: base = 180
        case 7: base = 300
        default: base = 480
        }
        return base * nightPace
    }

    func resetAll() {
        nightPace = 1.6; star3 = 50; star2 = 80
        breathDuration = 1.6; doubleTapWindow = 0.30
        conflictFlash = 0.45; barAnim = 0.30
    }
}
