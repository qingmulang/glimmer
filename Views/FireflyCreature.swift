import SwiftUI

/// 真正的萤火虫（M6）：头 + 双翅 + 身体 + 发光尾灯。
/// 棋盘格与结算汇聚动画共用同一只虫，形成统一 IP 符号。
///
/// M10 薄暮重做：浅底上「发光」不成立（只会是一圈脏黄雾），也没有黑背景让白翅膀浮出来。
/// 所以薄暮走**图标化路线**：关掉飞行光晕、翅膀换暖灰实心 + 深金描边、
/// 身体/头用深墨、尾灯加一圈深色细描边。夜色仍保留原来的辉光表达。
struct FireflyCreature: View {
    /// 整体直径（含光晕的安全外框），实际虫体按此比例缩放
    let size: CGFloat
    /// 是否显示飞行光晕（薄暮下自动忽略）
    var showHalo: Bool = true
    /// 振翅频率系数（结算定格可调慢）
    var wingSpeed: CGFloat = 1.0

    @State private var flap = false
    /// M9：所有几何派生量先收敛为非负有限值
    private var s: CGFloat { size.ffSafe }
    private var isTwilight: Bool { Theme.mode == .twilight }

    var body: some View {
        ZStack {
            // 飞行光晕：只在夜色下有意义；薄暮靠形状与描边辨识
            if showHalo && !isTwilight {
                Circle()
                    .fill(Theme.glow.opacity(Theme.glowHaloOpacity))
                    .frame(width: s * 0.92, height: s * 0.92)
                    .blur(radius: s * 0.15)
                    .scaleEffect(flap ? 1.12 : 0.9)
            }

            // 双翅：根部在胸部（头正下方），翅尖朝腹部/尾灯方向后掠。
            // 几何要点：头朝上时翅膀必须向后扫（∧ 形，尖朝尾），不是向上张（V 形，像耳朵）。
            // 上一版旋转符号反了，两片翼成了朝头张开的「耳朵」，违反昆虫解剖。
            HStack(spacing: 0) {
                wing(isLeft: true)
                wing(isLeft: false)
            }
            .offset(y: s * 0.02)

            // 身体：胸→腹连贯躯干，把小头和后方的尾灯明确连成一只虫
            Capsule()
                .fill(bodyColor)
                .frame(width: s * 0.15, height: s * 0.46)
                .offset(y: -s * 0.02)

            // 头 + 两只眼 + 两根细触角：头必须有五官，否则小圆点会被误读成装饰
            Circle()
                .fill(headColor)
                .frame(width: s * 0.20, height: s * 0.20)
                .offset(y: -s * 0.27)
            eye(isLeft: true)
            eye(isLeft: false)
            antenna(isLeft: true)
            antenna(isLeft: false)

            // 腹节 + 灯座（深色）：先看懂「这是一截屁股」，再看懂屁股上挂着一盏灯
            Capsule()
                .fill(abdomenColor)
                .frame(width: s * 0.20, height: s * 0.20)
                .offset(y: s * 0.17)
            Circle()
                .fill(abdomenColor)
                .frame(width: s * 0.26, height: s * 0.26)
                .offset(y: s * 0.25)

            // 发光尾灯：贴在腹节末端，直径压到比头略大一点即可，别再喧宾夺主
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Theme.glowStrong, Theme.glow],
                        center: .center, startRadius: 0, endRadius: (s * 0.11).ffRadius
                    )
                )
                .frame(width: s * 0.22, height: s * 0.22)
                .overlay(
                    Circle().stroke(isTwilight ? Theme.glowOutline.opacity(0.85) : Color.clear,
                                    lineWidth: max(1, s * 0.012))
                )
                .offset(y: s * 0.27)
                .scaleEffect(flap ? 1.06 : 0.98)
                .shadow(color: Theme.glow.opacity(isTwilight ? 0.28 : 0.95),
                        radius: s * (isTwilight ? 0.08 : 0.16))
        }
        .frame(width: s, height: s)
        .onAppear {
            let d = TuneConfig.shared.breathDuration * 0.32 / max(0.2, wingSpeed)
            withAnimation(.easeInOut(duration: d).repeatForever(autoreverses: true)) {
                flap = true
            }
        }
    }

    private func wing(isLeft: Bool) -> some View {
        Ellipse()
            .fill(isTwilight
                  ? Color(hex: "E4DDCB").opacity(0.92)
                  : Color.white.opacity(0.17))
            .overlay(
                Ellipse()
                    .stroke(isTwilight ? Theme.glowOutline.opacity(0.55) : Theme.glowSoft.opacity(0.3),
                            lineWidth: max(0.8, s * (isTwilight ? 0.016 : 0.01)))
            )
            .frame(width: s * 0.20, height: s * 0.50)
            .offset(x: isLeft ? -s * 0.10 : s * 0.10, y: s * 0.02)
            // 左翅顺时针（+）、右翅逆时针（−）：根部收在胸部中央，翅尖向后（尾灯方向）外掠。
            // 上一版符号相反 → 翅尖朝头张开成「耳朵」，这是用户指出的方向错误。
            .rotationEffect(.degrees(isLeft ? (flap ? 38 : 30) : (flap ? -38 : -30)))
            .scaleEffect(x: flap ? 0.88 : 1, y: 1)
    }

    private func antenna(isLeft: Bool) -> some View {
        Capsule()
            .fill(headColor)
            .frame(width: max(1, s * 0.02), height: s * 0.12)
            .offset(x: isLeft ? -s * 0.06 : s * 0.06, y: -s * 0.37)
            .rotationEffect(.degrees(isLeft ? -24 : 24))
    }

    /// 两只小眼：给头一个「五官锚点」，玩家一眼认出哪端是头，就不会把发光球当脸。
    private func eye(isLeft: Bool) -> some View {
        Circle()
            .fill(isTwilight ? Color(hex: "F2E7C8") : Theme.glowSoft)
            .frame(width: max(1.2, s * 0.035), height: max(1.2, s * 0.035))
            .offset(x: isLeft ? -s * 0.045 : s * 0.045, y: -s * 0.275)
    }

    private var bodyColor: Color {
        isTwilight ? Color(hex: "2E2B24") : Color(hex: "6E5E30")
    }
    private var headColor: Color {
        isTwilight ? Color(hex: "1E1C18") : Color(hex: "4A3E1F")
    }
    /// 腹节/灯座：比身体再深一档，和发光球形成「暗节托着亮灯」的层次。
    private var abdomenColor: Color {
        isTwilight ? Color(hex: "16140F") : Color(hex: "3A3018")
    }
}
