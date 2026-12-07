import AppKit

/// 外观设置落到进程上：主题、减弱透明、减弱动态效果、强调色。
///
/// 单独一个入口，是因为这四项要在启动时和每次设置变更后都重新算一遍，
/// 而且截图浮层、设置窗、状态栏图标都读同一份结果，不能各自去猜。
enum AppearanceRuntime {

    /// 当前是否「减弱透明」生效（设置 + 系统辅助功能一起判）
    static var isReduceTransparencyOn: Bool {
        switch SettingsStore.shared.settings.appearance.effectiveReduceTransparency {
        case "always": return true
        case "never": return false
        default: return NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
    }

    static var isReduceMotionOn: Bool {
        switch SettingsStore.shared.settings.appearance.effectiveReduceMotion {
        case "always": return true
        case "never": return false
        default: return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    static var followsSystemAccent: Bool {
        SettingsStore.shared.settings.appearance.followSystemAccent
    }

    /// 减弱透明时压在毛玻璃上的那层底色：保留模糊，只加约 30% 的实底，
    /// 不是系统那种直接换成不透明灰块——用户要「还看得出玻璃」。
    static var veilAlpha: Double { isReduceTransparencyOn ? 0.30 : 0 }

    /// 主题写进 NSApp.appearance；system 用 nil，交给系统
    static func apply(_ settings: AppSettings = SettingsStore.shared.settings) {
        switch settings.appearance.effectiveTheme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
