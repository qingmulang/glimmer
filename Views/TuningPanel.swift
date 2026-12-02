import SwiftUI

// M62：整文件收进 DEBUG。此前只在「调用方」包了 #if DEBUG，视图本体没有，
// 靠 Release 的 wholemodule 优化 dead-strip 才没进包（实测归档二进制文案为 0）。
// 这是脆弱的：日后只要在 Release 路径误引用一次，整套调参 UI 就会进上架包。
// 两个调用点（GameView.sheet / ForestMapView.sheet）本来就在 #if DEBUG 内，收口零风险。
#if DEBUG

/// M3 真机手感调优面板（仅 DEBUG 构建可见）。
/// 双击/单击窗口、夜色节奏、呼吸周期、星级阈值均可实时滑动调整，
/// 改完直接返回游戏试玩，参数经 TuneConfig 持久化；定稿后把值回填代码默认值即可。
struct TuningPanel: View {
    @ObservedObject var cfg = TuneConfig.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("拖动滑杆实时调整，返回关卡立即生效。数值会自动保存在本机，重启不丢。试玩满意后告诉我最终值，我把它们写成正式默认值并从正式版移除本面板。")
                        .ffFont(12)
                        .foregroundColor(Theme.textSecondary)
                }

                Section("单局节奏") {
                    Stepper(value: $cfg.nightPace, in: 0.3...3.0, step: 0.1) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("夜色节奏  \(cfg.nightPace, specifier: "%.1f")×")
                            caption("6×6 走满 \(Int(TuneConfig.shared.nightDuration(for: 6)))s · 8×8 \(Int(TuneConfig.shared.nightDuration(for: 8)))s。调大=更宽松解压")
                        }
                    }
                }

                Section("手势手感") {
                    Stepper(value: $cfg.doubleTapWindow, in: 0.15...0.60, step: 0.01) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("双击窗口  \(Int(cfg.doubleTapWindow * 1000)) ms")
                            caption("两次点击间隔小于此值=放置萤火虫；调大更易触发双击，但可能误吞连续排除")
                        }
                    }
                    Stepper(value: $cfg.conflictFlash, in: 0.15...1.0, step: 0.05) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("冲突红闪  \(cfg.conflictFlash, specifier: "%.2f") s")
                            caption("放错时的红色反馈时长")
                        }
                    }
                }

                Section("视觉动效") {
                    Stepper(value: $cfg.breathDuration, in: 0.6...3.0, step: 0.1) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("呼吸周期  \(cfg.breathDuration, specifier: "%.1f") s")
                            caption("萤火虫明暗呼吸一次的时间。越慢越宁静")
                        }
                    }
                    Stepper(value: $cfg.barAnim, in: 0.1...1.0, step: 0.05) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("夜色条动画  \(cfg.barAnim, specifier: "%.2f") s")
                            caption("进度条过渡平滑度")
                        }
                    }
                }

                Section("评分阈值（夜色值 %）") {
                    Stepper(value: $cfg.star3, in: 20...70, step: 5) {
                        Text("3 星门槛  低于 \(Int(cfg.star3))%")
                    }
                    Stepper(value: $cfg.star2, in: (Double(Int(cfg.star3) + 5))...95.0, step: 5) {
                        Text("2 星门槛  低于 \(Int(cfg.star2))%")
                    }
                    caption("超出 2 星门槛即 1 星。主线只影响星级，不失败、不看广告")
                }

                Section {
                    Button("恢复默认参数") {
                        cfg.resetAll()
                    }
                    .foregroundColor(.red)
                }
            }
            .navigationTitle("手感调参 · DEBUG")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .ffFont(11)
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#endif // DEBUG
