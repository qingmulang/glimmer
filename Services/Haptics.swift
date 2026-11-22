import UIKit

/// 触感反馈封装。
///
/// M9 真机修复（用户反馈「识别出一只萤火虫，没有震动」）根因：
/// 旧实现每次在函数内 `let generator = UIImpactFeedbackGenerator(style: .soft)`，
/// `prepare()` 之后立刻 `impactOccurred()` —— Taptic Engine 来不及预热，.soft 又本就极弱，
/// 0.09s 后新建的第二记几乎必然丢失，所以真机上等于没有反馈。
/// 修法：generator 静态持有 + 进入游戏页就 prepare + 强度提到 .medium/.rigid，
/// 并用「时间差」保留「落定 → 合翅」的双层节奏。
enum Haptics {
    /// 全局触感开关（M17）：与音效开关对称，让玩家在设置页统一控制反馈强度。
    /// 用独立 key，不改音效开关语义；关掉后所有震动入口静默，开回来立即生效。
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "haptics.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "haptics.enabled") }
    }

    // UIKit feedback generator 是 Sendable，静态持有即可安全复用。
    // 静态的意义在于让 Taptic Engine 有足够预热时间——局部变量每次新建，真机上 .soft 几乎无感。
    private static let landing = UIImpactFeedbackGenerator(style: .medium)
    private static let wingClose = UIImpactFeedbackGenerator(style: .rigid)
    private static let notifier = UINotificationFeedbackGenerator()
    private static let selector = UISelectionFeedbackGenerator()

    /// 进入游戏页时预热（prepare 后约 100ms 才进入最佳响应状态）
    static func prepare() {
        guard enabled else { return }
        landing.prepare()
        wingClose.prepare()
        notifier.prepare()
        selector.prepare()
    }

    /// 放置成功：「落定 + 合翅」双层节奏，主击清晰但不生硬
    static func place() {
        guard enabled else { return }
        landing.impactOccurred(intensity: 0.90)
        landing.prepare()   // 为下一次落子预热
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            guard enabled else { return }
            wingClose.impactOccurred(intensity: 0.60)
            wingClose.prepare()
        }
    }

    /// 放错冲突：重警告
    static func conflict() {
        guard enabled else { return }
        notifier.notificationOccurred(.error)
        notifier.prepare()
    }

    /// 通关：成功（只在真正通关时调用，失败不要播成功触感）
    static func success() {
        guard enabled else { return }
        notifier.notificationOccurred(.success)
        notifier.prepare()
    }

    /// 轻选择：地图节点 / 一笔滑动标记完成
    static func tick() {
        guard enabled else { return }
        selector.selectionChanged()
        selector.prepare()
    }
}
