import AppKit

/// 标注样式面板。排列严格对齐用户 Snipaste 的二级条（2026-12-04 指定）：
/// 从左到右 = 粗细（用圆形大小表达，不写数字）→ 该工具专属参数 → 颜色。
final class StylePanel: NSPanel {

    var onChange: ((AnnotationStyle) -> Void)?

    private let tool: AnnotationTool
    private var style: AnnotationStyle
    private var swatches: [SwatchButton] = []
    private let root = NSStackView()

    /// 两行十列，模仿 Snipaste 的成对色板
    private static let palette: [[RGBAColor]] = [
        [
            RGBAColor(red: 0.10, green: 0.10, blue: 0.11),
            RGBAColor(red: 0.56, green: 0.56, blue: 0.58),
            RGBAColor(red: 0.56, green: 0.11, blue: 0.09),
            RGBAColor(red: 1.00, green: 0.23, blue: 0.19),
            RGBAColor(red: 1.00, green: 0.58, blue: 0.00),
            RGBAColor(red: 1.00, green: 0.80, blue: 0.00),
            RGBAColor(red: 0.20, green: 0.78, blue: 0.35),
            RGBAColor(red: 0.20, green: 0.68, blue: 0.90),
            RGBAColor(red: 0.00, green: 0.48, blue: 1.00),
            RGBAColor(red: 0.69, green: 0.32, blue: 0.87)
        ],
        [
            RGBAColor(red: 1.00, green: 1.00, blue: 1.00),
            RGBAColor(red: 0.82, green: 0.82, blue: 0.84),
            RGBAColor(red: 1.00, green: 0.70, blue: 0.40),
            RGBAColor(red: 1.00, green: 0.71, blue: 0.76),
            RGBAColor(red: 1.00, green: 0.90, blue: 0.50),
            RGBAColor(red: 1.00, green: 0.95, blue: 0.80),
            RGBAColor(red: 0.70, green: 0.90, blue: 0.70),
            RGBAColor(red: 0.70, green: 0.90, blue: 0.94),
            RGBAColor(red: 0.70, green: 0.83, blue: 1.00),
            RGBAColor(red: 0.85, green: 0.76, blue: 0.94)
        ]
    ]

    private static let fonts: [(String, String?)] = [
        ("系统", nil),
        ("苹方", "PingFangSC-Regular"),
        ("宋体", "SongtiSC-Regular"),
        ("黑体", "HeitiSC-Medium"),
        ("等宽", "SFMono-Regular")
    ]

    init(tool: AnnotationTool, style: AnnotationStyle) {
        self.tool = tool
        self.style = style
        super.init(contentRect: CGRect(x: 0, y: 0, width: 320, height: 56),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        buildContent()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(style: AnnotationStyle) {
        self.style = style
        buildContent()
    }

    /// 控件改动后必须重建，否则点下去看不出任何变化（用户 2026-12-04 反馈）
    private func applyChange() {
        Log.capture.debug("style panel: control changed -> rebuild")
        onChange?(style)
        // 异步重建：避免在按钮自己的 action 里拆掉正在响应事件的视图
        DispatchQueue.main.async { [weak self] in
            self?.buildContent()
        }
    }

    // MARK: - 布局

    private func buildContent() {
        root.arrangedSubviews.forEach { $0.removeFromSuperview() }
        swatches.removeAll()

        let effect: NSView
        if root.superview != nil, let existing = contentView {
            effect = existing
        } else {
            effect = NSView()
            effect.wantsLayer = true
            effect.layer?.backgroundColor = Theme.panelBackground.cgColor
            effect.layer?.cornerRadius = 9
            effect.layer?.borderWidth = 1
            effect.layer?.borderColor = Theme.toolbarBorder.cgColor
            effect.layer?.masksToBounds = true
            contentView = effect

            root.orientation = .horizontal
            root.alignment = .centerY
            root.spacing = 5
            root.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
            root.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(root)
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                root.topAnchor.constraint(equalTo: effect.topAnchor),
                root.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
            ])
        }

        root.addArrangedSubview(thicknessBlock(thicknessValue(), limit: AnnotationStyle.maxLineWidth))
        root.addArrangedSubview(makePrimaryRow())
        root.addArrangedSubview(makeColorArea())

        root.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        setContentSize(NSSize(width: ceil(size.width), height: ceil(size.height)))
        root.superview?.layoutSubtreeIfNeeded()
        updateSwatchSelection()
    }

    /// 左：粗细（圆点大小）→ 中：该工具专属参数
    private func makePrimaryRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6

        switch tool {
        case .rect:
            row.addArrangedSubview(makeShapes())

        case .arrow:
            row.addArrangedSubview(makeArrowControls())

        case .pen:
            break

        case .mosaic:
            row.addArrangedSubview(makeMosaicModes())

        case .text:
            row.addArrangedSubview(toggle("B", on: style.bold, bold: true) { self.style.bold = $0 })
            row.addArrangedSubview(toggle("I", on: style.italic) { self.style.italic = $0 })
            row.addArrangedSubview(fontPopup())
            row.addArrangedSubview(makeAlignments())

        case .select:
            break
        }
        return row
    }

    /// 右：当前颜色大块 + 两行色板（与 Snipaste 一致）
    private func makeColorArea() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY

        let well = NSColorWell()
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: 30).isActive = true
        well.heightAnchor.constraint(equalToConstant: 30).isActive = true
        well.color = NSColor(srgbRed: CGFloat(style.color.red),
                             green: CGFloat(style.color.green),
                             blue: CGFloat(style.color.blue),
                             alpha: 1)
        well.isBordered = false
        well.wantsLayer = true
        well.layer?.cornerRadius = 0
        well.target = self
        well.action = #selector(colorWellChanged(_:))
        stack.addArrangedSubview(well)

        // 右下角的小三角＝取色器入口（对齐实机）
        let triangle = PickerTriangleView(frame: CGRect(x: 0, y: 0, width: 9, height: 9))
        triangle.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(triangle)
        NSLayoutConstraint.activate([
            triangle.trailingAnchor.constraint(equalTo: well.trailingAnchor),
            triangle.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            triangle.widthAnchor.constraint(equalToConstant: 9),
            triangle.heightAnchor.constraint(equalToConstant: 9)
        ])

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.spacing = 2
        grid.alignment = .leading
        for rowColors in Self.palette {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 2
            for color in rowColors {
                let swatch = SwatchButton(color: color, size: 15)
                swatch.onTap = { [weak self] in
                    guard let self else { return }
                    self.style.color = color
                    self.updateSwatchSelection()
                    self.applyChange()
                }
                swatches.append(swatch)
                row.addArrangedSubview(swatch)
            }
            grid.addArrangedSubview(row)
        }
        stack.addArrangedSubview(grid)
        return stack
    }

    // MARK: - 控件

    private func makeSeparator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        box.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return box
    }

    /// 实机二级条最左：一块蓝底圆角方块，白色圆点直径=当前粗细，右上角小圆点=当前颜色
    /// 是否用线宽档位（矩形/箭头/画笔）；马赛克强度与字号仍按比例
    private var usesWidthSteps: Bool {
        switch tool {
        case .rect, .arrow, .pen: return true
        default: return false
        }
    }

    private func thicknessValue() -> Double {
        switch tool {
        case .mosaic: return style.mosaicStrength * AnnotationStyle.maxLineWidth
        case .text: return style.fontSize / 3
        default: return style.lineWidth
        }
    }

    private func thicknessBlock(_ value: Double, limit: Double) -> NSView {
        let side: CGFloat = 30
        let block = NSView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        block.translatesAutoresizingMaskIntoConstraints = false
        block.widthAnchor.constraint(equalToConstant: side).isActive = true
        block.heightAnchor.constraint(equalToConstant: side).isActive = true
        block.wantsLayer = true
        block.layer?.backgroundColor = Theme.selectionBlue.cgColor
        block.layer?.cornerRadius = 6
        block.toolTip = "滚动滚轮调整粗细"

        let diameter: CGFloat = usesWidthSteps ? AnnotationStyle.dotDiameter(for: value) : 5 + 17 * CGFloat(max(0, min(1, value / limit)))
        let dot = NSView(frame: CGRect(x: (side - diameter) / 2, y: (side - diameter) / 2,
                                       width: diameter, height: diameter))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.white.cgColor
        dot.layer?.cornerRadius = diameter / 2
        block.addSubview(dot)

        let badge = NSView(frame: CGRect(x: side - 8.5, y: side - 8.5, width: 6, height: 6))
        badge.wantsLayer = true
        badge.layer?.backgroundColor = colorNSColor(style.color).cgColor
        badge.layer?.cornerRadius = 3
        badge.layer?.borderWidth = 1
        badge.layer?.borderColor = NSColor.white.cgColor
        block.addSubview(badge)
        return block
    }

    private func colorNSColor(_ color: RGBAColor) -> NSColor {
        NSColor(srgbRed: CGFloat(color.red), green: CGFloat(color.green),
                blue: CGFloat(color.blue), alpha: 1)
    }

    /// 单个圆点：直径就是当前粗细（连续，无档位），滚轮在旁边滚动即可改
    private func thicknessDot(_ value: Double, limit: Double) -> NSView {
        let ratio = max(0, min(1, value / limit))
        let diameter = 4 + 18 * CGFloat(ratio)
        let dot = DotButton(diameter: diameter, highlighted: false)
        dot.toolTip = "滚动滚轮调整粗细"
        return dot
    }

    private func fillButton() -> NSButton {
        let image = NSImage(systemSymbolName: style.filled ? "square.fill" : "square",
                            accessibilityDescription: "填充")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
        let button = ToggleImageButton(image: image, on: style.filled)
        button.onChange = { [weak self] _ in
            guard let self else { return }
            self.style.filled.toggle()
            button.isChosen = self.style.filled
            self.applyChange()
        }
        return button
    }

    /// 形状：矩形 / 圆形两个（用户 2026-12-04：不要那么多档）
    private func makeShapes() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 1
        for kind in ShapeKind.allCases {
            let button = ShapeButton(kind: kind)
            button.isChosen = style.shape == kind
            button.onTap = { [weak self] in
                guard let self else { return }
                self.style.shape = kind
                self.applyChange()
            }
            stack.addArrangedSubview(button)
        }
        return stack
    }

    /// 圆角：三个圆角矩形图标（0 / 4 / 8）
    private func cornerDots() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 1
        for radius in [0.0, 3.0, 6.0, 12.0] {
            let button = CornerButton(radius: CGFloat(radius))
            button.isChosen = abs(style.cornerRadius - radius) < 0.6
            button.onTap = { [weak self] in
                guard let self else { return }
                self.style.cornerRadius = radius
                self.applyChange()
            }
            stack.addArrangedSubview(button)
        }
        return stack
    }

    /// 箭头：一个紧凑分段控件＝单向 / 双向 / 样式循环（对齐实机照片，不占横向空间）
    private func makeArrowControls() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.white.cgColor
        container.layer?.cornerRadius = 5
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.black.withAlphaComponent(0.18).cgColor

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 1),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -1),
            row.topAnchor.constraint(equalTo: container.topAnchor, constant: 1),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -1)
        ])

        let single = SegmentButton(symbol: "arrow.right")
        single.isChosen = style.arrowHead != .double
        single.onTap = { [weak self] in
            guard let self else { return }
            if self.style.arrowHead == .double { self.style.arrowHead = .solid }
            self.applyChange()
        }
        row.addArrangedSubview(single)

        let double = SegmentButton(symbol: "arrow.up.and.down")
        double.isChosen = style.arrowHead == .double
        double.onTap = { [weak self] in
            guard let self else { return }
            self.style.arrowHead = .double
            self.applyChange()
        }
        row.addArrangedSubview(double)

        let heads: [ArrowHead] = [.solid, .hollow, .thin, .dot, .bar]
        let currentIndex = heads.firstIndex(of: style.arrowHead) ?? 0
        let cycle = SegmentButton(head: heads[currentIndex])
        cycle.onTap = { [weak self] in
            guard let self else { return }
            let next = heads[((heads.firstIndex(of: self.style.arrowHead) ?? 0) + 1) % heads.count]
            self.style.arrowHead = next
            self.applyChange()
        }
        row.addArrangedSubview(cycle)
        return container
    }

    private func makeMosaicModes() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 1
        let symbols: [(MosaicMode, String)] = [
            (.pixelate, "squareshape.split.3x3"),
            (.blur, "drop"),
            (.solid, "square.fill")
        ]
        for (mode, symbol) in symbols {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
            let button = ToggleImageButton(image: image, on: style.mosaicMode == mode)
            button.onChange = { [weak self] _ in
                guard let self else { return }
                self.style.mosaicMode = mode
                self.applyChange()
            }
            row.addArrangedSubview(button)
        }
        return row
    }

    private func makeAlignments() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 1
        let symbols: [(TextAlignmentOption, String)] = [
            (.left, "text.alignleft"), (.center, "text.aligncenter"), (.right, "text.alignright")
        ]
        for (alignment, symbol) in symbols {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
            let button = ToggleImageButton(image: image, on: style.alignment == alignment)
            button.onChange = { [weak self] _ in
                guard let self else { return }
                self.style.alignment = alignment
                self.applyChange()
            }
            row.addArrangedSubview(button)
        }
        return row
    }

    private func fontPopup() -> NSPopUpButton {
        let popup = PopupButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 10)
        popup.addItems(withTitles: Self.fonts.map { $0.0 })
        if let index = Self.fonts.firstIndex(where: { $0.1 == style.fontName }) {
            popup.selectItem(at: index)
        } else {
            popup.selectItem(at: 0)
        }
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(equalToConstant: 62).isActive = true
        popup.onSelect = { [weak self] index in
            guard let self, index >= 0, index < Self.fonts.count else { return }
            self.style.fontName = Self.fonts[index].1
            self.applyChange()
        }
        return popup
    }

    private func toggle(_ title: String, on: Bool, bold: Bool = false, apply: @escaping (Bool) -> Void) -> NSButton {
        let button = ToggleButton(title: title, target: nil, action: nil)
        button.setButtonType(.toggle)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = bold ? .boldSystemFont(ofSize: 10) : .systemFont(ofSize: 10)
        button.state = on ? .on : .off
        button.onChange = { isOn in apply(isOn) }
        button.target = button
        button.action = #selector(ToggleButton.changed)
        return button
    }

    @objc private func colorWellChanged(_ sender: NSColorWell) {
        guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
        style.color = RGBAColor(red: Double(rgb.redComponent),
                                green: Double(rgb.greenComponent),
                                blue: Double(rgb.blueComponent))
        updateSwatchSelection()
        onChange?(style)
    }

    private func updateSwatchSelection() {
        for swatch in swatches {
            swatch.isChosen = swatch.color == style.color
        }
    }
}

// MARK: - 小控件

/// 圆点：直径即粗细，选中时外面套一圈强调色
private final class DotButton: NSView {

    var onTap: (() -> Void)?

    private let diameter: CGFloat
    private var highlighted: Bool

    init(diameter: CGFloat, highlighted: Bool) {
        self.diameter = diameter
        self.highlighted = highlighted
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 19).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dot = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                         width: diameter, height: diameter)
        NSColor.labelColor.setFill()
        NSBezierPath(ovalIn: dot).fill()

        if highlighted {
            let ring = CGRect(x: center.x - 9.5, y: center.y - 9.5, width: 19, height: 19)
            Theme.selectionBlue.setStroke()
            let path = NSBezierPath(ovalIn: ring)
            path.lineWidth = 1.4
            path.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        highlighted = true
        needsDisplay = true
        onTap?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

private final class CornerButton: NSButton {
    var onTap: (() -> Void)?
    var isChosen = false { didSet { needsDisplay = true } }
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        target = self
        action = #selector(tapped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let r = CGRect(x: 4, y: 6, width: 12, height: 12)
        let corner = min(radius / 2, 6)
        let path = NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner)
        path.lineWidth = 1.4
        (isChosen ? NSColor.controlAccentColor : NSColor.labelColor).setStroke()
        path.stroke()
    }

    @objc private func tapped() { onTap?() }
}

private final class SwatchButton: NSButton {

    let color: RGBAColor
    var onTap: (() -> Void)?
    var isChosen = false { didSet { refresh() } }

    init(color: RGBAColor, size: CGFloat) {
        self.color = color
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 2
        layer?.backgroundColor = NSColor(srgbRed: CGFloat(color.red),
                                         green: CGFloat(color.green),
                                         blue: CGFloat(color.blue),
                                         alpha: 1).cgColor
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        target = self
        action = #selector(tapped)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func refresh() {
        layer?.borderWidth = isChosen ? 2 : 1
        layer?.borderColor = isChosen
            ? NSColor.controlAccentColor.cgColor
            : NSColor.black.withAlphaComponent(0.2).cgColor
    }

    @objc private func tapped() { onTap?() }
}

/// 箭头头部选择：直接把该头部画成图标
private final class ArrowShapeButton: NSButton {

    var onTap: (() -> Void)?
    var isChosen = false { didSet { refresh() } }

    private let head: ArrowHead

    init(head: ArrowHead) {
        self.head = head
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        image = Self.makeIcon(head: head)
        imagePosition = .imageOnly
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 21).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        target = self
        action = #selector(tapped)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    static func makeIcon(head: ArrowHead, color: NSColor = .labelColor) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        return NSImage(size: size, flipped: false) { rect in
            color.setStroke()
            color.setFill()
            let y = rect.midY
            let start = CGPoint(x: 3, y: y)
            let tip = CGPoint(x: 15, y: y)
            let headLength: CGFloat = 7
            let headWidth: CGFloat = 6

            func line(_ points: [CGPoint], width: CGFloat = 1.4, close: Bool = false) {
                let path = NSBezierPath()
                path.lineWidth = width
                path.lineCapStyle = .round
                path.move(to: points[0])
                for point in points.dropFirst() { path.line(to: point) }
                if close { path.close() }
                path.stroke()
            }

            switch head {
            case .solid, .double:
                line([start, CGPoint(x: tip.x - headLength * 0.8, y: y)])
                let path = NSBezierPath()
                path.move(to: tip)
                path.line(to: CGPoint(x: tip.x - headLength, y: y + headWidth / 2))
                path.line(to: CGPoint(x: tip.x - headLength, y: y - headWidth / 2))
                path.close()
                path.fill()
                if head == .double {
                    let back = NSBezierPath()
                    back.move(to: start)
                    back.line(to: CGPoint(x: start.x + headLength, y: y + headWidth / 2))
                    back.line(to: CGPoint(x: start.x + headLength, y: y - headWidth / 2))
                    back.close()
                    back.fill()
                }
            case .hollow:
                line([start, CGPoint(x: tip.x - headLength, y: y)])
                line([tip, CGPoint(x: tip.x - headLength, y: y + headWidth / 2),
                      CGPoint(x: tip.x - headLength, y: y - headWidth / 2)], width: 1.2, close: true)
            case .thin:
                line([start, tip])
                line([CGPoint(x: tip.x - headLength, y: y + headWidth / 2), tip,
                      CGPoint(x: tip.x - headLength, y: y - headWidth / 2)])
            case .dot:
                line([start, tip])
                NSBezierPath(ovalIn: CGRect(x: tip.x - 3.2, y: y - 3.2, width: 6.4, height: 6.4)).fill()
            case .bar:
                line([start, tip])
                line([CGPoint(x: tip.x, y: y + headWidth / 2), CGPoint(x: tip.x, y: y - headWidth / 2)], width: 1.8)
            }
            return true
        }
    }

    private func refresh() {
        layer?.backgroundColor = isChosen
            ? NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
            : NSColor.clear.cgColor
        layer?.borderWidth = isChosen ? 1 : 0
        layer?.borderColor = isChosen ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        alphaValue = isChosen ? 1 : 0.85
    }

    @objc private func tapped() { onTap?() }
}

private final class ToggleButton: NSButton {
    var onChange: ((Bool) -> Void)?
    @objc func changed() { onChange?(state == .on) }
}

/// 图标单选按钮（马赛克模式、对齐）
private final class ToggleImageButton: NSButton {
    var onChange: ((Bool) -> Void)?
    var isChosen: Bool = false {
        didSet { refresh() }
    }

    init(image: NSImage?, on: Bool) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        self.image = image
        imagePosition = .imageOnly
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 21).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        target = self
        action = #selector(tapped)
        isChosen = on
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func refresh() {
        layer?.backgroundColor = isChosen
            ? NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
            : NSColor.clear.cgColor
        layer?.borderWidth = isChosen ? 1 : 0
        layer?.borderColor = isChosen ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        alphaValue = isChosen ? 1 : 0.8
    }

    @objc private func tapped() {
        isChosen = true
        onChange?(true)
    }
}

private final class PopupButton: NSPopUpButton {
    var onSelect: ((Int) -> Void)?

    override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        super.init(frame: buttonFrame, pullsDown: flag)
        target = self
        action = #selector(selectionChanged)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func selectionChanged() {
        onSelect?(indexOfSelectedItem)
    }
}


/// 当前颜色块右下角的小三角（取色器入口，纯视觉对齐实机）
private final class PickerTriangleView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 1, alpha: 0.95).setFill()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bounds.maxX, y: bounds.minY))
        path.line(to: NSPoint(x: bounds.maxX, y: bounds.maxY))
        path.line(to: NSPoint(x: bounds.minX, y: bounds.minY))
        path.close()
        path.fill()
        NSColor(calibratedRed: 0.1, green: 0.65, blue: 0.85, alpha: 1).setFill()
        let inner = NSBezierPath()
        inner.move(to: NSPoint(x: bounds.maxX - 1, y: bounds.minY + 1))
        inner.line(to: NSPoint(x: bounds.maxX - 1, y: bounds.maxY - 3))
        inner.line(to: NSPoint(x: bounds.minX + 3, y: bounds.minY + 1))
        inner.close()
        inner.fill()
    }
}


/// 箭头分段控件的一段：符号图标或箭头头部图标，选中＝蓝底白图标
private final class SegmentButton: NSButton {

    var onTap: (() -> Void)?
    var isChosen = false { didSet { refresh() } }

    private let symbol: String?
    private let head: ArrowHead?

    init(symbol: String) {
        self.symbol = symbol
        self.head = nil
        super.init(frame: .zero)
        configure()
    }

    init(head: ArrowHead) {
        self.symbol = nil
        self.head = head
        super.init(frame: .zero)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configure() {
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        imagePosition = .imageOnly
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
        target = self
        action = #selector(tapped)
        refresh()
    }

    private func refresh() {
        let tint: NSColor = isChosen ? .white : .labelColor
        layer?.backgroundColor = isChosen ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        if let symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            contentTintColor = tint
        } else if let head {
            image = ArrowShapeButton.makeIcon(head: head, color: tint)
        }
    }

    @objc private func tapped() { onTap?() }
}

/// 矩形工具的形状：矩形 / 圆形
private final class ShapeButton: NSButton {

    var onTap: (() -> Void)?
    var isChosen = false { didSet { needsDisplay = true } }

    private let kind: ShapeKind

    init(kind: ShapeKind) {
        self.kind = kind
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        target = self
        action = #selector(tapped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let r = CGRect(x: 4, y: 6, width: 14, height: 12)
        let path: NSBezierPath
        switch kind {
        case .rect: path = NSBezierPath(rect: r)
        case .ellipse: path = NSBezierPath(ovalIn: r)
        }
        path.lineWidth = 1.4
        (isChosen ? NSColor.controlAccentColor : NSColor.labelColor).setStroke()
        path.stroke()
    }

    @objc private func tapped() { onTap?() }
}
