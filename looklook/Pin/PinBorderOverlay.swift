import AppKit

/// 钉图外框：钉图窗口本身没边框，压在浅色页面上边缘会糊掉。
///
/// 用一深一浅两条 1px 线描边，任何底色上都能看出边界；不吃点击，拖动/缩放照常穿透。
final class PinBorderOverlay: NSView {

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 2
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: radius, yRadius: radius)
        NSColor.black.withAlphaComponent(0.28).setStroke()
        outer.lineWidth = 1
        outer.stroke()

        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                                 xRadius: radius, yRadius: radius)
        NSColor.white.withAlphaComponent(0.26).setStroke()
        inner.lineWidth = 1
        inner.stroke()
    }
}
