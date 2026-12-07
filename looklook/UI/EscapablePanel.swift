import AppKit

/// 带「Esc = 取消/关闭」的浮层面板。
///
/// 贴屏浮层多是 `NSPanel`，键盘事件只在成为 key window 时才进得来；这里统一在窗口层接一次 Esc，
/// 控件先响应者链没处理时会落到窗口，就不会出现"Esc 点了没反应"。
final class EscapablePanel: NSPanel {

    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let onEscape {
            onEscape()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
