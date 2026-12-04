import AppKit
import CoreGraphics

/// 权限按需申请，启动不批量弹窗（基线 §11.1）。
enum PermissionManager {

    static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 首次触发截图时调用。系统只在尚未授权时弹一次。
    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        return CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        NSWorkspace.shared.open(url)
    }

    /// 权限被拒时的可复现提示。
    static func presentScreenRecordingAlert() {
        let alert = NSAlert()
        alert.messageText = "需要屏幕录制权限"
        alert.informativeText = "looklook 需要「屏幕录制」权限才能截图。请在系统设置中勾选 looklook，然后重新尝试。\n\n若列表中找不到 looklook，点「打开系统设置」后使用左下角「+」添加应用。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openScreenRecordingSettings()
        }
    }
}
