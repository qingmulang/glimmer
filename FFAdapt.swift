import SwiftUI
import UIKit

// MARK: - iPad 适配总纲（沿用 jigsaw《iPad 适配方法论》）
//
// 三条铁律：
//  1. 组件与状态只写一份，不复制两份 View 实现；
//  2. compact 分支必须返回「写死常量」——这是 iPhone 逐像素不变的唯一可靠保证；
//  3. 参数集中、比例驱动——覆盖率不能依赖「有没有想到那一处」。
//
// M44 例外（用户明确决策）：引导页 iPad / iPhone 使用两套**垂直布局容器**。
// iPad 屏高充裕，把「顶部信息 / 中间棋盘 / 底部操作」锚定到屏幕上·中·下；
// iPhone 保持紧凑成组居中。两者复用同一批子组件、同一份手势与状态逻辑，
// 分叉只发生在外层 VStack 的排布方式，不是复制两份 UI 实现。
//
// 断点用 `@Environment(\.horizontalSizeClass)` 而不是 `UIDevice.userInterfaceIdiom`：
// iPad 分屏 / Slide Over / Stage Manager 会自动变回 compact，天然落回手机规则。
// 窗口尺寸一律由 GeometryReader 提供，绝不用 UIScreen.main.bounds。

// MARK: 断点与比例旋钮
enum FFAdapt {
    /// regular = iPad 全屏；compact / nil = iPhone 或 iPad 分屏（一律走手机基线）。
    static func isRegular(_ h: UserInterfaceSizeClass?) -> Bool { h == .regular }

    /// 字号分级比例：小字号的绝对增量天生不足，档位越小放大比例越大。
    ///
    /// M47（用户 2026-11-22「页面字体是否显小，一次修改所有页面」）：
    /// M46 只把内容列撑到 918pt，字号仍沿用 M40 的 1.10~1.28 —— 13pt 说明文字
    /// 在 1032pt 屏上只有 15.6pt，远低于 iPad 正文 17~19pt 的舒适档。
    /// 这里整体上浮一档（+0.10~0.14），并保留「越小放大越多」的梯度。
    /// 配套必须同时放大纵向 padding / 卡片最小高度，否则固定容器会裁字
    /// （见 `verticalPaddingScale` / `heightScale`）。
    /// M49（用户 2026-11-22「字体在 iPad 上比 iPhone 偏小」）：
    /// 实测同一 26pt 标题，iPhone 字高 17.3pt、iPad 22pt（绝对更大），
    /// 但字高/屏高比 iPhone 1.8% vs iPad 1.6% —— 相对 13″ 屏幕观感偏小。
    /// 整体再上浮约 15%（1.22~1.42 → 1.40~1.64），保留「越小放大越多」梯度。
    /// 配套 heightScale 同步上浮，避免固定卡片裁字；compact 分支仍返回原值。
    /// M51（用户 2026-11-22「文字有点小，要不再放大一点」）：
    /// 在 M49 基础上再温和上浮 8%（1.40~1.64 → 1.51~1.77），避免一次调太猛；
    /// spaceScale / heightScale 同步跟上，防止行距过密、卡片裁字。
    /// compact 分支仍返回原值，iPhone 逐像素不变。
    static func fontScale(for base: CGFloat) -> CGFloat {
        switch base {
        case ..<11: return 1.77   // 10 → 17.7
        case ..<13: return 1.72   // 12 → 20.6
        case ..<16: return 1.68   // 14 → 23.5
        case ..<20: return 1.63   // 16 → 26.1
        case ..<26: return 1.58   // 22 → 34.8 / 24 → 37.9
        default:    return 1.51   // 28 → 42.3 / 40 → 60.4
        }
    }

    /// M47：间距统一比例。字号变大后，行与行之间也要更松，否则宽卡片里
    /// 文字挤成一坨；1.20 → 1.32 与字号增幅同量级。
    /// M49：字号再上浮 15% 后，行距同步跟上（1.32 → 1.45）。
    /// M51：字号再上浮 8%，行距同步（1.45 → 1.55）。
    static let spaceScale: CGFloat = 1.55

    /// M47：横向 / 纵向 padding 必须拆开。
    /// M46 用同一个 1.30 放大四个方向，结果宽度涨到 918pt、高度只涨 30%，
    /// 卡片变成「宽扁条」。横向维持 1.30（信息块早已贴边，再大反而吃掉内容宽），
    /// 纵向单独给 1.55，让卡片上下留白追上横向的扩张。
    static let horizontalPaddingScale: CGFloat = 1.30
    static let verticalPaddingScale: CGFloat = 1.55

    /// M47：卡片最小高度的统一放大系数（相对 iPhone 卡片自然高度）。
    /// 只有 regular 生效；compact 完全不施加 frame，保证 iPhone 逐像素不变。
    /// M49：字号上浮 15% 后卡片最小高度同步（1.40 → 1.55），避免裁字。
    /// M51：字号再上浮 8%，卡片高度同步（1.55 → 1.65），避免固定卡片裁字。
    static let heightScale: CGFloat = 1.65

    /// 定点字号会丢 Dynamic Type，regular 分支必须补回系统档位系数。
    /// compact 分支直接返回原值，因此 iPhone 行为完全不变。
    static func dynamicTypeScale(_ dt: DynamicTypeSize) -> CGFloat {
        switch dt {
        case .xSmall:          return 0.82
        case .small:           return 0.88
        case .medium:          return 0.94
        case .large:           return 1.00
        case .xLarge:          return 1.08
        case .xxLarge:         return 1.16
        case .xxxLarge:        return 1.24
        case .accessibility1:  return 1.38
        case .accessibility2:  return 1.52
        case .accessibility3:  return 1.66
        case .accessibility4:  return 1.80
        case .accessibility5:  return 1.95
        @unknown default:      return 1.00
        }
    }

    /// 唯一的字号换算入口。
    static func point(_ base: CGFloat, h: UserInterfaceSizeClass?, dt: DynamicTypeSize) -> CGFloat {
        guard isRegular(h) else { return base }
        return (base * fontScale(for: base) * dynamicTypeScale(dt)).rounded()
    }
}

// MARK: 第一层：布局（compact 分支全是常量）
enum FFLayout {
    /// 棋盘边长。compact 沿用改造前的 0.48 / 420；regular 放宽到 0.52 / 660。
    static func board(width: CGFloat, height: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        let available = max(0, width - 48)
        guard FFAdapt.isRegular(h) else {
            return min(available, height * 0.48, 420)
        }
        return min(available, height * 0.52, 660)
    }

    /// 内容列宽：iPad 直接等于棋盘宽度（唯一对齐基准）；iPhone 全宽。
    static func contentWidth(_ width: CGFloat, board: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? board : width
    }

    /// iPad 内容成组、整体垂直居中（不设固定高度）；iPhone 仍撑满全高由 Spacer 分配。
    /// M52：13″ 上「成组居中」让上下各空一大块（用户反馈）。regular 改为撑满全高，
    /// 由 GameView 内的弹性 Spacer 做「标题贴顶 / 操作组居中 / 工具条贴底」三段式；
    /// compact 仍返回 height 走原 Spacer 分配，逐像素不变。
    static func stackHeight(_ height: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat? {
        height
    }

    /// 内容区水平内边距：iPad 列宽已等于棋盘，归零；iPhone 保留原值。
    static func horizontalInset(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? 0 : 24
    }

    /// 内容组固定呼吸间距（只用 GeometryReader 的宽度，不判设备型号）。
    static let gapAboveBoard: CGFloat = 28
    static let gapBelowBoard: CGFloat = 12

    // MARK: M46 —— 全 App 通用「信息块贴边」参数（引导页 M45 上提共用）
    //
    // 用户 2026-11-22 反馈：引导页 iPad 适配好了，其它页面仍是一张手机卡片贴在大屏中间。
    // 根因和 M43 一模一样：内容列用「固定上限」（首页 min(width,700)、每日 320、
    // 弹窗 320）而不是屏宽驱动。这里把 M45 的两个函数上提为全 App 唯一边界基准，
    // 引导页 `FFGuideLayout` 改为委托调用，保证所有页面落在同一条左右边界线上。
    // 13" ≈ 57pt / 11" ≈ 46pt / mini·分屏 ≈ 41pt / 横屏封顶 64pt。
    static func edgeInset(_ width: CGFloat) -> CGFloat {
        min(max(28, width * 0.055), 64)
    }

    static func infoWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - 2 * edgeInset(width))
    }

    /// 列表 / 地图内容列：regular 屏宽驱动贴边；compact 返回改造前的 min(width,700)。
    static func contentColumn(_ width: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? infoWidth(width) : min(width, 700)
    }

    /// 顶栏 / 页面级水平内边距：regular 贴到同一条边界线，compact 原值。
    static func edgePadding(_ width: CGFloat, compact: CGFloat,
                            _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? edgeInset(width) : compact
    }

    /// 内容列**内部** padding：regular 由 `frame(width:)` 提供边界，内部归零；
    /// compact 保留原值。两者叠加后左右边距都等于 edgeInset / 原 16pt。
    static func innerPadding(_ compact: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? 0 : compact
    }

    /// 没有 GeometryReader 的顶栏用固定档（13" 上 56pt 与 57pt 几乎一致）。
    static func barInset(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? 56 : 16
    }

    /// M46 表单 / 弹窗内容的**阅读宽度上限**。
    ///
    /// 注意：iPad 上 `.sheet` 的宽度由系统决定（formSheet ≈ 540~570pt），
    /// 在子视图写 `.frame(width: 720)` 只会被裁掉，不会把 sheet 撑宽——
    /// 所以这里用 `maxWidth` 而不是 `width`，并且必须由 `.ffSheetSizing()`
    /// 把 presentation 改宽之后才真正生效。regular 封顶 720pt 避免
    /// 918pt 的超长阅读行；compact 返回 .infinity（= 不设限，iPhone 零变化）。
    static func sheetMaxWidth(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? 720 : .infinity
    }

    /// 弹窗 / 小卡片宽度（无 GeometryReader 时用固定两档）。
    static func cardWidth(_ compact: CGFloat, regular: CGFloat,
                          _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? regular : compact
    }

    /// M49 地图轨道尺度：LandmarkTrail 的节点/轨道宽/每关间距写死 iPhone 值，
    /// 在 918pt 的 iPad 内容列上显得又细又小。按列宽相对 iPhone 基线（393pt）
    /// 比例放大，封顶 1.5 避免大屏上节点过密；compact 恒为 1（iPhone 逐像素不变）。
    static func trailScale(_ width: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        guard FFAdapt.isRegular(h) else { return 1 }
        return min(1.5, max(1, width / 393))
    }

    // MARK: M47 —— 卡片高度（与宽度解耦后必须补上的第二个维度）
    //
    // Apple HIG 的 iPad 卡片不是「把 iPhone 卡片拉宽」：宽度从 390pt 涨到 918pt
    // 时，阅读行变长、字号变大，垂直呼吸必须同步增加，否则宽高比失衡。
    // base 传卡片在 iPhone 上的自然高度，regular 统一乘 `heightScale`，
    // 卡片之间的大小层级因此自动保留，不用逐张写死目标高度。
    static func cardHeight(_ base: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        (base * FFAdapt.heightScale).rounded()
    }
}

// MARK: 引导页尺度（M43）
//
// 背景：M39 给 GameView 定了「棋盘是唯一对齐基准，内容列宽 = 棋盘」，
// 但 M40 的 RulesGuideView 没同步——列宽 720 / 棋盘 460 两套基准并存，
// iPad 上棋盘只占 44.6% 屏宽、上下各留 ~270pt 空白，像贴了张手机卡片。
// 这里把引导页尺度也收进集中参数层，且与游戏棋盘同源派生。
enum FFGuideLayout {
    /// compact 保持改造前 340（iPhone 逐像素不变）。
    /// regular 由 `FFLayout.board` 派生：4×4 教学板只需实战棋盘的 0.85，
    /// 上限 560；窗口高度参与计算，11" / 13" / mini / 分屏自动收敛。
    static func board(width: CGFloat, height: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        guard FFAdapt.isRegular(h) else { return min(max(0, width - 32), 340) }
        let gameBoard = FFLayout.board(width: width, height: height, h)
        return min(max(0, width - 48), gameBoard * 0.85, 560)
    }

    /// 内容列宽 = 棋盘宽（唯一对齐基准）；compact 全宽。
    static func column(width: CGFloat, board: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? board : width
    }

    /// 棋盘占位高度：regular 随棋盘走，compact 保持改造前 360。
    static func boardArea(_ board: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? board + 20 : 360
    }

    /// 三段固定呼吸间距。regular 放大但仍是定值，不用 Spacer 把空白夹进内容组
    /// （M39 反模式）；留白统一由外层居中放到组外。
    static func gap(_ base: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        guard FFAdapt.isRegular(h) else { return base }
        return (base * 1.30).rounded()
    }

    /// 清单区高度：regular 给两行放大后的行高留足空间。
    static func checklistHeight(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? 110 : FFSpace.s(66, h)
    }

    static func primaryButtonHeight(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? 64 : 50
    }

    static func backButton(_ h: UserInterfaceSizeClass?) -> CGSize {
        FFAdapt.isRegular(h)
            ? CGSize(width: 68, height: 64)
            : CGSize(width: 52, height: 50)
    }

    // MARK: M44 —— iPad 三段式布局（顶部 / 中间 / 底部）
    //
    // iPad 13" 逻辑屏高 1376pt：顶部块约 258pt + 棋盘区 580pt +
    // 底部块约 246pt + 上下 inset 各 40pt ≈ 1164pt，余下 ~212pt 由两个
    // 弹性 Spacer 均分，棋盘自然落在垂直中心（实测偏上约 14pt，肉眼不可见）。
    // 横屏 / mini 时 `board` 已随 `FFLayout.board` 按高度收敛，Spacer 只要求
    // 20pt 最小呼吸间距，不会挤爆。

    /// 顶部块距安全区顶部 / 底部块距安全区底部。
    static let regularTopInset: CGFloat = 40
    static let regularBottomInset: CGFloat = 40
    /// 进度点 → 标题 的固定间距（顶部块内部，不参与弹性分配）。
    static let regularProgressGap: CGFloat = 56
    /// 棋盘上下 Spacer 的最小呼吸间距；剩余空间两等分，棋盘居中。
    static let regularBoardBreath: CGFloat = 20
    /// 清单 → 按钮 / 按钮 → 辅助说明（底部块内部）。
    static let regularChecklistGap: CGFloat = 32
    static let regularFootnoteGap: CGFloat = 20

    /// 顶部块内部：标题 ↔ 副标题。
    static func headlineSpacing(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFMetric.value(10, 18, h)
    }
    /// 清单两行间距。
    static func checklistSpacing(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFMetric.value(8, 14, h)
    }
    /// 底部按钮行内间距。
    static func actionSpacing(_ h: UserInterfaceSizeClass?) -> CGFloat {
        FFMetric.value(12, 16, h)
    }
    /// 进度点：选中条宽 / 圆点边长 / 点间距。
    static func dotActive(_ h: UserInterfaceSizeClass?) -> CGFloat { FFMetric.value(20, 26, h) }
    static func dotSize(_ h: UserInterfaceSizeClass?) -> CGFloat { FFMetric.value(7, 9, h) }
    static func dotSpacing(_ h: UserInterfaceSizeClass?) -> CGFloat { FFMetric.value(7, 9, h) }
    /// 跳过按钮字号。
    static func skipSize(_ h: UserInterfaceSizeClass?) -> CGFloat { FFMetric.value(13, 17, h) }

    // MARK: M45 —— iPad 信息块横向贴边（用户反馈「左右两边没有靠边界」）
    //
    // 根因：M43 把 `column = board` 当成全页唯一横向基准，M44 只解开了垂直
    // 分布，水平方向仍整页锁死在 560pt 的中间列 —— 13" 两侧各空 236pt，
    // 进度点 / 跳过 / 清单 / 按钮全都离屏幕边界很远。iPhone 参照里这些块
    // 是按「屏宽 − 安全边距」撑开的。
    //
    // 解法：解耦两个基准。棋盘仍是唯一视觉锚（560pt 居中，不得改动）；
    // 顶部 / 底部信息块的宽度改由**屏宽**驱动，左右端点真正贴到边界。
    // 边距按屏宽比例收敛并夹在 28~64pt：13" ≈ 57pt，11" ≈ 46pt，
    // mini / 分屏 ≈ 41pt，横屏封顶 64pt，不会出现贴死或过窄的极端值。
    // 仅 regularLayout 调用；compact 分支一行未动，iPhone 逐像素不变。
    /// M46：委托给全 App 唯一边界基准，数值与 M45 完全一致（引导页行为不变）。
    static func regularEdgeInset(_ width: CGFloat) -> CGFloat { FFLayout.edgeInset(width) }

    static func regularInfoWidth(_ width: CGFloat) -> CGFloat { FFLayout.infoWidth(width) }
}

// MARK: 第二层：字号 —— ViewModifier 内部读 Environment，视图无需改动结构
private struct FFFontModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dynamicTypeSize) private var dynamicType
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: FFAdapt.point(size, h: hSize, dt: dynamicType),
                             weight: weight, design: design))
    }
}

/// M46：全局 padding 放大。与 `.ffFont` 同一套「ViewModifier 内读 Environment」机制，
/// 因此不需要每个 struct 都声明 hSize —— 首页里 8 处 `.padding(14)`、sheet 里
/// `.padding(.horizontal,20)` 都能一处替换、统一放大；compact 返回原值。
private struct FFPaddingModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hSize
    let edges: Edge.Set
    let base: CGFloat

    /// compact 必须原样走 `.padding(edges, base)`（iPhone 逐像素不变）；
    /// regular 按方向拆开：横向 1.30、纵向 1.55，修掉 M46 的「宽扁条」。
    @ViewBuilder
    func body(content: Content) -> some View {
        if FFAdapt.isRegular(hSize) {
            let hp = (base * FFAdapt.horizontalPaddingScale).rounded()
            let vp = (base * FFAdapt.verticalPaddingScale).rounded()
            content
                .padding(.top, edges.contains(.top) ? vp : 0)
                .padding(.bottom, edges.contains(.bottom) ? vp : 0)
                .padding(.leading, edges.contains(.leading) ? hp : 0)
                .padding(.trailing, edges.contains(.trailing) ? hp : 0)
        } else {
            content.padding(edges, base)
        }
    }
}

/// M47：卡片最小高度。与 `.ffPadding` 同一套「ViewModifier 内读 Environment」机制，
/// 调用点写在 `.ffPadding(...)` 之后、`.background(...)` 之前，保证背景/描边
/// 跟随新高度一起铺满。compact 恒等，不施加任何 frame。
private struct FFCardHeightModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hSize
    let base: CGFloat
    @ViewBuilder
    func body(content: Content) -> some View {
        if FFAdapt.isRegular(hSize) {
            content.frame(minHeight: FFLayout.cardHeight(base, hSize))
        } else {
            content
        }
    }
}

/// M46：iPad 上的设置 / 总览 / 隐私 sheet 仍是系统 formSheet（≈540~570pt 居中卡片），
/// 在 1032pt 屏上和未适配的手机卡片观感一样。用 `.presentationSizing(.page)`
/// 只改 presentation 宽度，不动任何子组件；compact 分支原样返回（iPhone 逐像素不变）。
/// `.presentationSizing(.page)` 是 iOS 18.0+，而部署目标是 17.0 —— 必须加
/// `#available`：iOS 17 的 iPad 保留系统 formSheet（内容仍受 720pt 阅读上限保护）。
private struct FFSheetSizingModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var hSize
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), FFAdapt.isRegular(hSize) {
            content.presentationSizing(.page)
        } else {
            content
        }
    }
}

extension View {
    /// 替换全项目 `.font(.system(size: ...))`。compact 返回原值，regular 按分级比例放大。
    func ffFont(_ size: CGFloat,
                weight: Font.Weight = .regular,
                design: Font.Design = .default) -> some View {
        modifier(FFFontModifier(size: size, weight: weight, design: design))
    }

    /// 与 `.padding(edges, base)` 等价，regular 按 1.30 放大、compact 原值。
    /// 两个无标签参数不能用默认值跳过第一个，必须拆成重载：
    /// `ffPadding(14)` / `ffPadding(.horizontal, 20)` 都要能编译。
    func ffPadding(_ base: CGFloat) -> some View {
        modifier(FFPaddingModifier(edges: .all, base: base))
    }

    func ffPadding(_ edges: Edge.Set, _ base: CGFloat) -> some View {
        modifier(FFPaddingModifier(edges: edges, base: base))
    }

    /// M47：给 major card 设 regular 最小高度（base = iPhone 卡片自然高度）。
    /// 必须写在 `.background` / `.clipShape` 之前，否则圆角背景不会跟着长高。
    func ffCardHeight(_ base: CGFloat) -> some View {
        modifier(FFCardHeightModifier(base: base))
    }

    /// 只加在 `.sheet { ... }` 的内容上：regular 放宽 presentation，compact 恒等。
    func ffSheetSizing() -> some View { modifier(FFSheetSizingModifier()) }
}

// MARK: 第三层：间距与尺寸
enum FFSpace {
    /// 间距 / padding / 圆角一律走比例，只有一处系数要维护。
    static func s(_ base: CGFloat, _ h: UserInterfaceSizeClass?) -> CGFloat {
        guard FFAdapt.isRegular(h) else { return base }
        return (base * FFAdapt.spaceScale * 2).rounded() / 2
    }
}

enum FFMetric {
    /// 确实需要两种不同逻辑的度量（行高、图标尺寸）才手写两档。
    static func value(_ compact: CGFloat, _ regular: CGFloat,
                      _ h: UserInterfaceSizeClass?) -> CGFloat {
        FFAdapt.isRegular(h) ? regular : compact
    }
}

// MARK: SF Symbols 运行时兜底
/// 数据层用字符串存图标名（地标 / 故乡卡 / 设置项）。手写名字一旦拼错，
/// SwiftUI 会抛 "No symbol named ... found in system symbol set" 并崩在真机上。
/// 这里统一做一次存在性检查，缺失时回退，杜绝此类崩溃复发。
enum FFSymbol {
    static func safe(_ name: String, fallback: String = "sparkles") -> String {
        if UIImage(systemName: name) != nil { return name }
        if UIImage(systemName: fallback) != nil { return fallback }
        return "questionmark"
    }
}
