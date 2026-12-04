import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// 唯一默认启用的全局快捷键：⌥L（用户 2026-12-04 指定，替换基线默认的 ⌥A）。
    static let capture = Self("looklook.capture", default: Shortcut(.l, modifiers: [.option]))

    /// 录制/停止一键切换：⌥R。录制中按下即停止（录制中有全局停止键的需求）。
    static let record = Self("looklook.record", default: Shortcut(.r, modifiers: [.option]))
}

/// 全局快捷键注册。使用 KeyboardShortcuts（MIT）。
/// 已知限制：该库不暴露 Carbon 注册失败回调，冲突时只会「按下无响应」；
/// 需要在 P8 增加自检（记录 lastTriggered 时间并在设置页提示）。
@MainActor
final class HotkeyCenter {

    static let shared = HotkeyCenter()

    private var handler: (@MainActor () -> Void)?
    private var recordHandler: (@MainActor () -> Void)?
    private var started = false
    /// 上一次截图快捷键真正被按下的时间：系统不回报注册失败，只能靠这个判断"键通不通"
    private(set) var lastCaptureAt: Date?

    func start(handler: @escaping @MainActor () -> Void) {
        start(capture: handler, record: nil)
    }

    func start(capture: @escaping @MainActor () -> Void, record: (@MainActor () -> Void)?) {
        self.handler = capture
        self.recordHandler = record
        guard !started else { return }
        started = true
        Self.migrateLegacyShortcutIfNeeded()
        KeyboardShortcuts.onKeyUp(for: .capture) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                Log.hotkey.debug("capture hotkey triggered")
                self.lastCaptureAt = Date()
                self.handler?()
            }
        }
        KeyboardShortcuts.onKeyUp(for: .record) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                Log.hotkey.debug("record hotkey triggered")
                self.recordHandler?()
            }
        }
        let shortcut = KeyboardShortcuts.getShortcut(for: .capture)
        let recordShortcut = KeyboardShortcuts.getShortcut(for: .record)
        Log.hotkey.info("hotkey registered: \(shortcut?.description ?? "none", privacy: .public) record=\(recordShortcut?.description ?? "none", privacy: .public)")
    }

    /// 一次性迁移：老构建把默认值 ⌥A 写进了 UserDefaults，仅改 `default:` 不会生效。
    /// 迁移标记保证之后用户在设置里自定义的快捷键不会被覆盖。
    private static let migrationKey = "looklook.shortcutMigratedToOptionL"

    static func migrateLegacyShortcutIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return }
        KeyboardShortcuts.setShortcut(KeyboardShortcuts.Shortcut(.l, modifiers: [.option]), for: .capture)
        UserDefaults.standard.set(true, forKey: migrationKey)
        Log.hotkey.info("shortcut migrated to option+L")
    }
}
