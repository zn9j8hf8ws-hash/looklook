import AppKit

/// 录屏前的区域选择：整屏压暗，拖出矩形，回车开始、Esc 取消。
///
/// 只负责选区域，不参与录制；选区用 quartz 全局坐标交给 `RecordingController`。
final class RecordRegionPicker {

    var onConfirm: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var windows: [NSWindow] = []
    private var views: [RecordRegionView] = []
    private var selection: CGRect?
    private var keyMonitor: Any?

    func begin() {
        selection = nil
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false, screen: screen)
            window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.ignoresMouseEvents = false
            window.hasShadow = false

            let view = RecordRegionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onSelect = { [weak self] rect in
                guard let self else { return }
                self.selection = rect
                for item in self.views { item.selection = rect }
            }
            view.onConfirm = { [weak self] in self?.confirm() }
            view.onCancel = { [weak self] in self?.cancel() }
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
            views.append(view)
        }
        windows.first?.makeKey()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch event.keyCode {
            case 53:
                self.cancel()
                return nil
            case 36, 76:
                self.confirm()
                return nil
            default:
                return event
            }
        }
    }

    private func confirm() {
        guard let selection, selection.width > 10, selection.height > 10 else { NSSound.beep(); return }
        finish()
        onConfirm?(selection)
    }

    private func cancel() {
        finish()
        onCancel?()
    }

    private func finish() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
    }
}

private final class RecordRegionView: NSView {

    var onSelect: ((CGRect) -> Void)?
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?
    var selection: CGRect? { didSet { needsDisplay = true } }

    private var anchor: CGPoint?
    private var dragRect: CGRect?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()

        // 全局坐标里的选区换成这块屏幕内的矩形
        if let selection, let window {
            let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? window.frame.height)
            let appKit = geometry.appKitRect(fromQuartz: selection)
            let local = CGRect(x: appKit.minX - window.frame.minX,
                               y: appKit.minY - window.frame.minY,
                               width: appKit.width, height: appKit.height)
            NSColor.clear.setFill()
            local.fill(using: .copy)
            NSColor.systemRed.setStroke()
            let border = NSBezierPath(rect: local)
            border.lineWidth = 1.5
            border.stroke()

            let hint = "回车开始录制 · 拖动重选 · Esc 取消" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.white,
            ]
            let size = hint.size(withAttributes: attributes)
            let box = CGRect(x: local.minX, y: max(bounds.minY + 8, local.minY - size.height - 10),
                             width: size.width + 16, height: size.height + 8)
            NSColor.black.withAlphaComponent(0.7).setFill()
            NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
            hint.draw(at: CGPoint(x: box.minX + 8, y: box.minY + 4), withAttributes: attributes)
        }
    }

    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        dragRect = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        dragRect = CGRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                          width: abs(point.x - anchor.x), height: abs(point.y - anchor.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let dragRect, let window, dragRect.width > 10, dragRect.height > 10 else {
            self.dragRect = nil
            needsDisplay = true
            return
        }
        // 窗口内坐标 → AppKit 全局 → quartz 全局（只走 ScreenGeometry）
        let appKitRect = CGRect(x: window.frame.minX + dragRect.minX,
                                y: window.frame.minY + dragRect.minY,
                                width: dragRect.width, height: dragRect.height)
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? window.frame.height)
        let quartz = geometry.quartzRect(fromAppKit: appKitRect)
        self.dragRect = nil
        onSelect?(quartz)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onCancel?()
        case 36, 76: onConfirm?()
        default: break
        }
    }
}
