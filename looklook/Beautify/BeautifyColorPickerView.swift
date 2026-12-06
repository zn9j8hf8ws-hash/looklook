import AppKit

/// 美化窗口里的取色吸管：点击取色方块进入，鼠标在预览上移动出放大镜，单击取色、Esc 取消。
/// 取的是**预览里看到的那张图**（截图 + 当前背景），和标注工具栏的吸管同一套 `ColorSampler`，
/// 只是这边取到的颜色设成背景色，不写标注色、不进剪贴板。
final class BeautifyColorPickerView: NSView {

    private let image: CGImage
    private var picker: (patch: ColorSampler.Patch, color: RGBAColor, point: CGPoint)?
    private var tracking: NSTrackingArea?

    static let magnification: CGFloat = 8
    static let patchSide = 15

    var onPick: ((RGBAColor) -> Void)?
    var onCancel: (() -> Void)?

    init(image: CGImage) {
        self.image = image
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.10).cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseMoved(with event: NSEvent) {
        refresh(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.crosshair.set()
        refresh(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        refresh(at: point)
        guard let color = picker?.color else {
            onCancel?()
            return
        }
        onPick?(color)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.9).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        border.lineWidth = 2
        border.stroke()
        if let picker { drawLoupe(picker) }
    }

    // MARK: - 采样

    /// 预览是等比缩放居中显示的，光标要反算回图像像素
    private var imageRect: CGRect {
        let imageSize = CGSize(width: image.width, height: image.height)
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return .zero
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (bounds.width - size.width) / 2,
                      y: (bounds.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    private func refresh(at point: CGPoint) {
        let rect = imageRect
        guard rect.width > 0, rect.contains(point) else {
            picker = nil
            needsDisplay = true
            return
        }
        needsDisplay = true
        let scale = rect.width / CGFloat(image.width)
        let pixelX = Int((point.x - rect.minX) / scale)
        // 视图 y 向上、图像第 0 行在上，这里翻一次
        let pixelY = image.height - 1 - Int((point.y - rect.minY) / scale)
        guard let patch = ColorSampler.patch(image, centerX: pixelX, centerY: pixelY,
                                             size: Self.patchSide),
              let color = ColorSampler.sample(image, x: pixelX, y: pixelY) else {
            picker = nil
            return
        }
        picker = (patch, color, point)
    }

    // MARK: - 放大镜

    /// 和标注工具栏的放大镜同样的画法：8× 像素块 + 网格 + 中心格描边 + HEX/RGB，贴边自动翻向
    private func drawLoupe(_ state: (patch: ColorSampler.Patch, color: RGBAColor, point: CGPoint)) {
        let side = CGFloat(Self.patchSide) * Self.magnification
        let width = side + 16
        let height = side + 58
        var origin = CGPoint(x: state.point.x + 18, y: state.point.y + 18)
        if origin.x + width > bounds.maxX { origin.x = state.point.x - width - 18 }
        if origin.y + height > bounds.maxY { origin.y = state.point.y - height - 18 }
        origin.x = min(max(origin.x, bounds.minX + 4), bounds.maxX - width - 4)
        origin.y = min(max(origin.y, bounds.minY + 4), bounds.maxY - height - 4)
        let panelRect = CGRect(origin: origin, size: CGSize(width: width, height: height))
        let clipRect = panelRect.intersection(bounds)
        guard clipRect.isEmpty == false else { return }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: clipRect, xRadius: 10, yRadius: 10).addClip()
        NSColor(white: 0.08, alpha: 0.96).setFill()
        clipRect.fill()

        let patchRect = CGRect(x: panelRect.minX + 8, y: panelRect.maxY - 8 - side, width: side, height: side)
        let cell = side / CGFloat(Self.patchSide)
        for row in 0..<state.patch.height {
            for column in 0..<state.patch.width {
                guard let color = state.patch.color(dx: column, dy: row) else { continue }
                NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
                CGRect(x: patchRect.minX + CGFloat(column) * cell,
                       y: patchRect.maxY - CGFloat(row + 1) * cell,
                       width: cell, height: cell).fill()
            }
        }

        NSColor(white: 0, alpha: 0.20).setStroke()
        let grid = NSBezierPath()
        for index in 0...Self.patchSide {
            let x = patchRect.minX + CGFloat(index) * cell
            grid.move(to: CGPoint(x: x, y: patchRect.minY))
            grid.line(to: CGPoint(x: x, y: patchRect.maxY))
            let y = patchRect.minY + CGFloat(index) * cell
            grid.move(to: CGPoint(x: patchRect.minX, y: y))
            grid.line(to: CGPoint(x: patchRect.maxX, y: y))
        }
        grid.lineWidth = 0.5
        grid.stroke()

        let centerRow = 1 + (state.patch.height - 1) / 2
        let centerColumn = 1 + (state.patch.width - 1) / 2
        let centerRect = CGRect(x: patchRect.minX + CGFloat(centerColumn - 1) * cell,
                                y: patchRect.maxY - CGFloat(centerRow) * cell,
                                width: cell, height: cell).insetBy(dx: 0.75, dy: 0.75)
        NSColor.white.setStroke()
        let centerBorder = NSBezierPath(rect: centerRect)
        centerBorder.lineWidth = 1.5
        centerBorder.stroke()

        // 读数区和工具栏吸管一致：色块 + 十六进制一行 + RGB 一行，单行会顶出面板被裁
        let color = state.color
        let swatch = CGRect(x: patchRect.minX, y: panelRect.minY + 26, width: 16, height: 16)
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
        NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3).fill()
        NSColor(white: 1, alpha: 0.3).setStroke()
        let swatchBorder = NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3)
        swatchBorder.lineWidth = 1
        swatchBorder.stroke()

        let hexRect = CGRect(x: swatch.maxX + 6, y: swatch.minY + 1, width: width - 34, height: 16)
        (color.hexString as NSString).draw(in: hexRect, withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let rgbText = "R\(Int((color.red * 255).rounded())) G\(Int((color.green * 255).rounded())) B\(Int((color.blue * 255).rounded()))"
        (rgbText as NSString).draw(in: CGRect(x: swatch.maxX + 6, y: panelRect.minY + 10, width: width - 34, height: 14),
                                   withAttributes: [
                                       .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                       .foregroundColor: NSColor(white: 1, alpha: 0.65)
                                   ])
    }
}
