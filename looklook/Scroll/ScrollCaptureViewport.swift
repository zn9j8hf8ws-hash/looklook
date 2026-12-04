import AppKit

/// 长截图进行中的范围框：只画边框，不遮挡、不拦截事件。
///
/// 采集用的 `SCContentFilter` 排除了本应用，所以这个框不会出现在拼出来的长图里。
/// 鼠标事件一律穿透（`ignoresMouseEvents`），否则在选区内滚不动页面。
@MainActor
final class ScrollCaptureViewport: NSPanel {

    private let borderView: BorderView

    init(region: CGRect) {
        borderView = BorderView(frame: CGRect(origin: .zero, size: region.size))
        super.init(contentRect: region,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // 比提示条低一级，保证提示条压在上面
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = borderView
    }

    /// 尺寸标签跟随缩放倍率显示点尺寸（与选区尺寸提示同一口径）
    func updateSize(pointSize: CGSize) {
        borderView.pointSize = pointSize
        borderView.needsDisplay = true
    }

    private final class BorderView: NSView {

        var pointSize: CGSize

        override init(frame: NSRect) {
            pointSize = frame.size
            super.init(frame: frame)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var isOpaque: Bool { false }

        override func draw(_ dirtyRect: NSRect) {
            let bounds = self.bounds

            // 白圈 + 蓝线：浅色页面上白圈看不见、蓝线看得见；深色页面反过来，两边都不丢
            let lineInset = Theme.selectionBorderWidth / 2 + 1
            let ring = NSBezierPath(rect: bounds.insetBy(dx: lineInset, dy: lineInset))
            ring.lineWidth = Theme.selectionBorderWidth
            NSColor.white.withAlphaComponent(0.95).setStroke()
            ring.lineWidth = Theme.selectionBorderWidth + 3
            ring.stroke()
            Theme.selectionBlue.setStroke()
            ring.lineWidth = Theme.selectionBorderWidth
            ring.stroke()

            // 四角短角标：细线在花页面上容易被吃掉，角标能一眼认出「截的是这一块」
            let arm: CGFloat = min(26, min(bounds.width, bounds.height) * 0.18)
            let corners = NSBezierPath()
            for (x, y, dx, dy) in [(bounds.minX + 2, bounds.minY + 2, 1.0, 1.0),
                                   (bounds.maxX - 2, bounds.minY + 2, -1.0, 1.0),
                                   (bounds.minX + 2, bounds.maxY - 2, 1.0, -1.0),
                                   (bounds.maxX - 2, bounds.maxY - 2, -1.0, -1.0)] {
                corners.move(to: CGPoint(x: x + arm * dx, y: y))
                corners.line(to: CGPoint(x: x, y: y))
                corners.line(to: CGPoint(x: x, y: y + arm * dy))
            }
            corners.lineWidth = 4
            NSColor.white.withAlphaComponent(0.95).setStroke()
            corners.stroke()
            corners.lineWidth = 2.5
            Theme.selectionBlue.setStroke()
            corners.stroke()

            // 左上角「长截图范围」标签
            let badgeText = "长截图范围"
            let badgeAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let badgeSize = (badgeText as NSString).size(withAttributes: badgeAttributes)
            let badge = CGRect(x: bounds.minX + 6,
                               y: bounds.maxY - badgeSize.height - 12,
                               width: badgeSize.width + 12,
                               height: badgeSize.height + 6)
            Theme.selectionBlue.setFill()
            NSBezierPath(roundedRect: badge, xRadius: 4, yRadius: 4).fill()
            (badgeText as NSString).draw(at: CGPoint(x: badge.minX + 6, y: badge.minY + 3),
                                         withAttributes: badgeAttributes)

            // 右下角尺寸标签
            let text = "\(Int(pointSize.width.rounded())) × \(Int(pointSize.height.rounded()))"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = (text as NSString).size(withAttributes: attributes)
            let padding = CGSize(width: 6, height: 3)
            let label = CGRect(x: bounds.maxX - size.width - padding.width * 2 - 6,
                               y: bounds.minY + 6,
                               width: size.width + padding.width * 2,
                               height: size.height + padding.height * 2)
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(roundedRect: label, xRadius: 4, yRadius: 4).fill()
            (text as NSString).draw(at: CGPoint(x: label.minX + padding.width,
                                                y: label.minY + padding.height),
                                    withAttributes: attributes)
        }
    }
}
