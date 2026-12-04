import AppKit

/// 长截图进行中的实时预览：贴在选区旁边，显示已拼出来的长图缩略 + 进度。
///
/// 之前只有一圈细边框和「已拼 N px」一行字，用户看不出自己截到哪了。
/// 这个面板让长图在眼前长大：底部是新拼进来的内容，顶部是最早那一屏。
@MainActor
final class ScrollCapturePreview: NSPanel {

    static let width: CGFloat = 112
    static let height: CGFloat = 248

    private let preview: PreviewView

    init() {
        preview = PreviewView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        super.init(contentRect: preview.frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // 与范围框同级，压在提示条下面
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // 只在看，不接事件：滚轮必须穿透到下面的页面
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = preview
    }

    func update(image: CGImage?, height: Int, screens: CGFloat) {
        preview.image = image
        preview.pixelHeight = height
        preview.screens = screens
        preview.needsDisplay = true
    }

    /// 贴在选区右侧；右侧放不下就贴左侧；两边都放不下就压在选区右上角内侧
    func place(beside region: CGRect, visible: CGRect) {
        let gap: CGFloat = 10
        var origin = CGPoint(x: region.maxX + gap, y: region.maxY - frame.height)
        if origin.x + frame.width > visible.maxX - 6 {
            origin.x = region.minX - gap - frame.width
        }
        if origin.x < visible.minX + 6 {
            origin.x = min(region.maxX - frame.width - gap, visible.maxX - frame.width - 6)
        }
        origin.y = min(max(visible.minY + 6, origin.y), visible.maxY - frame.height - 6)
        setFrameOrigin(origin)
    }

    private final class PreviewView: NSView {

        var image: CGImage?
        var pixelHeight: Int = 0
        var screens: CGFloat = 0

        override var isOpaque: Bool { false }

        override func draw(_ dirtyRect: NSRect) {
            let bounds = self.bounds
            let card = bounds.insetBy(dx: 3, dy: 3)
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: card, xRadius: 9, yRadius: 9).fill()

            NSColor.white.withAlphaComponent(0.16).setStroke()
            let border = NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
            border.lineWidth = 1
            border.stroke()

            let caption = "\(pixelHeight) px · \(String(format: "%.1f", screens)) 屏"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92)
            ]
            let captionSize = (caption as NSString).size(withAttributes: attributes)
            (caption as NSString).draw(at: CGPoint(x: card.midX - captionSize.width / 2,
                                                   y: card.maxY - 6 - captionSize.height),
                                       withAttributes: attributes)

            guard let image else {
                let hint = "等待滚动…"
                let hintAttributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.55)
                ]
                let size = (hint as NSString).size(withAttributes: hintAttributes)
                (hint as NSString).draw(at: CGPoint(x: card.midX - size.width / 2, y: card.midY),
                                        withAttributes: hintAttributes)
                return
            }

            // 缩略：按宽度贴合，高度超了就只显示最新的一段（底对齐），新内容在下面长出来
            let sheet = card.insetBy(dx: 6, dy: 6)
            let top = sheet.maxY - captionSize.height - 6
            let canvasRect = CGRect(x: sheet.minX, y: sheet.minY, width: sheet.width, height: max(1, top - sheet.minY))
            let scale = canvasRect.width / CGFloat(image.width)
            let drawnHeight = min(canvasRect.height, CGFloat(image.height) * scale)

            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: canvasRect, xRadius: 4, yRadius: 4).addClip()
            NSColor.white.withAlphaComponent(0.06).setFill()
            canvasRect.fill()
            if let context = NSGraphicsContext.current?.cgContext {
                context.draw(image, in: CGRect(x: canvasRect.minX, y: canvasRect.minY,
                                               width: canvasRect.width, height: drawnHeight))
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
