import SwiftUI

@main
struct FireflyGroveApp: App {
    /// 深链：glimmerwood://level/N 进入指定关；glimmerwood://daily 进入每日题。
    /// 供主屏小组件/分享卡跳转与调试使用（对应方案 5.3 深链设计）。
    @Environment(\.openURL) private var openURL

    init() {
        // M10：主题必须在 ThemeStore / ContentView 创建之前落盘，
        // 否则 preferredColorScheme 会读到上一次的旧主题，系统控件仍是深色。
        #if DEBUG
        if let t = ProcessInfo.processInfo.environment["FF_DEBUG_THEME"] {
            UserDefaults.standard.set(t, forKey: "theme.mode")
        }
        // M15 自动化回归通道：主机直接写 App 容器里的 Documents/ff_debug_autorun.txt，
        // 内容形如 "mistakeHold/30"，冷启动即触发对应场景，写完即删避免重复。
        // 为什么不用别的通道：
        //  · SIMCTL_CHILD_* 环境变量转发在本机 iOS 26 模拟器实测整体失效；
        //  · simctl openurl 自定义 scheme 首次会弹系统「在…中打开?」确认框，挡住截图；
        //  · simctl spawn defaults write 写的是模拟器用户域，与 App 容器偏好不是同一域。
        // 文件桥走 App 自己的 Documents，App.init() 每次冷启动必跑，也不受 scene 恢复影响。
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let url = docs.appendingPathComponent("ff_debug_autorun.txt")
            let raw = (try? String(contentsOf: url, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !raw.isEmpty {
                try? FileManager.default.removeItem(at: url)
                let parts = raw.split(separator: "/").map(String.init)
                let scenario = parts.first ?? "mistake"
                let level = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
                // 第三段可指定主题，用于双主题回归
                if parts.count > 2, parts[2] == "twilight" {
                    UserDefaults.standard.set("twilight", forKey: "theme.mode")
                } else if parts.count > 2, parts[2] == "night" {
                    UserDefaults.standard.set("night", forKey: "theme.mode")
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if scenario == "lab" {
                        UserDefaults.standard.set(true, forKey: "ff_debug_open_lab")
                    } else {
                        DebugLab.handle("debug/\(scenario)/\(level)")
                    }
                }
            }
        }
        #endif

        // 商店截图专用通道（仅 SWIFT_ACTIVE_COMPILATION_CONDITIONS=FF_SHOT 时编译）。
        // 复用上面的文件桥：主机写 Documents/ff_shot_screen.txt，冷启动后直接发深链通知，
        // 绕开 simctl openurl 首次必弹的「在…中打开?」系统确认框。
        // 正式 Archive 不带 FF_SHOT，此段代码完全不进上架包。
        #if FF_SHOT
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let url = docs.appendingPathComponent("ff_shot_screen.txt")
            let raw = (try? String(contentsOf: url, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !raw.isEmpty {
                try? FileManager.default.removeItem(at: url)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    switch raw {
                    case "game":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "level:0")
                    case "daily":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "daily")
                    // M46 验证钩子：切到「每晚」Tab / 打开设置 sheet，便于 iPad 截图走查。
                    case "dailytab":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "tab:1")
                    case "settings":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "settings")
                    case "overview":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "overview")
                    // M47 验证钩子：直达区域页 / 地标页，走查长文案在放大字号下是否截断。
                    case "region":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "region")
                    case "landmark":
                        NotificationCenter.default.post(name: DeepLink.notification, object: "landmark")
                    default: break
                    }
                }
            }

            // M40/M41 引导页截图钩子：写 ff_guide_step.txt（0...4）即可强制显示引导并跳到该步；
            // 4 = 第 4 步的「两步已完成」态，用于验证主按钮亮起后的配色。
            // 只在 FF_SHOT 截图构建里编译；正式包完全没有这段。
            let guideURL = docs.appendingPathComponent("ff_guide_step.txt")
            let rawStep = (try? String(contentsOf: guideURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let n = Int(rawStep) {
                try? FileManager.default.removeItem(at: guideURL)
                UserDefaults.standard.set(false, forKey: "ff_has_seen_rules")
                UserDefaults.standard.set(min(max(n, 0), 4), forKey: "ff_guide_shot_step")
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { url in
                    DeepLink.handle(url)
                }
                .onAppear {
                    // DEBUG：simctl launch 传 FF_DEBUG_LEVEL=N 可直接进入关卡，便于自动化截图验证
                    #if DEBUG
                    if let s = ProcessInfo.processInfo.environment["FF_DEBUG_LEVEL"],
                       let idx = Int(s) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NotificationCenter.default.post(
                                name: DeepLink.notification, object: "level:\(idx)")
                        }
                    }
                    if ProcessInfo.processInfo.environment["FF_DEBUG_DAILY"] == "1" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NotificationCenter.default.post(name: DeepLink.notification, object: "daily")
                        }
                    }
                    #endif
                }
        }
    }
}

enum DeepLink {
    static let notification = Notification.Name("glimmerwood_deeplink")
    static func handle(_ url: URL) {
        let parts = url.absoluteString.replacingOccurrences(of: "glimmerwood://", with: "")
        // M15：调试深链整块只在 DEBUG 编译，Release 连字符串比较都不留。
        #if DEBUG
        if parts == "debuglab" {
            NotificationCenter.default.post(name: notification, object: "debuglab")
            return
        }
        if parts.hasPrefix("debug/") {
            Task { @MainActor in DebugLab.handle(parts) }
            return
        }
        // M18：直达地图导航（验证三级导航用），形如 glimmerwood://map/0/0 = 区域0的地标0
        if parts.hasPrefix("map/") {
            let dest = parts.replacingOccurrences(of: "map/", with: "")  // 形如 "0/0"
            NotificationCenter.default.post(name: .ffMapNavigate, object: dest)
            return
        }
        // M19：剪影画廊，一次走查 20 幅地标剪影 × 双态。
        // gallery/twilight 先把主题切到浅底薄暮，验证暖金描边在浅底上的可辨识度。
        if parts == "gallery" || parts == "gallery/twilight" {
            if parts == "gallery/twilight" {
                UserDefaults.standard.set("twilight", forKey: "theme.mode")
            }
            NotificationCenter.default.post(name: .ffOpenGallery, object: nil)
            return
        }
        // M62：close 是场景实验室「连续跑同一关」的棋盘重建钩子（M15/M16-D），纯调试用途。
        // 此前裸在 Release 的 else-if 链尾，等于给正式包留了一个外部可触发的
        // glimmerwood://close 入口。收进 DEBUG；ContentView 的 onReceive 同步收口，两边配套。
        if parts == "close" {
            NotificationCenter.default.post(name: notification, object: "close")
            return
        }
        #endif
        if parts.hasPrefix("level/"), let idx = Int(parts.replacingOccurrences(of: "level/", with: "")) {
            NotificationCenter.default.post(name: notification, object: "level:\(idx)")
        } else if parts == "daily" {
            NotificationCenter.default.post(name: notification, object: "daily")
        }
    }
}
