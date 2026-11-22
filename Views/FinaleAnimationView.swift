import SwiftUI

/// 结算动画（M6 建立 / M8 重构居中 / M9 去矩形边界 + 主体留白）。
/// 成功：漫天荧光从四面八方螺旋汇聚正中心 → 白光爆闪 → 化虫 → 持续振翅。
/// 失败：漫天荧光汇聚 → 消散成虚无 → 浮现随机文案。
/// 纯 SwiftUI + CA 动画，独立于 ImageRenderer 静态分享卡。
///
/// M8 居中要点（勿回退）：所有子视图统一 `.position(x: cx, y: cy)`，ZStack 显式锁成 w×h，
/// 光带/远星全部 layout-neutral，中心恒为 (w/2, h/2)。
///
/// M9 融合要点（用户反馈「矩形动画区域有明显边界感，想要萤火虫和页面背景没有割裂」）：
///  1) 移除两处 `.clipped()`——它把 blur 后的斜向光束裁出笔直的矩形硬边；
///  2) 光束由「纯色 Ellipse + blur」改为「径向渐变 Ellipse」，自身边缘 alpha 归零；
///  3) 整个动画层加椭圆羽化遮罩，粒子从四周涌入时在边缘自然淡出，融进夜色而非撞上一条边框；
///  4) 成虫从 min(w,h)*0.72 缩到 *0.52，把负空间还给光晕，主体不再顶到容器边缘。
struct FinaleAnimationView: View {
    let won: Bool
    let failLine: LocalizedStringKey
    /// 动画整体时长（秒），到点后回调让上层显示按钮
    let onFinish: () -> Void

    // 相位时间轴（秒）
    private let tScatter: Double = 0.0
    private let tGather: Double = 0.8
    private let tConverge: Double = 1.55
    private let tReveal: Double = 1.72
    private let tSettle: Double = 2.15
    private let total: Double = 2.6

    @State private var elapsed: Double = 0
    @State private var started = false
    @Environment(\.horizontalSizeClass) private var hSize
    private var isTwilight: Bool { Theme.mode == .twilight }

    /// M59：主体比例。M9 为 iPhone 定 0.52（留白还给光晕）；M59 舞台收窄到近 4:3 后，
    /// iPad 主体温和放大到 0.58 让仪式主角更聚焦；compact 仍是 0.52，iPhone 逐像素不变。
    private var creatureRatio: CGFloat { FFAdapt.isRegular(hSize) ? 0.58 : 0.52 }

    /// 薄暮浅底上「白光爆闪」会糊成一片白、看不出收束感，改用饱和金 → 透明的扩闪
    private var burstColors: [Color] {
        isTwilight
            ? [Theme.glowStrong, Theme.glow.opacity(0.72), Color.clear]
            : [Color.white, Theme.glowStrong.opacity(0.92), Theme.glow.opacity(0)]
    }
    private var particleColors: [Color] {
        isTwilight
            ? [Theme.glowStrong, Theme.glowSoft.opacity(won ? 0.55 : 0.35)]
            : [Theme.glowStrong.opacity(0.95), Theme.glow.opacity(won ? 0.55 : 0.35)]
    }

    /// M8 粒子：从画布四周（椭圆轨道、半径 0.72–1.18）起飞，四边四角都有来源。
    private let particles: [FinaleParticle] = (0..<30).map { i in
        let angle = Double(i) / 30.0 * .pi * 2 + Double((i * 17) % 7) * 0.06
        let radius = 0.72 + Double((i * 37) % 100) / 100.0 * 0.46
        let phase = Double((i * 53) % 100) / 100.0 * .pi * 2
        return FinaleParticle(angle: angle, radius: radius, phase: phase,
                              size: 3 + Double(i % 4), speed: 0.8 + Double(i % 5) * 0.12)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width.ffSafe
            let h = geo.size.height.ffSafe
            let m = min(w, h).ffSafe
            let cx = w / 2
            let cy = h / 2

            ZStack {
                // 阶段 0：氛围背景——斜向光束 + 远星（layout-neutral，不撑大布局）
                // M11：远星只在汇聚阶段存在，t=2.15 后渐隐；否则动画播完画面上
                // 会残留一两颗孤立灰点，像屏幕坏点（用户截图里可见）。
                FinaleAtmosphere(w: w, h: h, won: won, starFade: starFade)
                    .position(x: cx, y: cy)

                // 阶段 1-2：漫天荧光从四周旋转汇聚到严格中心
                ForEach(particles) { p in
                    particleView(p, cx: cx, cy: cy, w: w, h: h)
                }

                // 阶段 2.5：汇聚收成一点后的白光爆闪
                if won && elapsed >= tConverge && elapsed < tConverge + 0.36 {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: burstColors,
                                center: .center, startRadius: 0, endRadius: (m * 0.42).ffRadius
                            )
                        )
                        .frame(width: m * 0.88, height: m * 0.88)
                        .scaleEffect(0.28 + burstProgress * 1.05)
                        .opacity(burstOpacity)
                        .position(x: cx, y: cy)
                }

                // 阶段 3（成功）：白光里浮现萤火虫 + 余晖 + 持续振翅
                if won && elapsed >= tReveal {
                    FireflyCreature(size: m * creatureRatio, wingSpeed: 0.7)
                        .scaleEffect(convergeScale)
                        .opacity(convergeOpacity)
                        .animation(.spring(response: 0.45, dampingFraction: 0.6), value: elapsed >= tReveal)
                        .position(x: cx, y: cy)
                    if elapsed < tReveal + 0.5 {
                        Circle()
                            .fill((isTwilight ? Theme.glow : Theme.glowStrong)
                                    .opacity(flashOpacity * (isTwilight ? 0.42 : 1)))
                            .frame(width: m * 0.48, height: m * 0.48)
                            .blur(radius: 16)
                            .scaleEffect(1 + flashOpacity)
                            .animation(.easeOut(duration: 0.5), value: elapsed)
                            .position(x: cx, y: cy)
                    }
                }

                // 阶段 3（失败）：中心虚无 + 浮现文案
                if !won && elapsed >= tSettle {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .ffFont(22)
                            .foregroundColor(Theme.textSecondary.opacity(0.7))
                        Text(failLine)
                            .ffFont(19, weight: .medium, design: .rounded)
                            .foregroundColor(Theme.textPrimary)
                            .multilineTextAlignment(.center)
                    }
                    .opacity(textOpacity)
                    .offset(y: textOffset)
                    .animation(.easeOut(duration: 0.5), value: elapsed >= tSettle)
                    .position(x: cx, y: cy)
                }
            }
            // 锁定 ZStack 尺寸 = GeometryReader 尺寸，所有 .position 共用同一坐标系
            .frame(width: w, height: h)
            // M9：不再 clipped()。用「正方形径向渐变 → 拉伸成椭圆」做羽化遮罩：
            // 中心完全不透明，短边边缘 alpha 归零；粒子越靠近边缘越淡，和页面夜色连续过渡。
            .mask(
                RadialGradient(
                    gradient: Gradient(stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.52),
                        .init(color: .black.opacity(0.72), location: 0.76),
                        .init(color: .clear, location: 1.0),
                    ]),
                    center: .center,
                    startRadius: 0,
                    endRadius: (m * 0.5).ffRadius
                )
                .frame(width: m, height: m)
                .scaleEffect(x: w / max(1, m), y: h / max(1, m))
            )
        }
        .onAppear {
            guard !started else { return }
            started = true
            // 定时器驱动相位（0.033s ≈ 30fps，足够顺滑且省电）
            Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { timer in
                Task { @MainActor in
                    self.elapsed += 0.033
                    if self.elapsed >= self.total {
                        timer.invalidate()
                        self.elapsed = self.total
                        self.onFinish()
                    }
                }
            }
        }
    }

    // MARK: 单颗粒子：从四周椭圆轨道出发，边旋转边螺旋收拢到 (cx, cy)
    private func particleView(_ p: FinaleParticle, cx: CGFloat, cy: CGFloat,
                              w: CGFloat, h: CGFloat) -> some View {
        let t = elapsed
        let gatherT = max(0, min(1, (t - tGather) / (tConverge - tGather)))
        let driftT = max(0, min(1, t / tGather))
        let spin = t * p.speed + gatherT * gatherT * .pi * 2.2
        let angle = p.angle + spin + sin(t * 2 + p.phase) * 0.12
        let radiusFactor = 1.0 - 0.18 * driftT - 0.82 * easeInOut(gatherT)
        let rx = w * 0.48 * p.radius * radiusFactor
        let ry = h * 0.48 * p.radius * radiusFactor
        let x = cx + cos(angle) * rx
        let y = cy + sin(angle) * ry

        let dissolveT = won ? 0 : max(0, min(1, (t - tConverge) / (tSettle - tConverge)))
        let dissolveScale = 1 - dissolveT
        let alpha = alphaFor(t: t, gatherT: gatherT, dissolveT: dissolveT)

        return Circle()
            .fill(
                RadialGradient(
                    colors: particleColors,
                    center: .center, startRadius: 0, endRadius: (p.size * 1.6).ffRadius
                )
            )
            .frame(width: p.size * 2.4, height: p.size * 2.4)
            .shadow(color: Theme.glow.opacity(0.7), radius: p.size)
            .scaleEffect(dissolveScale)
            .opacity(alpha)
            .position(x: x, y: y)
    }

    private func alphaFor(t: Double, gatherT: Double, dissolveT: Double) -> Double {
        if t < tGather { return 0.9 }
        if won { return 0.9 * (1 - gatherT) * (t > tConverge ? 0 : 1) }
        return dissolveT > 0 ? 0.9 * (1 - dissolveT) : 0.9 * (1 - gatherT * 0.3)
    }

    private var convergeScale: CGFloat {
        let p = max(0, min(1, (elapsed - tReveal) / 0.45))
        return CGFloat(0.72 + 0.28 * p)
    }
    private var convergeOpacity: CGFloat {
        CGFloat(max(0, min(1, (elapsed - tReveal) / 0.28)))
    }
    private var burstProgress: Double { max(0, min(1, (elapsed - tConverge) / 0.20)) }
    private var burstOpacity: Double {
        let d = elapsed - tConverge
        guard d >= 0, d < 0.36 else { return 0 }
        if d < 0.08 { return (d / 0.08) * 0.95 }
        return max(0, 0.95 * (1 - (d - 0.08) / 0.28))
    }
    private var flashOpacity: Double {
        let d = elapsed - tReveal
        return d < 0 ? 0 : max(0, 0.55 * (1 - d / 0.5))
    }
    private var textOpacity: Double { max(0, min(1, (elapsed - tSettle) / 0.4)) }
    private var textOffset: CGFloat { CGFloat(max(0, 12 - (elapsed - tSettle) * 30)) }
    /// 远星在汇聚完成后 0.6s 内淡出，留一只干净的萤火虫给结算页
    private var starFade: Double { max(0, min(1, (2.15 - elapsed) / 0.60)) }

    private func easeInOut(_ x: Double) -> Double {
        x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
    }
}

private struct FinaleParticle: Identifiable {
    let id = UUID()
    let angle: Double
    let radius: Double
    let phase: Double
    let size: Double
    let speed: Double
}

/// M9 氛围背景层：两道斜向柔光束 + 12 颗远星。
/// 全部 `.position()` 绝对定位（layout-neutral），不再撑大父级 ZStack；
/// 关键变化：不再 `.clipped()`，光束自身用径向渐变把边缘 alpha 收成 0，
/// 因此不会在页面上留下任何矩形边界。
private struct FinaleAtmosphere: View {
    let w: CGFloat
    let h: CGFloat
    let won: Bool
    /// 远星整体透明度（M11：仪式结束后归零）
    let starFade: Double

    @State private var shimmer = false
    private var twilight: Bool { Theme.mode == .twilight }
    private var m: CGFloat { min(w.ffSafe, h.ffSafe).ffSafe }

    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                beamColor.opacity(beamOpacity),
                                beamColor.opacity(beamOpacity * 0.38),
                                Color.clear,
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: (m * 0.62).ffRadius
                        )
                    )
                    .frame(width: w.ffSafe * 1.20, height: h.ffSafe * (i == 0 ? 0.88 : 0.64))
                    .rotationEffect(.degrees(i == 0 ? -28 : -20))
                    .blur(radius: 18)
                    .position(x: w.ffSafe * (i == 0 ? 0.42 : 0.66),
                              y: h.ffSafe * (i == 0 ? 0.34 : 0.70))
            }

            // 薄暮浅底上这些远星就是 12 颗灰点，看起来像屏幕脏了，直接不渲染
            if !twilight {
                ForEach(0..<12, id: \.self) { i in
                    let fx = CGFloat((i * 73 + 11) % 100) / 100
                    let fy = CGFloat((i * 47 + 29) % 100) / 100
                    let d: CGFloat = 1.2 + CGFloat(i % 3) * 0.7
                    Circle()
                        .fill(starColor.opacity(starOpacity(for: i)))
                        .frame(width: d, height: d)
                        .position(x: w.ffSafe * (0.06 + fx * 0.88), y: h.ffSafe * (0.08 + fy * 0.84))
                }
            }
        }
        .frame(width: w.ffSafe, height: h.ffSafe)
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                shimmer = true
            }
        }
    }

    private var beamColor: Color {
        if twilight { return won ? Color(hex: "E6D8B4") : Color(hex: "DCD9CF") }
        return won ? Color(hex: "7A6A3E") : Color(hex: "2C4C6E")
    }
    /// 薄暮再降一档：浅底上暖光只需一层若有若无的空气感
    private var beamOpacity: Double { twilight ? 0.10 : 0.22 }
    private var starColor: Color {
        if twilight { return Color(hex: "5A6876") }
        return won ? Theme.glowStrong : Color(hex: "9FB8CC")
    }
    private func starOpacity(for i: Int) -> Double {
        let base = twilight ? 0.22 : 0.34
        let phase = Double(i % 4) * 0.17
        return (base + (shimmer ? phase : -phase * 0.5)) * starFade
    }
}
