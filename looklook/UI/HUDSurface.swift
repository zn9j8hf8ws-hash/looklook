import AppKit

/// 悬浮条（录屏 HUD、长截图 HUD、收尾条）共用的底板与按钮。
///
/// 这些条都压在别人的画面上，底色必须是固定的深色（不能跟着系统浅色跑），
/// 但边和圆角要和主工具条一致，否则同一款应用里会出现两种"悬浮物"。
enum HUDMetrics {
    /// 统一高度：和主工具条同一档
    static let height: CGFloat = 44
    static let radius: CGFloat = 12
    static let horizontalPadding: CGFloat = 12
    static let buttonHeight: CGFloat = 26
    static let iconButtonSize: CGFloat = 28
    static let buttonSpacing: CGFloat = 4
    static let groupGap: CGFloat = 10

    static let scrim = NSColor.black.withAlphaComponent(0.80)
    static let border = NSColor.white.withAlphaComponent(0.14)
}

/// 深色悬浮底板：圆角 + 发丝边，自己画，避免 layer 边框被内容盖住。
final class HUDSurface: NSView {

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: HUDMetrics.radius, yRadius: HUDMetrics.radius)
        HUDMetrics.scrim.setFill()
        path.fill()
        HUDMetrics.border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// HUD 里的文字按钮：胶囊形，悬停提亮，主按钮用强调色。
final class HUDTextButton: NSView {

    let title: String
    var onTap: (() -> Void)?

    private let primary: Bool
    private var hovered = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    /// 置灰时不吃点击，文字降一档透明度
    var isEnabled = true { didSet { needsDisplay = true } }

    init(title: String, primary: Bool = false) {
        self.title = title
        self.primary = primary
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        let attributes: [NSAttributedString.Key: Any] = [.font: Theme.Typography.badge]
        let textWidth = ceil((title as NSString).size(withAttributes: attributes).width)
        return NSSize(width: textWidth + 24, height: HUDMetrics.buttonHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = HUDMetrics.buttonHeight / 2 - 1
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        if primary {
            (pressed ? Theme.Palette.accentFill.blended(withFraction: 0.12, of: .black) ?? Theme.Palette.accentFill
                     : Theme.Palette.accentFill).setFill()
            path.fill()
        } else {
            let alpha = pressed ? Theme.State.pressedFillAlpha + 0.06 : (hovered ? Theme.State.hoverFillAlpha + 0.04 : 0)
            if alpha > 0 {
                NSColor.white.withAlphaComponent(alpha).setFill()
                path.fill()
            }
            NSColor.white.withAlphaComponent(0.18).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.Typography.badge,
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.45)
        ]
        let string = NSAttributedString(string: title, attributes: attributes)
        let size = string.size()
        string.draw(at: CGPoint(x: (bounds.width - size.width) / 2,
                                y: (bounds.height - size.height) / 2))
    }

    override func mouseDown(with event: NSEvent) { if isEnabled { pressed = true } }

    override func mouseUp(with event: NSEvent) {
        pressed = false
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onTap?()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false; pressed = false }
}

/// HUD 里的圆形图标按钮：28pt 圆，图标 12pt。
final class HUDIconButton: NSView {

    var onTap: (() -> Void)?
    private var symbolName: String
    private var tone: NSColor
    private var fillColor: NSColor?
    private var hovered = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(symbol: String, tone: NSColor = .white, fill: NSColor? = nil) {
        self.symbolName = symbol
        self.tone = tone
        self.fillColor = fill
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: HUDMetrics.iconButtonSize, height: HUDMetrics.iconButtonSize)
    }

    func setSymbol(_ name: String) {
        symbolName = name
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let fillColor {
            fillColor.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
        } else if hovered {
            NSColor.white.withAlphaComponent(Theme.State.hoverFillAlpha).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
        }

        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        guard let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let tinted = image.tinted(with: tone)
        let size = tinted.size
        tinted.draw(in: NSRect(x: (bounds.width - size.width) / 2,
                               y: (bounds.height - size.height) / 2,
                               width: size.width, height: size.height))
    }

    override func mouseDown(with event: NSEvent) { onTap?() }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
}

extension NSImage {
    /// 把模板图染成指定颜色（HUD 上固定白/红，不跟随系统外观）
    func tinted(with color: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.set()
        let rect = NSRect(origin: .zero, size: size)
        draw(in: rect)
        rect.fill(using: .sourceAtop)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}
