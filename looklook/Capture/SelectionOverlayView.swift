import AppKit

/// 单块显示器上的冻结画面 + 选区绘制。事件一律换算成 quartz 全局点后交给 CaptureSession。
final class SelectionOverlayView: NSView {

    weak var session: CaptureSession?
    private let captured: CapturedDisplay
    private var trackingAreaRef: NSTrackingArea?

    init(frame: NSRect, captured: CapturedDisplay, session: CaptureSession) {
        self.captured = captured
        self.session = session
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let session, let context = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSImage(cgImage: captured.image, size: bounds.size).draw(in: bounds)

        let dim = CGFloat(session.dimOpacity)
        if session.dimEnabled {
            if let selection = session.selection {
                let local = localRect(selection)
                let mask = NSBezierPath(rect: bounds)
                mask.append(NSBezierPath(rect: local))
                mask.windingRule = .evenOdd
                NSColor.black.withAlphaComponent(dim).setFill()
                mask.fill()
            } else {
                NSColor.black.withAlphaComponent(dim).setFill()
                bounds.fill()
            }
        }

        if let hover = session.hoverWindow, session.selection == nil || !session.isDragging {
            let local = localRect(hover)
            NSColor.systemBlue.withAlphaComponent(0.10).setFill()
            local.fill()
            NSColor.systemBlue.withAlphaComponent(0.9).setStroke()
            let border = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            border.stroke()
        }

        guard let selection = session.selection else { return }
        let local = localRect(selection)
        guard !local.isEmpty else { return }

        // 选区边框：白线保证在任何底色上都可见
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        if session.showAnchors {
            drawAnchors(in: local, context: context)
        }

        if session.showSizeHint {
            drawSizeHint(for: selection, near: local)
        }
    }

    private func drawAnchors(in rect: CGRect, context: CGContext) {
        let size: CGFloat = 6
        let points: [CGPoint] = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)
        ]
        for point in points {
            let handle = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
            NSColor.white.setFill()
            handle.fill()
            NSColor.black.withAlphaComponent(0.45).setStroke()
            let path = NSBezierPath(rect: handle)
            path.lineWidth = 0.5
            path.stroke()
        }
    }

    private func drawSizeHint(for selection: CGRect, near local: CGRect) {
        let text = "\(Int(selection.width.rounded())) × \(Int(selection.height.rounded()))"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        var origin = CGPoint(x: local.minX, y: local.maxY + 6)
        if origin.y + textSize.height > bounds.maxY {
            origin.y = local.maxY - textSize.height - 6
        }
        if origin.y < bounds.minY {
            origin.y = local.minY + 6
        }
        let box = CGRect(x: origin.x, y: origin.y, width: textSize.width + 10, height: textSize.height + 4)
        let bg = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.65).setFill()
        bg.fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2), withAttributes: attributes)
    }

    /// quartz 全局矩形 → 本视图局部坐标（AppKit，y 向上）
    private func localRect(_ quartz: CGRect) -> CGRect {
        guard let session, let window else { return .zero }
        let global = session.geometry.appKitRect(fromQuartz: quartz)
        return CGRect(x: global.minX - window.frame.minX,
                      y: global.minY - window.frame.minY,
                      width: global.width,
                      height: global.height)
    }

    // MARK: - 事件

    private func currentQuartzPoint() -> CGPoint {
        guard let session else { return .zero }
        return session.geometry.quartzPoint(fromAppKit: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        session?.handleMouseDown(at: currentQuartzPoint(), clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        session?.handleMouseDragged(to: currentQuartzPoint())
    }

    override func mouseUp(with event: NSEvent) {
        session?.handleMouseUp(at: currentQuartzPoint())
    }

    override func mouseMoved(with event: NSEvent) {
        session?.handleMouseMoved(at: currentQuartzPoint())
    }

    override func keyDown(with event: NSEvent) {
        guard let session, session.handleKeyDown(event) else {
            super.keyDown(with: event)
            return
        }
    }
}
