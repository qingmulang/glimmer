import SwiftUI

/// M33：跨地标的「抵达」过场。
///
/// 为什么需要它（PM 判断）：一座地标 32/46/66 关，玩家在里面连打几十关，
/// 「下一关」这个动作已经被训练成"抬眼看下一个盘面"。跨过地标边界时，同样的动作
/// 会把人静默地送进另一片森林——棋盘尺寸可能变了、区域可能换了，界面上却没有任何一处
/// 承认这件事发生过。**没有被承认的变化，等于没有发生。**
///
/// 为什么不是弹窗/Alert：
///  · Alert 是系统语汇，语义是"需要你决策/警告"，放在庆祝节点上会读成"出错了"；
///  · Alert 会夺走整个屏幕却不给情绪，玩家只会点"好"，什么也没记住；
///  · 这里要做的是"换场"，不是"确认"。所以用一整屏的场景（同一枚剪影 + 同一句旁白），
///    和地图末端那张揭幕卡共用一套视觉语言，一头说"这里结束了"，一头说"这里开始了"。
///
/// 交互取舍：只给一个主动作「开始第 1 关」+ 一个退路「回到森林」。
/// 不做"轻点任意处继续"——不可见的热区在庆祝场景里只会造成误触，玩家还没看清就走了。
struct LandmarkArrivalView: View {
    let landmark: Landmark
    /// 上一座（刚点亮）。只用来判断是否换了区域，以及顶部那行"承接"。
    let previous: Landmark?

    let onStart: () -> Void
    let onBackToForest: () -> Void

    /// 入场动画开关：剪影先起，文字随后。整段 < 0.8s，不逼玩家等。
    @State private var entered = false
    /// 环与辉光的呼吸。常驻、极慢，让静止画面不像一张贴图。
    @State private var pulse = false

    private var regionChanged: Bool {
        guard let previous else { return false }
        return previous.region != landmark.region
    }

    /// 远星：与地图夜空同一种做法（确定性随机在 init 里算一次，滚动/重绘不跳）。
    private let dots: [(CGFloat, CGFloat, CGFloat)] = (0..<26).map { _ in
        (CGFloat.random(in: 0...1), CGFloat.random(in: 0...1), CGFloat.random(in: 0.6...1.6))
    }

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                header
                Spacer(minLength: 8)
                silhouetteBlock
                textualBlock
                Spacer(minLength: 8)
                actions
            }
            .ffPadding(.horizontal, 28)
            .ffPadding(.top, 26)
            .ffPadding(.bottom, 30)
        }
        .onAppear {
            SoundEngine.shared.play(.sparkle)
            Haptics.tick()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
                SoundEngine.shared.play(.flutter)
            }
            withAnimation(.easeOut(duration: 0.5)) { entered = true }
            // 呼吸稍晚启动，避免和入场缩放叠在一起像抖动。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: 背景
    private var background: some View {
        ZStack {
            LinearGradient(colors: [Theme.nightTop, Theme.nightDeep],
                           startPoint: .top, endPoint: .bottom)

            // 光源压在剪影身后——这是"前方有一点还没点亮的光"，不是装饰。
            RadialGradient(colors: [Theme.glow.opacity(Theme.mode == .twilight ? 0.10 : 0.13), .clear],
                           center: UnitPoint(x: 0.5, y: 0.38),
                           startRadius: 0, endRadius: 400)

            if Theme.mode == .night {
                GeometryReader { g in
                    ForEach(0..<dots.count, id: \.self) { i in
                        Circle()
                            .fill(Theme.glow.opacity(0.45))
                            .frame(width: dots[i].2, height: dots[i].2)
                            .position(x: dots[i].0 * g.size.width.ffSafe,
                                      y: dots[i].1 * g.size.height.ffSafe)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: 顶部承接（上一座已点亮 + 这是哪片区域）
    private var header: some View {
        VStack(spacing: 9) {
            if let previous {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").ffFont(10, weight: .semibold)
                    Text("\(previous.name) · 已点亮")
                        .ffFont(12.5, weight: .semibold, design: .rounded)
                }
                .foregroundColor(Theme.glow.opacity(0.88))
            }

            Text(regionChanged ? "新的一片森林 · \(landmark.region.name)"
                               : "下一处 · \(landmark.region.name)")
                .ffFont(11, weight: .semibold)
                .tracking(2.0)
                .foregroundColor(Theme.textSecondary.opacity(0.85))
        }
        .opacity(entered ? 1 : 0)
    }

    // MARK: 剪影（未点亮 + 暖色描边：还没亮，等你来点亮）
    private var silhouetteBlock: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Theme.glow.opacity(Theme.mode == .twilight ? 0.14 : 0.20), .clear],
                                     center: .center, startRadius: 0, endRadius: 136))
                .frame(width: 330, height: 330)
                .scaleEffect(pulse ? 1.05 : 0.94)
                .blur(radius: 6)

            Circle()
                .stroke(Theme.glowSoft.opacity(pulse ? 0.32 : 0.17), lineWidth: 1)
                .frame(width: 250, height: 250)

            // lit: false —— 新地标就是暗的。这里不假装它已经亮起来，
            // 那一圈暖色描边承担"下一站"的指引，和地图上 highlighted 的写法一致。
            LandmarkSilhouette(id: landmark.id, lit: false, size: 224, highlighted: true)
        }
        .frame(height: 262)
        .scaleEffect(entered ? 1 : 0.90)
        .opacity(entered ? 1 : 0)
    }

    // MARK: 名称 + 一句引入 + 规模
    private var textualBlock: some View {
        VStack(spacing: 12) {
            Text(landmark.name)
                .ffFont(30, weight: .bold, design: .rounded)
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(PlayerProfile.shared.personalized(landmark.intro))
                .ffFont(14.5)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .ffPadding(.horizontal, 6)

            Text("\(landmark.levelCount) 关 · 尚未点亮")
                .ffFont(11.5, weight: .medium)
                .monospacedDigit()
                .foregroundColor(Theme.textSecondary.opacity(0.66))
                .ffPadding(.horizontal, 10)
                .ffPadding(.vertical, 4)
                .background(Theme.textPrimary.opacity(0.06))
                .clipShape(Capsule())
        }
        .offset(y: entered ? 0 : 14)
        .opacity(entered ? 1 : 0)
        .animation(.easeOut(duration: 0.5).delay(0.10), value: entered)
    }

    // MARK: 出口
    private var actions: some View {
        VStack(spacing: 4) {
            Button(action: onStart) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text("开始第 1 关")
                }
                .ffFont(16, weight: .semibold)
                .foregroundColor(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(Theme.glowSoft))
            }
            .buttonStyle(ArrivalPressStyle())
            .accessibilityLabel("开始 \(landmark.name) 第 1 关")

            Button(action: onBackToForest) {
                Text("回到森林")
                    .ffFont(15, weight: .medium)
                    .foregroundColor(Theme.textPrimary.opacity(0.66))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ArrivalPressStyle())
            .accessibilityLabel("回到森林地图")
        }
        .offset(y: entered ? 0 : 14)
        .opacity(entered ? 1 : 0)
        .animation(.easeOut(duration: 0.5).delay(0.18), value: entered)
    }
}

private struct ArrivalPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
