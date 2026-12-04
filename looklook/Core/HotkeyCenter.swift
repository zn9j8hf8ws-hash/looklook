import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// 唯一默认启用的全局快捷键（基线 §10.5：⌥A）。
    static let capture = Self("looklook.capture", default: Shortcut(.a, modifiers: [.option]))
}

/// 全局快捷键注册。使用 KeyboardShortcuts（MIT）。
/// 已知限制：该库不暴露 Carbon 注册失败回调，冲突时只会「按下无响应」；
/// 需要在 P8 增加自检（记录 lastTriggered 时间并在设置页提示）。
@MainActor
final class HotkeyCenter {

    static let shared = HotkeyCenter()

    private var handler: (@MainActor () -> Void)?
    private var started = false

    func start(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        guard !started else { return }
        started = true
        KeyboardShortcuts.onKeyUp(for: .capture) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                Log.hotkey.debug("capture hotkey triggered")
                self.handler?()
            }
        }
        let shortcut = KeyboardShortcuts.getShortcut(for: .capture)
        Log.hotkey.info("hotkey registered: \(shortcut?.description ?? "none", privacy: .public)")
    }
}
