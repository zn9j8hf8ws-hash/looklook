import AppKit

/// 标注样式面板。排列严格对齐用户 Snipaste 的二级条（2026-12-04 指定）：
/// 从左到右 = 粗细（用圆形大小表达，不写数字）→ 该工具专属参数 → 颜色。
final class StylePanel: NSPanel {

    var onChange: ((AnnotationStyle) -> Void)?

    private let tool: AnnotationTool
    private var style: AnnotationStyle
    private var swatches: [SwatchButton] = []
    private var morePopover: NSPopover?
    private let root = NSStackView()
    /// 粗细块常驻复用：滚轮一次一格只更新圆点直径，整条面板不重建
    private let thicknessView = ThicknessBlockView()
    private var hasBuiltOnce = false

    /// 两行十列，模仿 Snipaste 的成对色板。值与顺序冻结（D-090 / D-094），只许改排布不许改色
    static let palette: [[RGBAColor]] = [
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

    /// 主行常用 8 色（D-094）：黑、红、橙、黄、绿、蓝、紫、白。
    /// 取原 20 色的相对顺序；低饱和浅色一律进「更多」，主行只放高对比的常用色。
    static let primarySwatchIndexes: [Int] = [0, 3, 4, 5, 6, 8, 9, 10]
    static var allSwatches: [RGBAColor] { palette.flatMap { $0 } }
    static var primarySwatches: [RGBAColor] { primarySwatchIndexes.map { allSwatches[$0] } }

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
        swatches.removeAll()

        let container: NSView
        if root.superview != nil, let existing = contentView {
            container = existing
        } else {
            container = NSView()
            container.wantsLayer = true
            container.layer?.cornerRadius = Theme.Radius.panel
            container.layer?.masksToBounds = true
            contentView = container

            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(effect)

            let tint = NSView()
            tint.wantsLayer = true
            tint.layer?.backgroundColor = Theme.Palette.background.withAlphaComponent(0.70).cgColor
            tint.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(tint)

            root.orientation = .horizontal
            root.alignment = .centerY
            root.spacing = Theme.Spacing.s
            root.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            root.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(root)

            let border = HairlineBorder(cornerRadius: Theme.Radius.panel)
            border.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(border)

            NSLayoutConstraint.activate([
                effect.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                effect.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                effect.topAnchor.constraint(equalTo: container.topAnchor),
                effect.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                tint.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                tint.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                tint.topAnchor.constraint(equalTo: container.topAnchor),
                tint.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                root.topAnchor.constraint(equalTo: container.topAnchor),
                root.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                border.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                border.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                border.topAnchor.constraint(equalTo: container.topAnchor),
                border.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }

        // 粗细块常驻：滚轮连续调粗细时只动圆点，不重建这一块，避免闪烁
        for view in root.arrangedSubviews where view !== thicknessView {
            view.removeFromSuperview()
        }
        thicknessView.apply(value: thicknessValue(),
                            limit: AnnotationStyle.maxLineWidth,
                            lineWidthStepped: usesWidthSteps,
                            color: colorNSColor(style.color),
                            animated: hasBuiltOnce)
        hasBuiltOnce = true
        root.insertArrangedSubview(thicknessView, at: 0)
        root.addArrangedSubview(makePrimaryRow())
        root.addArrangedSubview(makeColorArea())

        root.layoutSubtreeIfNeeded()
        // NSStackView.fittingSize 在这里不吃 edgeInsets（实测 44 内容 + 20 内边距只报 54），
        // 高度按「最高子视图 + 上下内边距」明算，保证 D-090 的 64pt 是真的 64
        let contentHeight = root.arrangedSubviews.map(\.frame.height).max() ?? 0
        let size = NSSize(width: ceil(root.fittingSize.width),
                          height: ceil(contentHeight + root.edgeInsets.top + root.edgeInsets.bottom))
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
        well.widthAnchor.constraint(equalToConstant: 34).isActive = true
        well.heightAnchor.constraint(equalToConstant: 34).isActive = true
        well.color = NSColor(srgbRed: CGFloat(style.color.red),
                             green: CGFloat(style.color.green),
                             blue: CGFloat(style.color.blue),
                             alpha: 1)
        well.isBordered = false
        well.wantsLayer = true
        well.layer?.cornerRadius = 4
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

        // 主行：常用 8 色，一次点击选中；其余 12 色进「更多」（D-090 / D-094）
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 4
        row.alignment = .centerY
        for color in Self.primarySwatches {
            let swatch = makeSwatch(color, size: 24)
            swatches.append(swatch)
            row.addArrangedSubview(swatch)
        }

        let more = NSButton()
        more.title = ""
        more.isBordered = false
        more.wantsLayer = true
        more.layer?.cornerRadius = Theme.Radius.control
        more.layer?.borderWidth = 1
        more.layer?.borderColor = Theme.Palette.border.cgColor
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "更多颜色")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        more.contentTintColor = .labelColor
        more.imagePosition = .imageOnly
        more.toolTip = "更多颜色（全部 20 色）"
        more.translatesAutoresizingMaskIntoConstraints = false
        more.widthAnchor.constraint(equalToConstant: 28).isActive = true
        more.heightAnchor.constraint(equalToConstant: 28).isActive = true
        more.target = self
        more.action = #selector(showMoreColors(_:))
        row.addArrangedSubview(more)

        stack.addArrangedSubview(row)
        return stack
    }

    private func makeSwatch(_ color: RGBAColor, size: CGFloat) -> SwatchButton {
        let swatch = SwatchButton(color: color, size: size)
        swatch.onTap = { [weak self] in
            guard let self else { return }
            self.style.color = color
            self.updateSwatchSelection()
            self.applyChange()
        }
        return swatch
    }

    @objc private func showMoreColors(_ sender: NSButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        let grid = MoreColorsGridView()
        grid.setSelected(style.color)
        grid.onSelect = { [weak self] color in
            guard let self else { return }
            self.style.color = color
            self.updateSwatchSelection()
            self.applyChange()
            popover.close()
        }
        let controller = NSViewController()
        controller.view = grid
        popover.contentViewController = controller
        grid.layoutSubtreeIfNeeded()
        popover.contentSize = grid.fittingSize
        morePopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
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

    private func colorNSColor(_ color: RGBAColor) -> NSColor {
        NSColor(srgbRed: CGFloat(color.red), green: CGFloat(color.green),
                blue: CGFloat(color.blue), alpha: 1)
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
        container.layer?.backgroundColor = Theme.Palette.elevated.cgColor
        container.layer?.cornerRadius = Theme.Radius.control
        container.layer?.borderWidth = 1
        container.layer?.borderColor = Theme.Palette.border.cgColor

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

        for head in ArrowHead.allCases {
            let segment = SegmentButton(head: head)
            segment.isChosen = style.arrowHead == head
            segment.onTap = { [weak self] in
                guard let self else { return }
                self.style.arrowHead = head
                self.applyChange()
            }
            row.addArrangedSubview(segment)
        }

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
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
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
        popup.font = Theme.Typography.caption
        popup.addItems(withTitles: Self.fonts.map { $0.0 })
        if let index = Self.fonts.firstIndex(where: { $0.1 == style.fontName }) {
            popup.selectItem(at: index)
        } else {
            popup.selectItem(at: 0)
        }
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(equalToConstant: 66).isActive = true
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
        button.controlSize = .regular
        button.font = bold
            ? NSFont.systemFont(ofSize: 11, weight: .semibold)
            : Theme.Typography.caption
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
        (morePopover?.contentViewController?.view as? MoreColorsGridView)?.setSelected(style.color)
    }
}

// MARK: - 小控件

/// 二级条最左的粗细块：蓝底圆角方块 + 白圆点（直径即当前粗细）+ 右上角颜色徽标。
/// 常驻复用：滚轮连续调粗细时只改圆点大小（0.12s 缓动），不重建面板也不会闪。
private final class ThicknessBlockView: NSView {

    private static let side: CGFloat = 44
    private let dot = NSView()
    private let badge = NSView()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.side).isActive = true
        heightAnchor.constraint(equalToConstant: Self.side).isActive = true
        wantsLayer = true
        layer?.backgroundColor = Theme.selectionBlue.cgColor
        layer?.cornerRadius = Theme.Radius.control
        toolTip = "滚动滚轮调整粗细"

        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.white.cgColor
        addSubview(dot)

        badge.frame = CGRect(x: Self.side - 10.5, y: Self.side - 10.5, width: 7, height: 7)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 3.5
        badge.layer?.borderWidth = 1
        badge.layer?.borderColor = NSColor.white.cgColor
        addSubview(badge)

        setDot(diameter: 5, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(value: Double, limit: Double, lineWidthStepped: Bool, color: NSColor, animated: Bool) {
        let diameter: CGFloat
        if lineWidthStepped {
            // 线宽走开方映射：小号的差别看得见，大号也不至于撑满方块
            diameter = AnnotationStyle.dotDiameter(for: value)
        } else {
            diameter = 5 + 17 * CGFloat(max(0, min(1, value / limit)))
        }
        setDot(diameter: diameter, animated: animated)
        badge.layer?.backgroundColor = color.cgColor
    }

    private func setDot(diameter: CGFloat, animated: Bool) {
        let side = Self.side
        let target = CGRect(x: (side - diameter) / 2, y: (side - diameter) / 2,
                            width: diameter, height: diameter)
        let radius = diameter / 2
        guard animated, dot.layer != nil, dot.frame != target else {
            dot.frame = target
            dot.layer?.cornerRadius = radius
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            dot.animator().frame = target
        }
        let round = CABasicAnimation(keyPath: "cornerRadius")
        round.fromValue = dot.layer?.cornerRadius
        round.toValue = radius
        round.duration = 0.12
        round.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dot.layer?.add(round, forKey: "cornerRadius")
        dot.layer?.cornerRadius = radius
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
        widthAnchor.constraint(equalToConstant: 24).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        target = self
        action = #selector(tapped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let r = CGRect(x: 5, y: 7, width: 14, height: 14)
        let corner = min(radius / 2, 6)
        let path = NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner)
        path.lineWidth = 1.4
        (isChosen ? NSColor.controlAccentColor : NSColor.labelColor).setStroke()
        path.stroke()
    }

    @objc private func tapped() { onTap?() }
}

final class SwatchButton: NSButton {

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
        layer?.borderWidth = 0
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
        // 选中态全部走 draw：layer 的 border 会盖在自绘内容上面，用它做间隙环会被吃掉
        needsDisplay = true
    }

    /// 选中双提示（D-090）：外圈强调色环 + 内圈底色间隙环。
    /// 白底上的白色块、深底上的深色块靠这两道环也能一眼看出选中
    override func draw(_ dirtyRect: NSRect) {
        if isChosen {
            Theme.Palette.accent.setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            ring.lineWidth = 2
            ring.stroke()
            Theme.Palette.background.setStroke()
            let gap = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 2, yRadius: 2)
            gap.lineWidth = 2
            gap.stroke()
        } else {
            Theme.Palette.border.setStroke()
            let hair = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            hair.lineWidth = 1
            hair.stroke()
        }
    }

    @objc private func tapped() { onTap?() }
}

/// 「更多颜色」面板的内容：原 20 色、原顺序、两行十列（D-090 / D-094）
final class MoreColorsGridView: NSView {

    var onSelect: ((RGBAColor) -> Void)?
    private var swatches: [SwatchButton] = []
    private let stack = NSStackView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Palette.elevated.cgColor

        stack.orientation = .vertical
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        for rowColors in StylePanel.palette {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 4
            for color in rowColors {
                let swatch = SwatchButton(color: color, size: 22)
                swatch.onTap = { [weak self] in self?.onSelect?(color) }
                swatches.append(swatch)
                row.addArrangedSubview(swatch)
            }
            stack.addArrangedSubview(row)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setSelected(_ color: RGBAColor) {
        for swatch in swatches {
            swatch.isChosen = swatch.color == color
        }
    }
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
            case .solid:
                line([start, CGPoint(x: tip.x - headLength * 0.8, y: y)])
                let path = NSBezierPath()
                path.move(to: tip)
                path.line(to: CGPoint(x: tip.x - headLength, y: y + headWidth / 2))
                path.line(to: CGPoint(x: tip.x - headLength, y: y - headWidth / 2))
                path.close()
                path.fill()
            case .hollow:
                line([start, CGPoint(x: tip.x - headLength, y: y)])
                line([tip, CGPoint(x: tip.x - headLength, y: y + headWidth / 2),
                      CGPoint(x: tip.x - headLength, y: y - headWidth / 2)], width: 1.2, close: true)
            case .line:
                line([start, tip])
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
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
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
        widthAnchor.constraint(equalToConstant: 30).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        target = self
        action = #selector(tapped)
        refresh()
    }

    private func refresh() {
        let tint: NSColor = isChosen ? .white : .labelColor
        layer?.backgroundColor = isChosen ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
        if let symbol {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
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
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        target = self
        action = #selector(tapped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let r = CGRect(x: 5, y: 7, width: 16, height: 14)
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
