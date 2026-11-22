import SwiftUI

/// 分享卡：不剧透布局，只显示难度/用时/星级/错误次数（对应方案 5.3）。
struct ShareCardView: View {
    let result: GameResult

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.nightTop, Theme.nightDeep],
                           startPoint: .topLeading, endPoint: .bottomTrailing)

            VStack(spacing: 14) {
                Text("Glimmerwood")
                    .ffFont(13, weight: .semibold, design: .rounded)
                    .foregroundColor(Theme.glowSoft)

                Text("今晚的萤火")
                    .ffFont(24, weight: .bold, design: .rounded)
                    .foregroundColor(Theme.textPrimary)

                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { i in
                        Image(systemName: i < result.stars ? "star.fill" : "star")
                            .foregroundColor(i < result.stars ? Theme.glow : Theme.textSecondary.opacity(0.4))
                            .ffFont(26)
                    }
                }

                VStack(spacing: 8) {
                    ShareStatRow(label: "难度", value: "\(result.level.size)×\(result.level.size) · L\(result.level.difficulty)")
                    ShareStatRow(label: "用时", value: formatTime(result.seconds))
                    ShareStatRow(label: "失误", value: "\(result.mistakes) 次")
                }
                .padding(.top, 4)

                Text("watch the glow, trust the logic")
                    .ffFont(11)
                    .italic()
                    .foregroundColor(Theme.textSecondary)
                    .padding(.top, 8)
            }
            .padding(28)
        }
        .frame(width: 300, height: 380)
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func formatTime(_ s: Double) -> String {
        let m = Int(s) / 60
        let sec = Int(s) % 60
        return String(format: "%02d:%02d", m, sec)
    }
}

private struct ShareStatRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).foregroundColor(Theme.textSecondary)
            Spacer()
            Text(value).foregroundColor(Theme.textPrimary).fontWeight(.medium)
        }
        .ffFont(14)
        .frame(width: 200)
    }
}
