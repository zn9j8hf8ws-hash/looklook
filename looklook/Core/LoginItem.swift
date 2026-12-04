import AppKit
import ServiceManagement

/// 开机启动：走 macOS 13+ 的 `SMAppService.mainApp`，不再往 LaunchAgents 写 plist。
/// 未签名的开发构建注册通常会失败，这里如实返回失败原因，由设置页提示，不静默假装成功。
enum LoginItem {

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "已开启"
        case .notRegistered: return "未开启"
        case .requiresApproval: return "等待系统批准（系统设置 → 通用 → 登录项）"
        case .notFound: return "未找到应用（先把它拖进「应用程序」）"
        @unknown default: return "未知状态"
        }
    }

    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
            Log.settings.info("login item set: \\(enabled, privacy: .public) status=\\(statusText, privacy: .public)")
            return nil
        } catch {
            Log.settings.error("login item failed: \\(String(describing: error), privacy: .public)")
            return error.localizedDescription
        }
    }
}
