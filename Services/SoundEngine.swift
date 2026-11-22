import AVFoundation
import Foundation

/// 程序化音效引擎（M6 建立 / M9 修反馈 / M11 重做音色）。
/// 用 AVAudioEngine 实时合成，不打包任何音频文件：
///  1) 版权——AdMob 变现项目对音频版权敏感，CC0 也需留存档证明，合成音零版权风险；
///  2) 包体——每个音效 wav 几百 KB，合成音 0 字节；
///  3) 同步——合成音能精确对齐 2.6s 动画的每个相位，且可随主题/参数微调。
///
/// M11 刺耳修复（用户真机反馈「通关音效有点刺耳」）：
/// 旧版把「层次」理解成「多路音源叠加」——2.2s 内 6 个 PlayerNode 同时发声，
/// 其中 bloom / chime / sparkle 都含 1–3kHz 纯正弦（人耳等响曲线最敏感区），
/// 且 bloom 与 chime 的 1046.5Hz、sparkle 的 1568Hz 完全同频 → 相位相长、音量突跳；
/// 起音包络 (1-exp(-p*60)) 在 1–2ms 内冲到峰值，纯正弦的阶跃起音直接产生 click；
/// 每个 node 直连 mainMixer 且无总线余量，5 路叠加把峰值抬到 0.475（单路的 2–3 倍），
/// 在 iPhone 小喇叭 + 高系统音量下极易触发硬件层面的失真与听觉疲劳。
/// 离线审计显示数字域并未越过 0dBFS，所以真正的元凶是「高频能量 + 瞬态 + 同频相长」，
/// 不是数字削波——因此修法不是简单调小音量（会变闷），而是重做频谱 + 包络 + 并发结构：
///  · 双峰合并进单个 bloom 长音（用高斯双峰包络，而不是两个音源叠加）；
///  · 高频下移、去掉 2350/3136Hz 尖峰泛音，和弦落在 392–784Hz 暖区；
///  · 逐 cue 一阶低通 + 14ms 余弦起音 / 35ms 收尾斜坡，削掉瞬态与齿感；
///  · mainMixer.outputVolume = 0.82，留约 1.7dB 总线余量。
///
/// M12 落子「清脆」与 M11「不刺耳」并不矛盾（重要边界，勿混为一谈）：
/// 通关音是 2.6s 持续、每局必现、不可跳过的仪式长音，2–4kHz 持续铺满才会刺耳；
/// 落子音是玩家主动触发、单次 0.30s 的即时反馈，高频只存在于起音后的几十毫秒，
/// 能量总量极低且有操作预期。Apple 的 sound design 正是这样区分的：
/// celebration/ambient 要 warm & sustained，feedback 要 crisp & brief。
/// 因此 place 单独走一条「亮而短」的通道：3ms 起音、6kHz 低通、三连敲击包络，
/// 其余 cue 的暖区策略完全不变。参考录屏只用于提取声学特征，不复制任何音频素材。
///
/// M14 错误 / 撤销反馈（用户真机反馈「点错后底部提示太重、且没有音效」）：
/// 参考的 `error.wav` 是 127Hz 纯低频双闷击，99% 能量在 223Hz 以下 ——
/// iPhone 小喇叭低频截止约 300–500Hz，实测 300Hz 高通后掉 12.3dB，真机上几乎听不见；
/// M9 已因「反馈完全听不到」被真机打回，不能重蹈覆辙。
/// 因此 .conflict 保留「双颗粒 / 短 / 不刺耳 / 下行」的性格，但把可闻基频抬到
/// 330→262Hz 并配 660Hz 泛音 + 1.18kHz 起音瞬态，2–4kHz 仍压在 ≤8%；
/// .undo 更轻更短。两者峰值与现有混音同量级，都复用同一条低通 / 斜坡链路。
/// 明确不加：滑动 / 单击标记音（高频、无代价、可逆，配音只会疲劳）、
/// 提示音（信息型 UI 不配音，PM 判断见 M14 报告）。
final class SoundEngine {
    static let shared = SoundEngine()

    /// M11：把「落子音开关」升格为「全局音效开关」——结算仪式音也必须能被关掉。
    /// 复用旧 UserDefaults key "sfx.place"：不新增控件、不丢用户已设偏好，
    /// 同时修掉「落子音能关、最吵的通关音反而不能关」的产品不一致。
    /// 保留旧名 placeSfxEnabled 作为兼容别名，避免改动历史调用点。
    static var sfxEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "sfx.place") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sfx.place") }
    }
    static var placeSfxEnabled: Bool { sfxEnabled }

    private let engine = AVAudioEngine()
    private let format: AVAudioFormat
    private var busses: [SoundCue: AVAudioPlayerNode] = [:]

    private init() {
        self.format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        configureSession()
        for cue in SoundCue.allCases {
            let node = AVAudioPlayerNode()
            node.volume = cue.volume
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            busses[cue] = node
        }
        // M11 总线余量：并发路数由 5 降到 2 后，叠加峰值本身已大幅下降，
        // master 只需轻收一档到 0.82（-1.7dB）——重点是「不刺」，不是「变没声」。
        // M9 曾因落子反馈完全听不见被真机打回，这里刻意保留足够可闻度。
        // 离线审计：峰值 0.18 / RMS 0.045，比旧版低 8–9dB，仍远低于 0dBFS。
        engine.mainMixerNode.outputVolume = 0.82
        try? engine.start()
    }

    private func configureSession() {
        let s = AVAudioSession.sharedInstance()
        // M9：.ambient 遵守 iPhone 侧边静音键，真机上多数人常开静音 → 听不到任何音效。
        // 改用 .playback + .mixWithOthers：静音键下仍有声，同时不打断用户正在听的音乐。
        // M11 取舍：结算仪式音属于「内容」而非「系统反馈」，理论上应遵守静音键；
        // iOS 无公开 API 检测静音键状态，二选一之下保 M9 的反馈可靠性，
        // 用「全局音效开关」+「整体轻一档」把刺耳风险交给用户和混音本身兜住。
        try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
    }

    /// 预热线：从后台返回 / 系统打断后会话可能失活，导致第一次 play() 静音。
    func warmUp() {
        let s = AVAudioSession.sharedInstance()
        if !s.isOtherAudioPlaying { try? s.setActive(true) }
        if !engine.isRunning { try? engine.start() }
    }

    /// 播放指定音效（可重复触发；节点会先 stop 再排程）
    func play(_ cue: SoundCue) {
        guard SoundEngine.sfxEnabled else { return }
        warmUp()
        guard let node = busses[cue] else { return }
        node.stop()
        let buffer = render(cue)
        node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if !engine.isRunning { try? engine.start() }
        node.play()
    }

    // MARK: - 合成：波形 → ADSR → 一阶低通 → 软限幅 → 边界斜坡
    private func render(_ cue: SoundCue) -> AVAudioPCMBuffer {
        let sr = format.sampleRate
        let n = Int(sr * cue.duration)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        buffer.frameLength = AVAudioFrameCount(n)
        let ch = buffer.floatChannelData![0]

        // 一阶低通系数：fc 由 cue 决定，高频尖峰（2350/3136Hz 之流）在合成阶段就被削掉，
        // 同时把阶跃起音的频谱扩散一起抹平，比事后挂 EQ 节点更省、更可控。
        let alpha = 1 - exp(-2 * Double.pi * cue.cutoff / sr)
        var lp = 0.0

        for i in 0..<n {
            let t = Double(i) / sr
            let p = Double(i) / Double(n)
            let raw = cue.wave(t: t, progress: p) * envelope(progress: p, cue: cue)
            lp += alpha * (raw - lp)
            // 软限幅：tanh 在 |x|<0.5 区间近似线性，只在异常叠加时温和压回，不产生硬钳方波
            let soft = tanh(lp)
            ch[i] = Float(soft * edge(progress: p, cue: cue))
        }
        return buffer
    }

    /// 常规 cue：14ms 起音 / 35ms 收尾，用 raised cosine（端点一阶导为 0）保证零 click。
    /// M12 例外：落子要「脆」，14ms 会把敲击的锐度磨成「软」，改为 3ms / 12ms——
    /// 仍是一阶导为 0 的斜坡（不会 click），但保留起音瞬态的高频颗粒。
    private func edge(progress p: Double, cue: SoundCue) -> Double {
        let atk: Double
        let rel: Double
        switch cue {
        case .place:           atk = 0.003; rel = 0.012
        case .conflict, .undo: atk = 0.005; rel = 0.018   // M14：比常规锐一点，但仍零 click
        default:               atk = 0.014; rel = 0.035
        }
        let a = min(1, p / (atk / cue.duration))
        let r = min(1, (1 - p) / (rel / cue.duration))
        return (0.5 - 0.5 * cos(.pi * a)) * (0.5 - 0.5 * cos(.pi * r))
    }

    private func envelope(progress p: Double, cue: SoundCue) -> Double {
        switch cue {
        case .gather:   // 渐强渐弱，配合荧光铺开
            return sin(.pi * p) * 0.62
        case .sparkle:  // 快速起音 + 指数衰减（闪光叮），起音已由 edge 统一柔化
            return (1 - exp(-p * 18)) * exp(-p * 5.0) * 0.85
        case .flutter:  // 振翅轻响：轻微颤动包络
            return sin(.pi * p) * (0.6 + 0.4 * sin(p * .pi * 12)) * 0.45
        case .dissolve: // 失败消散：渐弱下行
            return (1 - p) * (1 - p) * 0.7
        case .pad:      // 氛围音床：慢起慢落，全程铺底不抢戏
            let fadeIn = min(1, p / 0.18)
            let fadeOut = min(1, (1 - p) / 0.30)
            return fadeIn * fadeOut * 0.45
        case .bloom:
            // M11 双峰合并：原来用 bloom + chime 两个音源在 1.55s / 1.80s 叠加制造双峰，
            // 现在改为单个 1.5s 长音里的两条高斯包络——层次由包络提供，不靠音源堆叠。
            // 峰 1 ≈ 0.12（对齐粒子收成一点的爆闪），峰 2 ≈ 0.46（对齐化虫成形），
            // 波形也在这两点之间从 C 大和弦交叉淡入到 G 大和弦，听感是「落定」而非「叮叮叮」。
            let peak1 = exp(-pow((p - 0.12) / 0.15, 2))
            let peak2 = exp(-pow((p - 0.46) / 0.24, 2))
            return (peak1 * 0.82 + peak2 * 0.54) * min(1, (1 - p) / 0.20)
        case .place:
            // M12：每颗敲击自带 exp 衰减，这里只留一层极轻的整体收束。
            // 若沿用旧的 exp(-p*15) 会和敲击包络双重衰减，把清脆的尾巴吃掉。
            return 0.92 * (1 - exp(-p * 120))
        case .conflict, .undo:
            // M14：两颗敲击自带衰减，这里同样只做极轻的整体收束，避免吃掉瞬态
            return (cue == .conflict ? 0.90 : 0.88) * (1 - exp(-p * 120))
        }
    }
}

/// 各音效的频率轨迹与波形（M11：短、轻、暖，避开 2–4kHz 听觉敏感区）。
enum SoundCue: CaseIterable {
    case gather    // 漫天荧光铺开：低八度柔和上行
    case sparkle   // 汇聚闪光：单音轻叮（去 2350Hz 尖峰）
    case flutter   // 振翅：低幅颤音
    case dissolve  // 失败消散：下行渐弱
    case pad       // 氛围音床：全程低音量铺底
    case bloom     // M11 双峰长音：爆闪峰 + 化虫峰（原 bloom/chime 合并）
    case place     // M12 落子：0.30s 三连清脆敲击，默认开
    case conflict  // M14 错误落子：0.20s 中频双闷击（小喇叭可闻、不刺耳）
    case undo      // M14 撤销：0.14s 极短下行，确认回滚边界

    var duration: Double {
        switch self {
        case .gather: return 1.5
        case .sparkle: return 0.5
        case .flutter: return 0.5
        case .dissolve: return 1.3
        case .pad: return 2.9
        case .bloom: return 1.5
        case .place: return 0.30
        case .conflict: return 0.20
        case .undo: return 0.14
        }
    }

    var volume: Float {
        switch self {
        case .gather: return 0.22
        case .sparkle: return 0.20
        case .flutter: return 0.15
        case .dissolve: return 0.24
        case .pad: return 0.08
        case .bloom: return 0.34
        case .place: return 0.26
        case .conflict: return 0.28
        case .undo: return 0.24
        }
    }

    /// 一阶低通截止（Hz）。常规 cue 不让 2kHz 以上的锐利泛音直出；
    /// M12 例外：place 放宽到 6kHz，保住 3–4.4kHz 的短促泛音（清脆的来源），
    /// 但它的能量集中在起音后 100ms 内、总时长 0.30s，不会形成持续高频暴露。
    var cutoff: Double {
        switch self {
        case .gather: return 1100
        case .sparkle: return 1700
        case .flutter: return 620
        case .dissolve: return 1000
        case .pad: return 480
        case .bloom: return 1500
        case .place: return 6000
        case .conflict: return 2200
        case .undo: return 1800
        }
    }

    /// t=绝对秒，p=0→1 进度；返回 -1…1 的波形样本
    func wave(t: Double, progress p: Double) -> Double {
        let tau = 2 * Double.pi
        switch self {
        case .gather:
            // 196→392Hz（原 320→640）低八度上行，泛音压到 0.12
            let f = 196 + 196 * p
            return sin(tau * f * t) * 0.75 + sin(tau * f * 2 * t) * 0.12
        case .sparkle:
            // 原 1568 + 2350Hz 的高频叮 → 987.77Hz 单音 + 极轻五度泛音
            return sin(tau * 987.77 * t) * 0.62
                 + sin(tau * 1479.98 * t) * 0.12 * exp(-p * 10)
        case .flutter:
            return sin(tau * 180 * t) * (0.7 + 0.3 * sin(tau * 12 * t))
        case .dissolve:
            let f = 660 - 440 * p
            return sin(tau * f * t) * 0.75 + sin(tau * f * 1.5 * t) * 0.12
        case .pad:
            let breath = 0.85 + 0.15 * sin(tau * 0.4 * t)
            return (sin(tau * 110 * t) * 0.6
                  + sin(tau * 164.81 * t) * 0.35
                  + sin(tau * 220 * t) * 0.10) * breath
        case .bloom:
            // 双峰的和声色彩变化：C 大（523/659/784）→ G 大（392/494/587），
            // 全部落在小喇叭能还原、人耳不刺的 390–800Hz 暖区；
            // 原来 1046/1318/1568/3136Hz 的高八度堆叠已彻底移除。
            let mix = min(1, max(0, (p - 0.28) / 0.22))
            let first = sin(tau * 523.25 * t) * 0.42
                      + sin(tau * 659.25 * t) * 0.28
                      + sin(tau * 783.99 * t) * 0.20
            let second = sin(tau * 392.00 * t) * 0.40
                       + sin(tau * 493.88 * t) * 0.26
                       + sin(tau * 587.33 * t) * 0.20
            return first * (1 - mix) + second * mix
                 + sin(tau * 1046.5 * t) * 0.05 * exp(-p * 10)
        case .place:
            // M12 清脆敲击。参考录屏提取到的通用声学结构：
            // 明亮基频(1.2–1.5kHz) + 三次约 65ms 间隔的敲击 + 每颗几十毫秒快速衰减
            // + 少量非谐波泛音。这里是原创合成，不复制参考音频的任何样本或音色。
            // 产品化差异：基频 1480Hz、泛音只到 4.4kHz（不做 7–14kHz 的金属齿感，
            // 也避免与 M11「通关音不刺耳」冲突），三连压进 0.30s、间隔 62ms，
            // 适配一关 6–8 次的高频触发而不拖沓。
            func tick(_ dt: Double, _ gain: Double) -> Double {
                guard dt >= 0 else { return 0 }
                let decay = exp(-dt * 30)
                return gain * decay * (
                      sin(tau * 1480 * dt) * 0.70
                    + sin(tau * 2960 * dt) * 0.18
                    + sin(tau * 4400 * dt) * 0.08 * exp(-dt * 70)
                    + sin(tau * 3520 * dt) * 0.10 * exp(-dt * 55)
                )
            }
            return tick(t, 0.85) + tick(t - 0.062, 0.58) + tick(t - 0.124, 0.40)
        case .conflict:
            // M14：可闻性优先于「闷」。基频 330→262Hz 落在 iPhone 小喇叭能还原的区间，
            // 二倍泛音给出声音的形体，1.18kHz 只在起音十几毫秒内提供定位感。
            // 刻意不铺 2–4kHz，避免与 M11 通关音的刺耳问题同源。
            func thud(_ dt: Double, _ f: Double, _ gain: Double) -> Double {
                guard dt >= 0 else { return 0 }
                let decay = exp(-dt * 26)
                return gain * decay * (
                      sin(tau * f * dt) * 0.62
                    + sin(tau * f * 2 * dt) * 0.26
                    + sin(tau * 1180 * dt) * 0.12 * exp(-dt * 90)
                )
            }
            return thud(t, 330, 0.85) + thud(t - 0.062, 262, 0.58)
        case .undo:
            // 撤销：比错误更轻、更短的下行，确认「回滚了一步」的边界
            func blip(_ dt: Double, _ f: Double, _ gain: Double) -> Double {
                guard dt >= 0 else { return 0 }
                let decay = exp(-dt * 38)
                return gain * decay * (
                      sin(tau * f * dt) * 0.70
                    + sin(tau * f * 2 * dt) * 0.14
                )
            }
            return blip(t, 587, 0.85) + blip(t - 0.050, 440, 0.55)
        }
    }
}
