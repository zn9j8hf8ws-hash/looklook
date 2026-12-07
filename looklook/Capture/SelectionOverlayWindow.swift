import AppKit

final class SelectionOverlayWindow: NSWindow {

    init(frame: NSRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = CaptureLayer.level(offset: 0)
        // 整屏内容由覆盖层自己画满，设成不透明可消除拖动时的闪烁
        isOpaque = true
        backgroundColor = .black
        // .fullScreenAuxiliary 让覆盖层能出现在全屏 App 之上，实际表现需真机验证（基线 §3.6）
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        // 首响应者缺失（还没点过鼠标、或刚结束文字编辑）时窗口自己兜一层，别把 Esc 吞掉
        if firstResponder == nil, let view = contentView {
            view.keyDown(with: event)
            return
        }
        super.keyDown(with: event)
    }
    override var canBecomeMain: Bool { false }
}
