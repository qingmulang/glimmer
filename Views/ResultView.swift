import SwiftUI

/// 结算页：星级 + 汇聚仪式动画 + 战绩 + 下一关/重玩/退出。
/// M8：移除页面内 ShareCardView 预览（与星级/战绩完全重复，占据 190pt 把动画压到 168pt）。
/// M11 下半部重做（用户截图反馈「拥挤」+ 资深设计师复核）：
///  · 战绩从三行裸列表改为分组卡片：图标定宽、数值等宽数字、行间内缩分隔线、与按钮同一右边线；
///  · 主次对调——核心循环「再来一局」拿 filled primary，「分享」降为 outline secondary；
///  · 金底不再配白字（对比仅 ~2.3:1），改深墨字（~6:1）；「返回森林」补足 44pt 热区；
///  · 操作区常驻占位而非 if 插入，动画播完只淡入，避免 ScrollView 内容高度跳变；
///  · 加一层极淡萤火余晖，把动画区与战绩区连起来，消掉「动画结束后上半页是黑洞」的割裂。
struct ResultView: View {
    let result: GameResult
    /// M53：结算 sheet 在 iPad 上是 page sheet（近全屏高），内容自然高度只有约一半，
    /// 顶部对齐会让重心整体上飘、下半部空一大块。regular 下按视口高度居中内容。
    @Environment(\.horizontalSizeClass) private var hSize
    /// M37：每日题通关徽标读完成态。主线关不会用到，缺省单例不影响现有行为。
    @ObservedObject private var daily = DailyRecord.shared
    let onReplay: () -> Void
    /// 通关且存在下一关时由上层提供；nil（最后一关 / 每日题 / 失败）时主按钮回退为「再来一局/再试一次」。
    let onNextLevel: (() -> Void)?
    /// M32：跨地标时把「下一关」换成「前往 {下一处}」。
    /// 结算页停的这 3 秒，是玩家最可能自问"我现在在哪、下一步去哪"的时刻，
    /// 旧文案只写「下一关」，等于默认他知道自己已经换了地方。
    var nextLabel: String? = nil
    /// M33：刚点亮的地标名。跨地标时标题下补一枚「已点亮」徽标。
    /// 这一屏是玩家唯一会停下来的结算画面，先给"完成"再给"去哪"，
    /// 比只换按钮文案更接近他此刻真实的心理顺序。
    var finishedLandmark: String? = nil
    let onExit: () -> Void

    /// 是否把主按钮升级为「下一关」。
    /// 主线通关后玩家的峰值意图是"趁热往前"，不是回头重刷刚解过的题（重玩入口在森林地图天然存在）；
    /// 失败态必须保持"重开本关"，否则等于失败跳过，摧毁关卡门槛。
    private var canGoNext: Bool { result.won && onNextLevel != nil }
    @State private var showShare = false
    @State private var showCopied = false
    /// 动画是否已播完（播完后才让操作区可点，避免打断仪式感）
    @State private var animationDone = false
    /// 失败文案：进入结算时随机抽一条，避免每次单调（M6）
    @State private var failLine: LocalizedStringKey = ResultView.randomFailLine()

    /// 失败文案池（萤火森林诗意调性，用户指定的两条优先收录）
    private static let failLines: [LocalizedStringKey] = [
        "萤火还在，路还长",
        "今晚的风有点急",
        "歇一歇，光不会灭",
        "差一点，就照亮整片林子了",
        "林子会等你再回来",
        "慢一点，萤火不赶路",
    ]
    private static func randomFailLine() -> LocalizedStringKey {
        failLines.randomElement() ?? failLines[0]
    }

    var body: some View {
        ZStack {
            // M54：M52 的渐变底板 + 金色顶缘高光只给 iPad（regular）。用户明确
            //「只让改 iPad，不是改 iPhone」——iPhone 恢复 M52 前的纯 nightDeep 背景，
            // 与棋盘页同色是 iPhone 原有观感，不动。
            if FFAdapt.isRegular(hSize) {
                LinearGradient(
                    colors: [Theme.nightTop, Theme.nightBottom, Theme.nightDeep],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack {
                    Rectangle()
                        .fill(LinearGradient(colors: [Theme.glowSoft.opacity(0.55), Theme.glowSoft.opacity(0)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(height: 3)
                    Spacer()
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            } else {
                Theme.nightDeep.ignoresSafeArea()
            }

            // M11：仪式动画播完后粒子与远星都已淡出，若下半页只剩纯黑，
            // 战绩就像浮在虚空里。这一层余晖让「萤火照亮战绩」，上下连续而非两截。
            // M54：iPad 0.08/0.12（M52 提亮版）；iPhone 还原 M52 前的 0.05/0.075。
            RadialGradient(
                colors: [Theme.glow.opacity(FFAdapt.isRegular(hSize)
                    ? (Theme.mode == .twilight ? 0.08 : 0.12)
                    : (Theme.mode == .twilight ? 0.05 : 0.075)), Color.clear],
                center: UnitPoint(x: 0.5, y: 0.30),
                startRadius: 0,
                endRadius: 420
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            if result.won { winView } else { loseView }
        }
        .onAppear {
            // M11 音序：双峰由单个 bloom 长音的包络提供，不再用 bloom + chime 两路叠加。
            // 旧版 2.2s 内 6 路齐发、1.55–2.2s 有 4–5 路同时发声，是「刺耳」的直接来源。
            // 现在最多 2 路重叠且频段错开：低音床 + 中频上行 → 单音轻叮 → 双峰和弦 → 低频振翅。
            if result.won {
                SoundEngine.shared.play(.pad)
                SoundEngine.shared.play(.gather)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) { SoundEngine.shared.play(.sparkle) }
                // 峰 1 ≈ 1.66s 对齐爆闪，峰 2 ≈ 2.17s 对齐化虫振翅
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.48) { SoundEngine.shared.play(.bloom) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.45) { SoundEngine.shared.play(.flutter) }
            } else {
                // 失败：不加明亮音床，保持冷调稀疏，与成功形成听觉反差
                SoundEngine.shared.play(.dissolve)
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [shareImage()])
        }
        .overlay(alignment: .top) {
            if showCopied {
                Text("已生成分享卡").font(.caption).ffPadding(8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .ffPadding(.top, 8)
                    .transition(.opacity)
            }
        }
        // M52：iPad 结算页改 page sheet，四周露出被压暗的棋盘页，面板不再与背景糊成一片。
        .ffSheetSizing()
    }

    // MARK: 通关结算：暖金庆祝 + 汇聚成虫动画 + 星级 + 战绩 + 再来/分享
    private var winView: some View {
        GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(spacing: FFMetric.value(16, 28, hSize)) {
                    Text(LocalizedStringKey(result.stars == 3 ? "星光满林" : "萤火归巢"))
                        .ffFont(28, weight: .bold, design: .rounded)
                        .foregroundColor(Theme.textPrimary)

                    if let finishedLandmark, result.won {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles").ffFont(10, weight: .semibold)
                            Text("\(finishedLandmark) · 已点亮")
                                .ffFont(12.5, weight: .semibold, design: .rounded)
                        }
                        .foregroundColor(Theme.glowSoft)
                        .ffPadding(.horizontal, 11)
                        .ffPadding(.vertical, 5)
                        .background(Theme.glow.opacity(0.14))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.glowSoft.opacity(0.35), lineWidth: 1))
                        .transition(.opacity)
                    }

                    // M37：每日题通关徽标——"今晚已点亮 + 连续 N 天"是玩家最想晒的一句。
                    // 放在标题下第一屏，不和星级/战绩抢位置。
                    if result.isDaily && result.won {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").ffFont(11, weight: .semibold)
                            Text("今晚已点亮 · 连续 \(daily.streak) 天")
                                .ffFont(12.5, weight: .semibold, design: .rounded)
                        }
                        .foregroundColor(Theme.glowSoft)
                        .ffPadding(.horizontal, 11)
                        .ffPadding(.vertical, 5)
                        .background(Theme.glow.opacity(0.14))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.glowSoft.opacity(0.35), lineWidth: 1))
                        .transition(.opacity)
                    }

                HStack(spacing: FFMetric.value(12, 16, hSize)) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: i < result.stars ? "star.fill" : "star")
                            .foregroundColor(i < result.stars ? Theme.glow : Theme.textSecondary.opacity(0.35))
                            // M54：iPad 保留 M52 的 40pt + 发光 + spring 入场；
                            // iPhone 还原 M52 前 34pt、无 glow、静态显示。
                            .ffFont(FFMetric.value(34, 40, hSize))
                            .shadow(color: FFAdapt.isRegular(hSize) && i < result.stars ? Theme.glow.opacity(0.55) : .clear,
                                    radius: FFAdapt.isRegular(hSize) && i < result.stars ? 12 : 0)
                            .scaleEffect(FFAdapt.isRegular(hSize) ? (animationDone ? 1 : 0.6) : 1)
                            .opacity(FFAdapt.isRegular(hSize) ? (animationDone ? 1 : 0) : 1)
                    }
                }
                .animation(FFAdapt.isRegular(hSize)
                           ? .spring(response: 0.5, dampingFraction: 0.6).delay(0.15)
                           : nil, value: animationDone)

                    // M38 竞速关：把"限时挑战"的口径说清楚，星级按用时+失误综合给。
                    if result.isTimed {
                        HStack(spacing: 5) {
                            Image(systemName: "timer").ffFont(10, weight: .semibold)
                            Text("竞速关 · 用时＋失误评星")
                        }
                        .ffFont(12, weight: .semibold, design: .rounded)
                        .foregroundColor(Theme.glowSoft)
                        .ffPadding(.horizontal, 11).ffPadding(.vertical, 5)
                        .background(Theme.glow.opacity(0.14))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.glowSoft.opacity(0.35), lineWidth: 1))
                    }

                // M8 主视觉放大：删掉重复分享卡预览后，把空间全部给仪式动画。
                // M54：iPad page sheet 近全屏高，动画区从 300 撑到 480，让仪式感与
                // 上下留白舒展；compact 保持 300 逐像素不变。
                // M59：舞台收窄。M54 只把高度 300→480，宽度仍撑满内容列（约 970pt），
                // 舞台变成 2:1 扁长方形；汇聚动画原本按近圆舞台设计，粒子轨道/光晕/
                // 羽化遮罩全被横向拉伸，主体被稀释在巨大横向留白里 → 用户「动画被压缩」。
                // regular 收窄到 620pt（≈1.3:1），主体占比 26%→40%，仪式感重新聚焦；
                // compact 传 nil = 不加宽度约束，等价于原来的 .frame(height:300)，iPhone 逐像素不变。
                FinaleAnimationView(won: true, failLine: "") { animationDone = true }
                    .frame(width: FFAdapt.isRegular(hSize) ? 620 : nil,
                           height: FFMetric.value(300, 480, hSize))

                    statsBlock

                    actionBlock
                        .opacity(animationDone ? 1 : 0)
                        .allowsHitTesting(animationDone)
                }
                .ffPadding(.horizontal, 24)
                .ffPadding(.vertical, 20)
                .animation(.easeIn(duration: 0.35), value: animationDone)
                // M53：iPad page sheet 近全屏高，内容自然高只有约一半，顶部对齐会重心上飘、
                // 下半部空一大块。撑到视口最小高 + 垂直居中；内容超高时 minHeight 不截断，
                // ScrollView 照常滚动。compact 传 0 → 等价原样，iPhone 逐像素不变。
                .frame(minHeight: FFAdapt.isRegular(hSize) ? geo.size.height : 0, alignment: .center)
            }
        }
    }

    // MARK: 失败结算：冷调 + 荧光消散动画 + 随机文案 + 突出再试
    private var loseView: some View {
        GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(spacing: FFMetric.value(18, 28, hSize)) {
                    Text("萤火暂歇")
                        .ffFont(28, weight: .bold, design: .rounded)
                        .foregroundColor(Theme.textPrimary)

                    // M59：同 win 分支，失败舞台一并收窄到 620（compact 传 nil 保持原样）。
                    FinaleAnimationView(won: false, failLine: failLine) { animationDone = true }
                        .frame(width: FFAdapt.isRegular(hSize) ? 620 : nil,
                               height: FFMetric.value(280, 440, hSize))

                    statsBlock
                        .ffPadding(.top, 4)

                    actionBlock
                        .opacity(animationDone ? 1 : 0)
                        .allowsHitTesting(animationDone)
                }
                .ffPadding(.horizontal, 24)
                .ffPadding(.vertical, 24)
                .animation(.easeIn(duration: 0.35), value: animationDone)
                .frame(minHeight: FFAdapt.isRegular(hSize) ? geo.size.height : 0, alignment: .center)
            }
        }
    }

    // MARK: 战绩分组卡（M11）
    private var statsBlock: some View {
        VStack(spacing: 0) {
            ResultStat(icon: "clock", label: "用时", value: formatTime(result.seconds))
            statDivider
            ResultStat(icon: "heart", label: "失误", value: "\(result.mistakes) 次")
            statDivider
            ResultStat(icon: "puzzlepiece", label: "难度", value: "L\(result.level.difficulty)")
        }
        .ffPadding(.horizontal, 16)
        .ffPadding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Theme.cardStroke, lineWidth: 1)
                )
        )
    }

    /// 内缩分隔线：从文字起点开始（20pt 图标 + 10pt 间距；regular 36+14=50），inset-grouped 的视觉语法
    private var statDivider: some View {
        Rectangle()
            .fill(Theme.cardDivider)
            .frame(height: 1)
            .ffPadding(.leading, FFMetric.value(30, 50, hSize))
    }

    // MARK: 操作区（M11 主次对调）
    /// M55：按钮文字经 M51 已放大到 ~26pt，但按钮高度/间距还是写死的 50/12/8，
    /// 文字顶到胶囊边缘显得拥挤。补齐参数层：regular 下高度与间距按 M51 节奏放大，
    /// compact 传原值，iPhone 逐像素不变。
    private var actionBlock: some View {
        VStack(spacing: FFMetric.value(8, 14, hSize)) {
            HStack(spacing: FFMetric.value(12, 18, hSize)) {
                // 核心循环优先：通关且有下一关时升级为「下一关」，把连续闯关的惯性接住；
                // 失败 / 最后一关 / 每日题仍回退为「再试一次 / 再来一局」（重开本关）。
                // 分享是可选外环，不该拿走最重视觉权重。
                Button(action: { canGoNext ? onNextLevel?() : onReplay() }) {
                    HStack(spacing: FFMetric.value(8, 12, hSize)) {
                        Image(systemName: canGoNext ? "arrow.right.circle.fill" : "arrow.counterclockwise")
                        Text(LocalizedStringKey(canGoNext ? (nextLabel ?? "下一关") : (result.won ? "再来一局" : "再试一次")))
                    }
                    .ffFont(16, weight: .semibold)
                    .frame(maxWidth: .infinity, minHeight: FFMetric.value(50, 76, hSize))
                    .background(Capsule().fill(Theme.glowSoft))
                    .foregroundColor(Theme.onAccent)
                }
                .buttonStyle(ResultPressStyle())

                if result.won {
                    Button(action: { showShare = true }) {
                        HStack(spacing: FFMetric.value(8, 12, hSize)) {
                            Image(systemName: "square.and.arrow.up")
                            Text("分享")
                        }
                        .ffFont(16, weight: .semibold)
                        .frame(maxWidth: .infinity, minHeight: FFMetric.value(50, 76, hSize))
                        .background(
                            Capsule().stroke(Theme.glowSoft.opacity(0.70), lineWidth: 1.2)
                        )
                        .foregroundColor(Theme.glowSoft)
                    }
                    .buttonStyle(ResultPressStyle())
                }
            }

            Button(action: onExit) {
                Text("返回森林")
                    .ffFont(15, weight: .medium)
                    .foregroundColor(Theme.textPrimary.opacity(0.72))
                    .frame(maxWidth: .infinity, minHeight: FFMetric.value(44, 64, hSize))
                    .contentShape(Rectangle())
            }
            .buttonStyle(ResultPressStyle())
        }
    }

    private func formatTime(_ s: Double) -> String {
        let m = Int(s) / 60
        let sec = Int(s) % 60
        return String(format: "%02d:%02d", m, sec)
    }

    /// 点「分享」时才用 ImageRenderer 生成分享卡图片（M8：页面不再常驻预览）。
    private func shareImage() -> UIImage {
        let card = ShareCardView(result: result)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage ?? UIImage()
    }
}

/// 统一按压反馈：自定义填充/描边按钮没有系统高亮，补一个轻微回弹保持「可点」的确认感。
private struct ResultPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct ResultStat: View {
    let icon: String
    let label: LocalizedStringKey
    let value: String
    /// M56：字号经 M51 放大到 ~25pt，行高/图标宽/间距还写死旧值（42/20/10），
    /// 三行挤在一起（用户「框中部分过于拥挤」）。全部走参数层，compact 原值。
    @Environment(\.horizontalSizeClass) private var hSize
    var body: some View {
        HStack(spacing: FFMetric.value(10, 14, hSize)) {
            // 定宽图标：SF Symbol 各自宽度不同，不锁宽会让三行文字起点参差
            Image(systemName: FFSymbol.safe(icon))
                .ffFont(15)
                .frame(width: FFMetric.value(20, 36, hSize), alignment: .leading)
                .foregroundColor(Theme.textSecondary)
            Text(label)
                .ffFont(15)
                .foregroundColor(Theme.textSecondary)
            Spacer(minLength: FFMetric.value(12, 18, hSize))
            Text(value)
                .ffFont(16, weight: .semibold)
                .monospacedDigit()
                .foregroundColor(Theme.textPrimary)
        }
        .frame(minHeight: FFMetric.value(42, 76, hSize))
    }
}

/// UIKit 分享面板桥接。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
