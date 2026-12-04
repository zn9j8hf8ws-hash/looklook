import AppKit

/// 双色发丝边：外侧压深、内侧提亮。工具条与样式面板共用（D-092）。
///
/// 单一颜色的 1px 边在饱和底色上必然有一侧失守（黑边压红底只有 2.4:1，白边压白底为 0），
/// 双环让任意底色至少有一侧过 3:1。
final class HairlineBorder: NSView {

    private let radius: CGFloat

    init(cornerRadius: CGFloat) {
        self.radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let outer = bounds.insetBy(dx: 0.5, dy: 0.5)
        let inner = bounds.insetBy(dx: 1.5, dy: 1.5)

        NSColor.black.withAlphaComponent(0.38).setStroke()
        let outerPath = NSBezierPath(roundedRect: outer, xRadius: radius - 0.5, yRadius: radius - 0.5)
        outerPath.lineWidth = 1
        outerPath.stroke()

        NSColor.white.withAlphaComponent(0.30).setStroke()
        let innerPath = NSBezierPath(roundedRect: inner, xRadius: radius - 1.5, yRadius: radius - 1.5)
        innerPath.lineWidth = 1
        innerPath.stroke()
    }
}
