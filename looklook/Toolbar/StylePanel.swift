import AppKit

/// 标注样式面板：每个工具一套控件，同一时刻只开一个，吸附在对应工具图标下方（基线 §4.4）。
final class StylePanel: NSPanel {

    var onChange: ((AnnotationStyle) -> Void)?

    private let tool: AnnotationTool
    private var style: AnnotationStyle
    private var swatches: [SwatchButton] = []

    private static let palette: [RGBAColor] = [
        RGBAColor(red: 1, green: 0.23, blue: 0.19),
        RGBAColor(red: 1, green: 0.58, blue: 0.0),
        RGBAColor(red: 1, green: 0.84, blue: 0.0),
        RGBAColor(red: 0.20, green: 0.78, blue: 0.35),
        RGBAColor(red: 0.184, green: 0.596, blue: 0.965),
        RGBAColor(red: 0.12, green: 0.12, blue: 0.13)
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

    // MARK: - 布局

    private func buildContent() {
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        root.translatesAutoresizingMaskIntoConstraints = false

        root.addArrangedSubview(makeColorRow())
        if let second = makeToolRow() {
            root.addArrangedSubview(second)
        }

        effect.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            root.topAnchor.constraint(equalTo: effect.topAnchor),
            root.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])
        contentView = effect

        effect.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        setContentSize(NSSize(width: ceil(size.width), height: ceil(size.height)))
        updateSwatchSelection()
    }

    private func makeColorRow() -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6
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
        well.widthAnchor.constraint(equalToConstant: 24).isActive = true
        well.heightAnchor.constraint(equalToConstant: 20).isActive = true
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
        row.spacing = 8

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
            row.addArrangedSubview(segmented(labels: ["实心", "空心", "细线"],
                                             selected: ArrowHead.allCases.firstIndex(of: style.arrowHead) ?? 0) { index in
                self.style.arrowHead = ArrowHead.allCases[index]
                self.onChange?(self.style)
            })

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
            row.addArrangedSubview(caption("字号"))
            row.addArrangedSubview(segmented(labels: ["12", "16", "20", "28"],
                                             selected: [12, 16, 20, 28].firstIndex(of: Int(style.fontSize)) ?? 1) { index in
                self.style.fontSize = [12, 16, 20, 28][index]
                self.onChange?(self.style)
            })
            row.addArrangedSubview(toggle("B", on: style.bold) { on in
                self.style.bold = on
                self.onChange?(self.style)
            })
            row.addArrangedSubview(toggle("I", on: style.italic) { on in
                self.style.italic = on
                self.onChange?(self.style)
            })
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

    private func toggle(_ title: String, on: Bool, onChange: @escaping (Bool) -> Void) -> NSButton {
        let button = ToggleButton(title: title, target: nil, action: nil)
        button.setButtonType(.toggle)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 10)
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
        layer?.cornerRadius = 4
        layer?.backgroundColor = NSColor(srgbRed: CGFloat(color.red),
                                         green: CGFloat(color.green),
                                         blue: CGFloat(color.blue),
                                         alpha: 1).cgColor
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 18).isActive = true
        heightAnchor.constraint(equalToConstant: 18).isActive = true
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
            : NSColor.black.withAlphaComponent(0.12).cgColor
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
