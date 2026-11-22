import Foundation

/// 广告服务协议（M2 用 Mock，M3 接 AdMob 真位）。
/// 遵循"主动增强"原则：只有玩家主动选择才调用，不做失败胁迫。
protocol AdService {
    /// 播放激励视频，完成回调。返回是否观看完成。
    func playRewarded(completion: @escaping (Bool) -> Void)
}

/// Demo 阶段的 Mock：模拟 1.2 秒广告时长，永远返回观看完成。
final class MockAdService: AdService {
    func playRewarded(completion: @escaping (Bool) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            completion(true)
        }
    }
}
