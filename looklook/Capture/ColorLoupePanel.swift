import AppKit

/// 取色放大镜：8× 最近邻放大的像素块 + 网格 + 中心像素描边 + HEX/RGB 读数。
/// 只负责显示，取色与写剪贴板都在 CaptureSession。
final class ColorLoupePanel: NSPanel {

    static let magnification = 8
    static let patchSide = 15          // 奇数：中心像素正好在正中
    private static let padding: CGFloat = 8
    private static let readoutHeight: CGFloat = 34

    private let loupeView = ColorLoupeView()

    init() {
        let side = CGFloat(Self.patchSide * Self.magnification)
        let size = NSSize(width: side + Self.padding * 2, height: side + Self.readoutHeight + Self.padding)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true      // 点击必须落到下面的画布上
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = loupeView
    }

    var isShown: Bool { isVisible }

    func update(patch: ColorSampler.Patch, color: RGBAColor, near point: CGPoint) {
        loupeView.patch = patch
        loupeView.centerColor = color
        loupeView.needsDisplay = true
        position(near: point)
        if !isVisible { orderFrontRegardless() }
    }

    /// 光标右下优先；贴边就翻到另一侧，永远不跑出这一屏
    private func position(near point: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        let size = frame.size
        let visible = screen.visibleFrame
        var origin = CGPoint(x: point.x + 18, y: point.y - size.height - 18)
        if origin.x + size.width > visible.maxX { origin.x = point.x - size.width - 18 }
        if origin.y < visible.minY { origin.y = point.y + 18 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        setFrameOrigin(origin)
    }
}

private final class ColorLoupeView: NSView {

    var patch: ColorSampler.Patch?
    var centerColor: RGBAColor?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let side = CGFloat(ColorLoupePanel.patchSide * ColorLoupePanel.magnification)
        let patchRect = CGRect(x: 8, y: 8, width: side, height: side)
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor(white: 0.08, alpha: 0.94).setFill()
        background.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        background.lineWidth = 1
        background.stroke()

        guard let patch, patch.width > 0, patch.height > 0 else { return }
        let cell = side / CGFloat(ColorLoupePanel.patchSide)

        // 像素块：最近邻，不做任何插值
        for row in 0..<patch.height {
            for column in 0..<patch.width {
                guard let color = patch.color(dx: column, dy: row) else { continue }
                NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
                CGRect(x: patchRect.minX + CGFloat(column) * cell,
                       y: patchRect.minY + CGFloat(row) * cell,
                       width: cell, height: cell).fill()
            }
        }

        // 网格
        NSColor(white: 0, alpha: 0.18).setStroke()
        let grid = NSBezierPath()
        for index in 0...ColorLoupePanel.patchSide {
            let offset = patchRect.minX + CGFloat(index) * cell
            grid.move(to: CGPoint(x: offset, y: patchRect.minY))
            grid.line(to: CGPoint(x: offset, y: patchRect.maxY))
            let y = patchRect.minY + CGFloat(index) * cell
            grid.move(to: CGPoint(x: patchRect.minX, y: y))
            grid.line(to: CGPoint(x: patchRect.maxX, y: y))
        }
        grid.lineWidth = 0.5
        grid.stroke()

        // 中心像素：白框黑边，落在哪一格一眼能看出来
        let center = CGFloat(ColorLoupePanel.patchSide / 2)
        let centerRect = CGRect(x: patchRect.minX + center * cell, y: patchRect.minY + center * cell,
                                width: cell, height: cell).insetBy(dx: 0.75, dy: 0.75)
        NSColor.black.setStroke()
        let outer = NSBezierPath(rect: centerRect.insetBy(dx: -1, dy: -1))
        outer.lineWidth = 2
        outer.stroke()
        NSColor.white.setStroke()
        let inner = NSBezierPath(rect: centerRect)
        inner.lineWidth = 1.5
        inner.stroke()

        // 读数
        guard let color = centerColor else { return }
        let hex = color.hexString
        let rgb = "R\(Int((color.red * 255).rounded())) G\(Int((color.green * 255).rounded())) B\(Int((color.blue * 255).rounded()))"
        let swatch = CGRect(x: patchRect.minX, y: patchRect.maxY + 8, width: 16, height: 16)
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
        NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3).fill()
        NSColor(white: 1, alpha: 0.25).setStroke()
        let border = NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3)
        border.lineWidth = 1
        border.stroke()

        let textRect = CGRect(x: swatch.maxX + 6, y: patchRect.maxY + 6,
                              width: bounds.width - swatch.maxX - 6 - 8, height: 20)
        let hexAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        (hex as NSString).draw(in: textRect, withAttributes: hexAttributes)
        let rgbAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor(white: 1, alpha: 0.62)
        ]
        (rgb as NSString).draw(in: CGRect(x: swatch.maxX + 6, y: patchRect.maxY + 21,
                                          width: textRect.width, height: 14),
                               withAttributes: rgbAttributes)
    }
}
