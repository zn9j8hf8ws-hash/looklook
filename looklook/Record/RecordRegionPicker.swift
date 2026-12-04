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

    var selection: CGRect? { didSet { updateChrome() } }

    private var anchor: CGPoint?
    private var dragRect: CGRect?

    private let dimLayer = CALayer()
    private let maskLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let hintLayer = CATextLayer()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 用 CALayer 拼装：压暗是「全屏黑 + 挖洞的 mask」，拖动时只改路径，
    /// 不再每帧把整块屏（4K 下 1100 万像素）重新光栅化——之前那样拖起来明显发黏。
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        dimLayer.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        dimLayer.frame = bounds
        dimLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        dimLayer.mask = maskLayer
        layer?.addSublayer(dimLayer)

        maskLayer.fillRule = .evenOdd
        maskLayer.fillColor = NSColor.white.cgColor
        maskLayer.path = CGPath(rect: bounds, transform: nil)

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.strokeColor = NSColor.systemRed.cgColor
        borderLayer.lineWidth = 1.5
        borderLayer.isHidden = true
        layer?.addSublayer(borderLayer)

        hintLayer.string = "回车开始录制 · 拖动重选 · Esc 取消"
        hintLayer.fontSize = 12
        hintLayer.font = NSFont.systemFont(ofSize: 12)
        hintLayer.foregroundColor = NSColor.white.cgColor
        hintLayer.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        hintLayer.cornerRadius = 6
        hintLayer.alignmentMode = .center
        hintLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        hintLayer.isHidden = true
        layer?.addSublayer(hintLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 选区在这块屏幕内的矩形（AppKit 坐标，原点在窗口左下）
    private func localSelection() -> CGRect? {
        guard let selection, let window else { return nil }
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? window.frame.height)
        let appKit = geometry.appKitRect(fromQuartz: selection)
        return CGRect(x: appKit.minX - window.frame.minX,
                      y: appKit.minY - window.frame.minY,
                      width: appKit.width, height: appKit.height)
    }

    private func updateChrome() {
        guard let local = localSelection(), local.width > 0, local.height > 0 else {
            maskLayer.path = CGPath(rect: bounds, transform: nil)
            borderLayer.isHidden = true
            hintLayer.isHidden = true
            return
        }

        let mask = CGMutablePath()
        mask.addRect(bounds)
        mask.addRect(local)
        maskLayer.path = mask

        borderLayer.path = CGPath(rect: local, transform: nil)
        borderLayer.isHidden = false

        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
        let textSize = ((hintLayer.string as? String) ?? "").size(withAttributes: attributes)
        let hintHeight: CGFloat = 22
        let hintWidth = textSize.width + 16
        var hintY = local.minY - hintHeight - 8
        if hintY < bounds.minY + 8 { hintY = local.maxY + 8 }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hintLayer.frame = CGRect(x: local.minX, y: hintY, width: hintWidth, height: hintHeight)
        CATransaction.commit()
        hintLayer.isHidden = false
    }

    override func layout() {
        super.layout()
        dimLayer.frame = bounds
        updateChrome()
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

        // 拖动过程中即时反馈：直接改 mask 路径，不等 mouseUp
        let preview = CGMutablePath()
        preview.addRect(bounds)
        preview.addRect(dragRect ?? .zero)
        maskLayer.path = preview
        borderLayer.path = CGPath(rect: dragRect ?? .zero, transform: nil)
        borderLayer.isHidden = false
        hintLayer.isHidden = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let dragRect, let window, dragRect.width > 10, dragRect.height > 10 else {
            self.dragRect = nil
            updateChrome()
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
