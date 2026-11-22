import SwiftUI

/// 每日萤火：全球同题，确定性生成（对应方案 5.3）。
///
/// M46 iPad 适配：照搬 M44/M45 的「两套垂直布局容器 + 共享子组件」。
///  · regular（iPad 全屏）：标题块贴顶、信息卡居中、主按钮贴底，宽度由屏宽驱动；
///  · compact（iPhone / 分屏）：M46 之前的紧凑成组 VStack，数值逐项照搬，逐像素不变。
/// 手势、状态、完成态文案、本地化全部只有一份实现，分叉只发生在外层 VStack。
struct DailyView: View {
    @ObservedObject var bank: PuzzleBank
    /// M37：完成态持久化——做完给成绩与连续天数，按钮改口"再玩一次"。
    @ObservedObject private var record = DailyRecord.shared
    let onStart: (Puzzle) -> Void

    @Environment(\.horizontalSizeClass) private var hSize
    private var isRegular: Bool { FFAdapt.isRegular(hSize) }

    private let daily: (puzzle: Puzzle, seed: Int)

    init(bank: PuzzleBank, onStart: @escaping (Puzzle) -> Void) {
        self.bank = bank
        self.onStart = onStart
        self.daily = bank.dailyPuzzle()
    }

    private var dateText: String {
        // M47：之前写死 zh_CN，en/es/fr 下「今晚的萤火」标题是英文、日期却是中文。
        // 用系统 locale + 模板，让四种语言都拿到各自习惯的「月日 · 星期」格式。
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("MMMd EEEE")
        return f.string(from: Date())
    }

    var body: some View {
        ZStack {
            NightSkyBackgroundDaily()
            GeometryReader { geo in
                let width = geo.size.width.ffSafe
                if isRegular {
                    regularLayout(width: width)
                } else {
                    compactLayout()
                }
            }
        }
    }

    // MARK: - 两套垂直布局（M46）

    /// iPad：三段锚定，与引导页 M44 同一范式。信息块宽度由 `FFLayout.infoWidth`
    /// 屏宽驱动，卡片 / 按钮只取其中的可读上限，不做 918pt 的超长横条。
    private func regularLayout(width: CGFloat) -> some View {
        let info = FFLayout.infoWidth(width)
        let card = min(info, 560)
        let action = min(info, 640)
        return VStack(spacing: 0) {
            titleBlock
                .padding(.top, 40)
            Spacer(minLength: 24)
            infoCard
                .frame(width: card)
            Spacer(minLength: 24)
            startButton(height: FFMetric.value(64, 76, hSize))
                .frame(width: action)
                .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// iPhone：M46 之前原排布，逐项照搬，禁止改动任何数值。
    private func compactLayout() -> some View {
        VStack(spacing: 28) {
            Spacer()
            titleBlock
            infoCard
                .frame(maxWidth: 320)
            startButton(height: 50)
                .frame(maxWidth: 240, minHeight: 50)
            Spacer()
        }
        .padding()
    }

    // MARK: - 共享子组件（两套布局复用，宽度由容器决定）

    private var titleBlock: some View {
        VStack(spacing: FFSpace.s(10, hSize)) {
            Image(systemName: "sparkles")
                .ffFont(40)
                .foregroundColor(Theme.glow)
                .shadow(color: Theme.glow.opacity(0.7), radius: 12)
            Text("今晚的萤火")
                .ffFont(28, weight: .bold, design: .rounded)
                .foregroundColor(Theme.textPrimary)
            Text(dateText)
                .ffFont(14)
                .foregroundColor(Theme.textSecondary)
        }
    }

    private var infoCard: some View {
        VStack(spacing: FFSpace.s(10, hSize)) {
            Text("\(daily.puzzle.size)×\(daily.puzzle.size) · 难度 L\(daily.puzzle.difficulty)")
                .ffFont(15)
                .foregroundColor(Theme.textPrimary)

            // M37：完成态——"全球同题比时间"要有成绩可看，连续天数驱动次日回访。
            if record.isDone() {
                HStack(spacing: 12) {
                    Label("已点亮", systemImage: "checkmark.circle.fill")
                    Label(DailyRecord.timeText(record.best() ?? 0), systemImage: "clock")
                    Label("连续 \(record.streak) 天", systemImage: "flame.fill")
                }
                .ffFont(12, weight: .medium)
                .foregroundColor(Theme.glowSoft)
            } else {
                Text("全球同一道题，看看你今晚需要多久")
                    .ffFont(12)
                    .foregroundColor(Theme.textSecondary)
            }
        }
        .ffPadding(20)
        // M47：卡片高度跟随字号与纵向呼吸，避免 560pt 宽 × 90pt 高的扁条。
        .ffCardHeight(110)
        // 旧版写死 Color.white：薄暮（浅底）下这张卡直接消失。
        // 统一走 Theme.textPrimary 的低透明度，两种主题都是"比底亮一档"。
        .background(record.isDone()
                    ? Theme.glow.opacity(Theme.mode == .night ? 0.12 : 0.16)
                    : Theme.textPrimary.opacity(Theme.mode == .night ? 0.05 : 0.03))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(Theme.glowSoft.opacity(record.isDone() ? 0.30 : 0.07), lineWidth: 1))
    }

    private func startButton(height: CGFloat) -> some View {
        Button(action: { onStart(daily.puzzle) }) {
            HStack(spacing: 8) {
                Image(systemName: record.isDone() ? "arrow.clockwise" : "play.fill")
                    .ffFont(13, weight: .bold)
                Text(record.isDone() ? "再玩一次，刷新用时" : "开始今晚的谜题")
                    .ffFont(16, weight: .semibold)
            }
            .foregroundColor(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Theme.glowSoft)
            .clipShape(Capsule())
            .shadow(color: Theme.glowSoft.opacity(0.26), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
    }
}

private struct NightSkyBackgroundDaily: View {
    var body: some View {
        LinearGradient(colors: [Theme.nightTop, Theme.nightDeep],
                       startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    }
}
