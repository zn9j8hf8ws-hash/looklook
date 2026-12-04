import AppKit

/// 标注样式面板：每个工具一套控件，同一时刻只开一个，吸附在对应工具图标下方（基线 §4.4）。
/// 参考图（2026-12-04）：白色圆角浮层，左对齐工具图标，第一行颜色、第二行该工具参数。
final class StylePanel: NSPanel {

    var onChange: ((AnnotationStyle) -> Void)?

    private let tool: AnnotationTool
    private var style: AnnotationStyle
    private var swatches: [SwatchButton] = []
    private let root = NSStackView()

    private static let palette: [RGBAColor] = [
        RGBAColor(red: 1, green: 0.23, blue: 0.19),
        RGBAColor(red: 1, green: 0.58, blue: 0.0),
        RGBAColor(red: 1, green: 0.84, blue: 0.0),
        RGBAColor(red: 0.20, green: 0.78, blue: 0.35),
        RGBAColor(red: 0.184, green: 0.596, blue: 0.965),
        RGBAColor(red: 1, green: 1, blue: 1, alpha: 1),
        RGBAColor(red: 0.12, green: 0.12, blue: 0.13)
    ]

    /// 可用字体（显示名 → PostScript 名，nil 表示系统默认）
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
        super.init(contentRect: CGRect(x: 0, y: 0, width: 240, height: 80),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .screenSaver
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

    /// 外部（滚轮调节）同步后重建界面
    func update(style: AnnotationStyle) {
        self.style = style
        buildContent()
    }

    // MARK: - 布局

    private func buildContent() {
        root.arrangedSubviews.forEach { $0.removeFromSuperview() }
        swatches.removeAll()

        let effect: NSVisualEffectView
        if let existing = contentView as? NSVisualEffectView {
            effect = existing
        } else {
            effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 8
            effect.layer?.borderWidth = 1
            effect.layer?.borderColor = Theme.toolbarBorder.cgColor
            effect.layer?.masksToBounds = true
            contentView = effect

            root.orientation = .vertical
            root.alignment = .leading
            root.spacing = 6
            root.edgeInsets = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
            root.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(root)
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                root.topAnchor.constraint(equalTo: effect.topAnchor),
                root.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
            ])
        }

        root.addArrangedSubview(makeColorRow())
        if let second = makeToolRow() {
            root.addArrangedSubview(second)
        }

        root.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        setContentSize(NSSize(width: ceil(size.width), height: ceil(size.height)))
        root.superview?.layoutSubtreeIfNeeded()
        updateSwatchSelection()
    }

    private func makeColorRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 5
        for color in Self.palette {
            let swatch = SwatchButton(color: color)
            swatch.onTap = { [weak self] in
                guard let self else { return }
                self.style.color = color
                self.updateSwatchSelection()
                self.onChange?(self.style)
            }
            swatches.append(swatch)
            row.addArrangedSubview(swatch)
        }
        let well = NSColorWell()
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: 22).isActive = true
        well.heightAnchor.constraint(equalToConstant: 18).isActive = true
        well.color = NSColor(srgbRed: CGFloat(style.color.red),
                             green: CGFloat(style.color.green),
                             blue: CGFloat(style.color.blue),
                             alpha: 1)
        well.target = self
        well.action = #selector(colorWellChanged(_:))
        row.addArrangedSubview(well)
        return row
    }

    private func makeToolRow() -> NSView? {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6

        switch tool {
        case .rect:
            row.addArrangedSubview(caption("线宽"))
            row.addArrangedSubview(widthControl())
            row.addArrangedSubview(caption("圆角"))
            row.addArrangedSubview(segmented(labels: ["0", "4", "8"],
                                             selected: [0, 4, 8].firstIndex(of: Int(style.cornerRadius)) ?? 0) { index in
                self.style.cornerRadius = [0, 4, 8][index]
                self.onChange?(self.style)
            })
            row.addArrangedSubview(toggle("填充", on: style.filled) { on in
                self.style.filled = on
                self.onChange?(self.style)
            })

        case .arrow:
            row.addArrangedSubview(caption("线宽"))
            row.addArrangedSubview(widthControl())
            row.addArrangedSubview(makeArrowShapeRow())

        case .pen:
            row.addArrangedSubview(caption("粗细"))
            row.addArrangedSubview(segmented(labels: ["2", "4", "6", "10"],
                                             selected: [2, 4, 6, 10].firstIndex(of: Int(style.lineWidth)) ?? 1) { index in
                self.style.lineWidth = [2, 4, 6, 10][index]
                self.onChange?(self.style)
            })

        case .mosaic:
            row.addArrangedSubview(segmented(labels: ["像素化", "模糊", "纯色"],
                                             selected: MosaicMode.allCases.firstIndex(of: style.mosaicMode) ?? 0) { index in
                self.style.mosaicMode = MosaicMode.allCases[index]
                self.onChange?(self.style)
            })
            row.addArrangedSubview(caption("强度"))
            row.addArrangedSubview(segmented(labels: ["低", "中", "高"],
                                             selected: style.mosaicStrength < 0.35 ? 0 : (style.mosaicStrength < 0.7 ? 1 : 2)) { index in
                self.style.mosaicStrength = [0.2, 0.5, 0.85][index]
                self.onChange?(self.style)
            })

        case .text:
            row.addArrangedSubview(toggle("B", on: style.bold, bold: true) { on in
                self.style.bold = on
                self.onChange?(self.style)
            })
            row.addArrangedSubview(toggle("I", on: style.italic) { on in
                self.style.italic = on
                self.onChange?(self.style)
            })
            row.addArrangedSubview(fontPopup())
            row.addArrangedSubview(sizePopup())
            row.addArrangedSubview(segmented(labels: ["左", "中", "右"],
                                             selected: TextAlignmentOption.allCases.firstIndex(of: style.alignment) ?? 0) { index in
                self.style.alignment = TextAlignmentOption.allCases[index]
                self.onChange?(self.style)
            })

        case .select:
            return nil
        }
        return row
    }

    private func makeArrowShapeRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 2
        for head in ArrowHead.allCases {
            let button = ArrowShapeButton(head: head, tint: NSColor(srgbRed: CGFloat(style.color.red),
                                                                    green: CGFloat(style.color.green),
                                                                    blue: CGFloat(style.color.blue),
                                                                    alpha: 1))
            button.isChosen = head == style.arrowHead
            button.onTap = { [weak self] in
                guard let self else { return }
                self.style.arrowHead = head
                self.onChange?(self.style)
            }
            row.addArrangedSubview(button)
        }
        return row
    }

    // MARK: - 控件

    private func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func widthControl() -> NSView {
        segmented(labels: ["1", "2", "3", "5"],
                  selected: [1, 2, 3, 5].firstIndex(of: Int(style.lineWidth)) ?? 2) { index in
            self.style.lineWidth = Double([1, 2, 3, 5][index])
            self.onChange?(self.style)
        }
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
        popup.widthAnchor.constraint(equalToConstant: 72).isActive = true
        popup.onSelect = { [weak self] index in
            guard let self, index >= 0, index < Self.fonts.count else { return }
            self.style.fontName = Self.fonts[index].1
            self.onChange?(self.style)
        }
        return popup
    }

    private func sizePopup() -> NSPopUpButton {
        let popup = PopupButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 10)
        let sizes = [8, 9, 10, 12, 14, 16, 20, 24, 28, 36, 48]
        popup.addItems(withTitles: sizes.map { "\($0)" })
        if let index = sizes.firstIndex(where: { abs(Double($0) - style.fontSize) < 0.5 }) {
            popup.selectItem(at: index)
        } else {
            popup.addItem(withTitle: String(format: "%.1f", style.fontSize))
            popup.selectItem(at: sizes.count)
        }
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(equalToConstant: 56).isActive = true
        popup.onSelect = { [weak self] index in
            guard let self else { return }
            let title = popup.titleOfSelectedItem ?? "16"
            if let value = Double(title) {
                self.style.fontSize = value
                self.onChange?(self.style)
            }
        }
        return popup
    }

    private func segmented(labels: [String], selected: Int, onChange: @escaping (Int) -> Void) -> NSSegmentedControl {
        let control = SegmentControl(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        control.segmentStyle = .rounded
        control.selectedSegment = selected
        control.controlSize = .small
        control.font = .systemFont(ofSize: 10)
        control.onChange = onChange
        control.target = control
        control.action = #selector(SegmentControl.changed)
        return control
    }

    private func toggle(_ title: String, on: Bool, bold: Bool = false, onChange: @escaping (Bool) -> Void) -> NSButton {
        let button = ToggleButton(title: title, target: nil, action: nil)
        button.setButtonType(.toggle)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = bold ? .boldSystemFont(ofSize: 10) : .systemFont(ofSize: 10)
        button.state = on ? .on : .off
        button.onChange = onChange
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

private final class SwatchButton: NSButton {

    let color: RGBAColor
    var onTap: (() -> Void)?
    var isChosen = false {
        didSet { refresh() }
    }

    init(color: RGBAColor) {
        self.color = color
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 3
        layer?.backgroundColor = NSColor(srgbRed: CGFloat(color.red),
                                         green: CGFloat(color.green),
                                         blue: CGFloat(color.blue),
                                         alpha: 1).cgColor
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 17).isActive = true
        heightAnchor.constraint(equalToConstant: 17).isActive = true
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
            : NSColor.black.withAlphaComponent(0.15).cgColor
    }

    @objc private func tapped() { onTap?() }
}

/// 箭头头部选择按钮：直接画出该头部的形状，比文字更直观
private final class ArrowShapeButton: NSButton {

    var onTap: (() -> Void)?
    var isChosen = false {
        didSet { refresh() }
    }

    private let head: ArrowHead
    private let tint: NSColor

    init(head: ArrowHead, tint: NSColor) {
        self.head = head
        self.tint = tint
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        image = makeIcon()
        imagePosition = .imageOnly
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
        target = self
        action = #selector(tapped)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func makeIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        return NSImage(size: size, flipped: false) { rect in
            let color = NSColor.labelColor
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

            switch self.head {
            case .solid, .double:
                line([start, CGPoint(x: tip.x - headLength * 0.8, y: y)])
                let path = NSBezierPath()
                path.move(to: tip)
                path.line(to: CGPoint(x: tip.x - headLength, y: y + headWidth / 2))
                path.line(to: CGPoint(x: tip.x - headLength, y: y - headWidth / 2))
                path.close()
                path.fill()
                if self.head == .double {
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

private final class SegmentControl: NSSegmentedControl {
    var onChange: ((Int) -> Void)?
    @objc func changed() { onChange?(selectedSegment) }
}

private final class ToggleButton: NSButton {
    var onChange: ((Bool) -> Void)?
    @objc func changed() { onChange?(state == .on) }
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
