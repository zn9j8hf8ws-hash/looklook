import AppKit

/// 「液态玻璃」浮层（macOS 15 没有 Liquid Glass 接口，这里用视觉特效 + 纱层 + 渐变高光模拟）。
///
/// 组成：背后高斯模糊 → 半透明染色纱 → 顶部斜向光泽 → 极细渐变描边；
/// 外面单独一层柔和投影，负责"浮起来"的立体感。不做镜面反射，只保留通透与边缘张力。
final class ToolbarGlassView: NSView {

    private let effect = NSVisualEffectView()
    private let tint = NSView()
    private let sheen = CAGradientLayer()
    private let borderView: ToolbarGlassBorderView

    private let radius: CGFloat
    private let material: NSVisualEffectView.Material

    init(frame: NSRect, radius: CGFloat, material: NSVisualEffectView.Material) {
        self.radius = radius
        self.material = material
        self.borderView = ToolbarGlassBorderView(radius: radius)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true

        effect.material = material
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        addSubview(effect)

        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)

        // 顶部光泽：只在上面三分之一，往下渐隐，玻璃才有"润"的反光而不是一层灰
        sheen.locations = [0, 0.32, 1]
        sheen.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheen.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer?.addSublayer(sheen)

        borderView.autoresizingMask = [.width, .height]
        addSubview(borderView)

        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layout() {
        super.layout()
        effect.frame = bounds
        tint.frame = bounds
        borderView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheen.frame = CGRect(x: 0, y: bounds.height * 0.62, width: bounds.width, height: bounds.height * 0.38)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func refreshAppearance() {
        let dark = isDark
        tint.layer?.backgroundColor = (dark
            ? NSColor(srgbRed: 0.10, green: 0.10, blue: 0.11, alpha: 0.38)
            : NSColor.white.withAlphaComponent(0.52)).cgColor
        sheen.colors = [
            (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.55)).cgColor,
            (dark ? NSColor.white.withAlphaComponent(0.03) : NSColor.white.withAlphaComponent(0.10)).cgColor,
            NSColor.clear.cgColor
        ]
        borderView.isDark = dark
        borderView.needsDisplay = true
    }
}

/// 玻璃边缘：外圈一条极淡的暗线压住轮廓，顶部再叠一道更亮的高光，做出厚度。
final class ToolbarGlassBorderView: NSView {

    var isDark = false
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: radius, yRadius: radius)
        path.lineWidth = 1

        // 全周轮廓：浅色下是一道很淡的灰线，深色下略提亮，避免玻璃和深背景粘在一起
        let edge = isDark
            ? NSColor.white.withAlphaComponent(0.16)
            : NSColor.black.withAlphaComponent(0.07)
        edge.setStroke()
        path.stroke()

        // 顶部高光：裁到上半段再描一遍，边缘就有了明暗差
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: bounds.height - bounds.height * 0.55,
                                  width: bounds.width, height: bounds.height * 0.55)).addClip()
        let highlight = isDark
            ? NSColor.white.withAlphaComponent(0.30)
            : NSColor.white.withAlphaComponent(0.92)
        highlight.setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}
