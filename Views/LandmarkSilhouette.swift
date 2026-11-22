import SwiftUI

/// 地标剪影（M19）：20 个著名地标各一幅专属线稿，零版权、纯程序化 Path。
/// 双态语义——未点亮 = 暗色剪影沉在迷雾里；点亮 = 暖金描边 + 灯火窗发光 + 柔光晕。
/// 直接对照 Landmark.id（0..19），与 symbol 解耦（symbol 有重复，id 唯一）。
struct LandmarkSilhouette: View {
    let id: Int
    var lit: Bool = false
    var locked: Bool = false
    var size: CGFloat = 52
    /// 当前可玩地标：即使还没点亮也用暖色呼吸描边提示"下一站"。
    var highlighted: Bool = false

    var body: some View {
        let glyph = LandmarkArt.art(for: id)
        // 薄暮浅底上"发光"只会糊成一团脏黄雾（Theme 已确立的原则）——关光晕和 shadow，
        // 改用实心深金 + 深描边，把灯火做成清晰图标；夜色才保留辉光氛围。
        let glow = lit && !locked && Theme.mode == .night
        ZStack {
            if glow {
                Circle()
                    .fill(Theme.glow.opacity(0.22))
                    .frame(width: size * 0.92, height: size * 0.92)
                    .blur(radius: size * 0.16)
                    .allowsHitTesting(false)
            }
            ZStack {
                // 主体填充
                ForEach(glyph.fills.indices, id: \.self) { i in
                    glyph.fills[i].fill(ink)
                }
                // 轮廓/细节线（描边）
                ForEach(glyph.strokes.indices, id: \.self) { i in
                    glyph.strokes[i]
                        .stroke(edge, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                }
                // 灯火窗：夜色发光；薄暮实心深金 + 深描边（保证浅底可辨）。
                ForEach(glyph.lamps.indices, id: \.self) { i in
                    glyph.lamps[i]
                        .fill(lamp)
                        .overlay(
                            glyph.lamps[i]
                                .stroke(Theme.glowOutline, lineWidth: Theme.mode == .twilight ? 0.9 : 0)
                        )
                        .shadow(color: glow ? Theme.glow : .clear,
                                radius: glow ? size * 0.08 : 0)
                }
            }
            // M33：先把 100×100 的绘制坐标系钉成实际 100pt 的 frame，再等比放大。
            // 旧版直接 scaleEffect —— 内层 ZStack 只有 ~10pt 的理想尺寸，缩放中心落在
            // 错的锚点上，图形整体向左上漂（52pt 时不明显，208pt 时偏出画框约 1/4）。
            .frame(width: 100, height: 100)
            .scaleEffect(size / 100)
            // 呼吸高亮：当前目的地在未点亮时也透出一层暖光，呼应地图上的呼吸节点。
            if highlighted && !lit && !locked {
                ZStack {
                    ForEach(glyph.strokes.indices, id: \.self) { i in
                        glyph.strokes[i]
                            .stroke(Theme.glowSoft.opacity(0.75),
                                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(width: 100, height: 100)
                .scaleEffect(size / 100)
                .modifier(BreathOpacity())
            }
        }
        .frame(width: size.ffSafe, height: size.ffSafe)
    }

    private var ink: Color {
        if locked { return Theme.textPrimary.opacity(Theme.mode == .night ? 0.07 : 0.05) }
        if highlighted { return Theme.mode == .night ? Theme.glow.opacity(0.30) : Theme.glowSoft.opacity(0.30) }
        if !lit { return Theme.textPrimary.opacity(Theme.mode == .night ? 0.16 : 0.09) }
        // 点亮态：夜色柔金填充；薄暮实心深金淡填充（不靠发光）。
        return Theme.mode == .night ? Theme.glow.opacity(0.30) : Theme.glowSoft.opacity(0.32)
    }
    private var edge: Color {
        if locked { return Theme.textSecondary.opacity(0.28) }
        if highlighted { return Theme.glowSoft.opacity(0.85) }
        if !lit { return Theme.textSecondary.opacity(0.55) }
        // 点亮态：夜色暖金描边；薄暮深墨描边（浅底上把剪影"画清楚"）。
        return Theme.mode == .night ? Theme.glowSoft : Theme.glowOutline
    }
    private var lamp: Color {
        if locked || !lit { return Theme.textSecondary.opacity(Theme.mode == .night ? 0.22 : 0.30) }
        return Theme.mode == .night ? Theme.glowStrong : Theme.glowSoft
    }
}

/// 轻量呼吸动画（不依赖 TuneConfig，避免设置页复杂度）。
private struct BreathOpacity: ViewModifier {
    @State private var on = false
    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.95 : 0.45)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

/// 一组 Path：填充体 / 描边线 / 灯火窗。所有坐标在 100×100 归一化空间。
private struct LandmarkArt {
    var fills: [Path] = []
    var strokes: [Path] = []
    var lamps: [Path] = []

    // MARK: - Path helper
    private static func poly(_ pts: [(CGFloat, CGFloat)], close: Bool = true) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: CGPoint(x: first.0, y: first.1))
        for pt in pts.dropFirst() { p.addLine(to: CGPoint(x: pt.0, y: pt.1)) }
        if close { p.closeSubpath() }
        return p
    }
    private static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
        Path(CGRect(x: x, y: y, width: w, height: h))
    }
    private static func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
    }

    // MARK: - 20 幅剪影
    // 每个 case 只负责几何；颜色/发光由 LandmarkSilhouette 统一按状态决定。
    static func art(for id: Int) -> LandmarkArt {
        var a = LandmarkArt()
        switch id {
        case 0: // 萤火溪谷：两岸山坡 + 蜿蜒溪流 + 萤火点
            a.fills += [poly([(0,88),(0,64),(20,56),(38,74),(44,88)]),
                        poly([(100,88),(100,58),(80,52),(64,72),(58,88)])]
            var s = Path(); s.move(to: CGPoint(x: 40, y: 88))
            s.addCurve(to: CGPoint(x: 58, y: 70), control1: CGPoint(x: 48, y: 83), control2: CGPoint(x: 50, y: 75))
            s.addCurve(to: CGPoint(x: 60, y: 88), control1: CGPoint(x: 64, y: 78), control2: CGPoint(x: 64, y: 84))
            a.strokes.append(s)
            a.lamps += [oval(30,52,5,5), oval(52,44,4,4), oval(70,60,5,5), oval(44,64,3,3)]

        case 1: // 苔痕石径：蜿蜒石阶 + 两侧草叶
            a.fills += [poly([(52,90),(78,90),(75,82),(55,82)]),
                        poly([(44,76),(68,76),(65,68),(47,68)]),
                        poly([(36,62),(58,62),(55,55),(39,55)]),
                        poly([(30,50),(49,50),(47,44),(33,44)])]
            a.strokes += [poly([(20,88),(18,76),(25,86)], close: false),
                          poly([(84,88),(86,78),(78,86)], close: false),
                          poly([(60,88),(64,80),(56,86)], close: false)]
            a.lamps += [oval(62,84,5,5), oval(52,70,4,4), oval(43,57,4,4)]

        case 2: // 古树广场：树冠 + 树干 + 栖满枝头的萤火
            a.fills.append(box(46,62,8,28))
            a.fills += [oval(28,26,44,40), oval(18,38,28,28), oval(56,38,28,28)]
            a.strokes.append(poly([(50,62),(50,86)], close: false))
            a.lamps += [oval(38,42,5,5), oval(56,36,4,4), oval(47,52,4,4), oval(66,46,4,4)]

        case 3: // 林间木屋：三角屋顶 + 墙 + 烟囱 + 亮窗
            a.fills.append(box(28,56,44,32))
            a.fills.append(poly([(22,56),(50,32),(78,56)]))
            a.fills.append(box(62,34,7,18))
            a.strokes.append(poly([(31,88),(31,72),(43,72),(43,88)], close: false))
            a.lamps += [box(46,64,12,12), oval(66,60,5,5)]

        case 4: // 月照湖畔：月牙 + 远山 + 湖面波光
            var moon = Path(); moon.move(to: CGPoint(x: 68, y: 18))
            moon.addCurve(to: CGPoint(x: 68, y: 52), control1: CGPoint(x: 44, y: 26), control2: CGPoint(x: 46, y: 48))
            moon.addCurve(to: CGPoint(x: 68, y: 18), control1: CGPoint(x: 60, y: 44), control2: CGPoint(x: 64, y: 28))
            a.lamps.append(moon)
            a.fills += [poly([(0,80),(22,58),(44,80)]), poly([(34,80),(62,52),(90,80)])]
            a.strokes += [poly([(6,85),(94,85)], close: false), poly([(18,91),(82,91)], close: false)]
            a.lamps += [oval(24,81,4,3), oval(52,81,5,3), oval(72,81,3,3)]

        case 5: // 尼罗河岸：远处金字塔 + 芦苇 + 河浪
            a.fills.append(poly([(76,48),(94,84),(58,84)]))
            a.strokes += [poly([(16,88),(16,58)], close: false),
                          poly([(25,88),(22,62)], close: false),
                          poly([(34,88),(36,64)], close: false)]
            a.strokes += [poly([(8,84),(42,84)], close: false),
                          poly([(40,89),(48,85),(56,89),(64,85),(72,89)], close: false)]
            a.lamps += [oval(46,84,4,4), oval(62,84,4,4), oval(14,56,4,4), oval(34,62,3,3)]

        case 6: // 金字塔：大小两座 + 塔尖星光 + 入口光
            a.fills.append(poly([(48,22),(14,88),(76,88)]))
            a.fills.append(poly([(86,48),(66,88),(99,88)]))
            a.strokes.append(poly([(6,88),(96,88)], close: false))
            a.lamps += [box(44,78,9,10), oval(45,15,6,6)]

        case 7: // 空中花园：三层台地 + 每层植物
            a.fills += [poly([(20,84),(80,84),(76,74),(24,74)]),
                        poly([(28,68),(72,68),(68,58),(32,58)]),
                        poly([(36,52),(64,52),(60,42),(40,42)])]
            a.strokes += [poly([(32,74),(30,63)], close: false), poly([(68,74),(70,63)], close: false),
                          poly([(40,58),(38,49)], close: false), poly([(60,58),(62,49)], close: false)]
            a.lamps += [oval(46,45,5,5), oval(52,60,4,4), oval(36,72,4,4), oval(64,72,4,4)]

        case 8: // 长城烽火：山脊城墙 + 三座烽燧 + 火
            a.fills.append(box(6,78,88,10))
            a.fills += [box(16,58,14,20), box(44,48,14,30), box(72,58,14,20)]
            a.strokes += [poly([(6,78),(6,72),(12,72)], close: false),
                          poly([(30,78),(30,70),(38,70)], close: false),
                          poly([(58,78),(58,70),(66,70)], close: false),
                          poly([(86,78),(86,72),(94,72)], close: false)]
            a.lamps += [oval(19,52,7,7), oval(48,42,8,8), oval(75,52,7,7)]

        case 9: // 神殿石柱：三角山墙 + 五根立柱 + 基座
            a.fills.append(poly([(14,34),(86,34),(50,14)]))
            for x: CGFloat in [20, 35, 50, 65, 80] { a.fills.append(box(x - 2.5, 40, 5, 44)) }
            a.strokes += [poly([(10,37),(90,37)], close: false),
                          poly([(8,86),(92,86)], close: false),
                          poly([(12,90),(88,90)], close: false)]
            a.lamps += [oval(34,62,4,4), oval(48,62,4,4), oval(62,62,4,4)]

        case 10: // 罗马广场：半圆穹顶 + 拱门
            a.fills.append(oval(24,26,52,46))
            a.fills.append(box(20,62,60,26))
            a.strokes.append(poly([(42,88),(42,72),(50,66),(58,72),(58,88)], close: false))
            a.lamps += [box(46,74,8,14), oval(46,34,6,6)]

        case 11: // 卢浮宫：玻璃金字塔 + 两侧翼楼
            a.fills += [box(8,70,26,18), box(66,70,26,18)]
            a.fills.append(poly([(50,32),(22,70),(78,70)]))
            a.strokes += [poly([(50,32),(50,70)], close: false), poly([(36,50),(64,50)], close: false)]
            a.lamps += [oval(40,64,5,5), oval(54,64,5,5), oval(18,76,4,4), oval(78,76,4,4)]

        case 12: // 比萨斜塔：倾斜塔身 + 层叠拱廊
            a.fills.append(poly([(40,26),(58,22),(66,86),(42,88)]))
            a.strokes += [poly([(39,40),(61,36)], close: false),
                          poly([(41,54),(63,50)], close: false),
                          poly([(43,68),(65,64)], close: false)]
            a.lamps += [oval(44,44,4,4), oval(48,58,4,4), oval(52,72,4,4), oval(49,25,5,5)]

        case 13: // 京都古塔：五重塔 + 塔刹
            a.fills.append(box(46,32,8,56))
            a.fills += [poly([(30,41),(70,41),(62,35),(38,35)]),
                        poly([(32,55),(68,55),(60,49),(40,49)]),
                        poly([(34,69),(66,69),(58,63),(42,63)]),
                        poly([(36,83),(64,83),(56,77),(44,77)])]
            a.strokes.append(poly([(50,32),(50,16)], close: false))
            a.lamps += [oval(46,43,4,4), oval(48,57,4,4), oval(50,71,4,4), oval(47,18,4,4)]

        case 14: // 布拉格钟楼：方塔 + 尖顶 + 钟面
            a.fills.append(box(38,40,24,48))
            a.fills.append(poly([(38,40),(50,18),(62,40)]))
            a.strokes.append(poly([(36,88),(64,88)], close: false))
            a.lamps += [oval(43,53,14,14), oval(47,66,5,5)]

        case 15: // 大灯塔：锥形塔 + 灯室 + 放射光束
            a.fills.append(poly([(38,88),(44,34),(56,34),(62,88)]))
            a.fills.append(box(42,24,16,10))
            a.fills.append(poly([(42,24),(50,14),(58,24)]))
            a.strokes += [poly([(6,88),(94,88)], close: false),
                          poly([(42,28),(10,18)], close: false),
                          poly([(58,28),(90,18)], close: false)]
            a.lamps += [oval(45,25,10,9)]

        case 16: // 天空之城：浮空岛 + 塔 + 云
            a.fills.append(poly([(20,44),(80,44),(70,60),(50,86),(30,60)]))
            a.fills += [box(44,24,12,20), poly([(42,24),(50,14),(58,24)])]
            a.strokes += [oval(6,52,24,9), oval(70,54,24,9)]
            a.lamps += [oval(47,30,5,5), oval(50,52,4,4)]

        case 17: // 极光小镇：极光双带 + 两间小屋 + 星
            var aur1 = Path(); aur1.move(to: CGPoint(x: 8, y: 34))
            aur1.addCurve(to: CGPoint(x: 50, y: 26), control1: CGPoint(x: 24, y: 16), control2: CGPoint(x: 38, y: 40))
            aur1.addCurve(to: CGPoint(x: 92, y: 30), control1: CGPoint(x: 64, y: 14), control2: CGPoint(x: 80, y: 42))
            var aur2 = Path(); aur2.move(to: CGPoint(x: 10, y: 44))
            aur2.addCurve(to: CGPoint(x: 50, y: 37), control1: CGPoint(x: 26, y: 28), control2: CGPoint(x: 38, y: 50))
            aur2.addCurve(to: CGPoint(x: 90, y: 41), control1: CGPoint(x: 64, y: 26), control2: CGPoint(x: 78, y: 50))
            a.strokes += [aur1, aur2]
            a.fills += [box(30,70,18,18), poly([(26,70),(39,58),(52,70)]),
                        box(56,74,16,14), poly([(52,74),(64,64),(76,74)])]
            a.strokes.append(poly([(6,88),(94,88)], close: false))
            a.lamps += [oval(22,26,4,4), oval(72,22,4,4), oval(36,76,4,4), oval(62,79,4,4)]

        case 18: // 沙漠星城：沙丘 + 穹顶 + 尖塔 + 星
            var dune = Path(); dune.move(to: CGPoint(x: 4, y: 86))
            dune.addCurve(to: CGPoint(x: 96, y: 84), control1: CGPoint(x: 30, y: 66), control2: CGPoint(x: 70, y: 94))
            a.strokes.append(dune)
            a.fills += [oval(34,54,32,30), box(30,76,40,12), poly([(64,58),(68,38),(72,58)])]
            a.lamps += [oval(44,66,5,5), oval(56,66,5,5), oval(66,42,4,4), oval(20,28,4,4), oval(82,24,4,4)]

        case 19: // 观星台：天文台圆顶 + 望远镜 + 星
            a.fills += [oval(28,32,44,40), box(24,66,52,22)]
            a.strokes += [poly([(50,34),(50,66)], close: false),
                          poly([(38,50),(66,38)], close: false),
                          poly([(6,88),(94,88)], close: false)]
            a.lamps += [oval(47,44,5,5), oval(78,18,4,4), oval(16,24,4,4), oval(86,40,3,3)]

        default: // 兜底：一座小房子，杜绝空视图
            a.fills.append(box(28,56,44,32))
            a.fills.append(poly([(22,56),(50,32),(78,56)]))
            a.lamps.append(box(44,66,12,12))
        }
        return a
    }
}

// MARK: - DEBUG 剪影画廊：深链 glimmerwood://gallery 一次走查 20 幅剪影 × 双态。
#if DEBUG
extension Notification.Name {
    static let ffOpenGallery = Notification.Name("ff_open_gallery")
}

struct LandmarkGalleryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var twilight = Theme.mode == .twilight

    private let names = ["萤火溪谷","苔痕石径","古树广场","林间木屋","月照湖畔",
                         "尼罗河岸","金字塔","空中花园","长城烽火","神殿石柱",
                         "罗马广场","卢浮宫","比萨斜塔","京都古塔","布拉格钟楼",
                         "大灯塔","天空之城","极光小镇","沙漠星城","观星台"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("20 地标剪影 × 双态走查")
                        .ffFont(20, weight: .bold, design: .rounded)
                    Toggle("薄暮主题", isOn: $twilight)
                        .onChange(of: twilight) { _, v in ThemeStore.shared.set(v ? .twilight : .night) }
                    Text("每个地标：左暗 / 右亮")
                        .ffFont(11).foregroundColor(Theme.textSecondary)
                    let cols = [GridItem(.flexible()), GridItem(.flexible())]
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(0..<20, id: \.self) { i in
                            HStack(spacing: 4) {
                                LandmarkSilhouette(id: i, lit: false, size: 44)
                                LandmarkSilhouette(id: i, lit: true, size: 44)
                                Text(names[i]).ffFont(10, weight: .medium)
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("剪影画廊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(twilight ? .light : .dark)
    }
}
#endif
