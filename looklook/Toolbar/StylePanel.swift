import AppKit

/// 标注样式面板。排列严格对齐用户 Snipaste 的二级条（2026-12-04 指定）：
/// 从左到右 = 粗细（用圆形大小表达，不写数字）→ 该工具专属参数 → 颜色。
final class StylePanel: NSPanel {

    var onChange: ((AnnotationStyle) -> Void)?
    /// 内容宽度变了（切工具、换字体都会重建内容）：交给会话把二级条重新居中
    var onLayoutSize: ((CGSize) -> Void)?
    /// 点吸管：交给会话进屏幕取色模式，取到的颜色回灌 applyPickedColor
    var onPickColor: (() -> Void)?

    private let tool: AnnotationTool
    private var style: AnnotationStyle
    /// 强制宽度：两行要对齐时由会话层指定，内容按这个宽度重排（不靠事后改窗口）
    private let forcedWidth: CGFloat?
    /// 按内容算出的自然宽度（供会话层先算两行统一宽度）
    private(set) var nativeWidth: CGFloat = 0
    private var swatches: [SwatchButton] = []
    private var morePopover: NSPopover?
    private let root = NSStackView()
    /// 粗细块常驻复用：滚轮一次一格只更新圆点直径，整条面板不重建
    private let thicknessView = ThicknessBlockView()
    private var hasBuiltOnce = false
    /// 自己那份底片判定。主条压黑、副条压白是正常情况，不能共用一份结论
    private var gate = BackdropToneGate()
    /// nil = 还没铺过底片；铺完后记录当前墨色，只有它变了才重建
    private var appliedTone: Bool?
    /// 重建期间屏蔽重入：buildContent → onLayoutSize → 会话重新居中 → applyBackdrop
    private var isRebuilding = false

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

    init(tool: AnnotationTool, style: AnnotationStyle, width: CGFloat? = nil) {
        self.tool = tool
        self.style = style
        self.forcedWidth = width
        super.init(contentRect: CGRect(x: 0, y: 0, width: 320, height: Theme.Metrics.stylePanelHeight),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = CaptureLayer.level(offset: 2)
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
            let initial = CGRect(origin: .zero,
                                 size: CGSize(width: 320, height: Theme.Metrics.stylePanelHeight))
            container = NSView(frame: initial)
            container.wantsLayer = true
            container.layer?.cornerRadius = Theme.Metrics.barRadius
            container.layer?.masksToBounds = true
            container.autoresizingMask = [.width, .height]
            contentView = container

            ToolbarChrome.addBackground(to: container, size: initial.size, backdrop: .popover)

            root.orientation = .horizontal
            root.alignment = .centerY
            root.spacing = Self.itemSpacing
            root.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
            root.translatesAutoresizingMaskIntoConstraints = false

            let border = SoftHairlineBorder(cornerRadius: Theme.Metrics.barRadius)
            border.translatesAutoresizingMaskIntoConstraints = false
            border.autoresizingMask = [.width, .height]
            container.addSubview(border)
            container.addSubview(root)

            NSLayoutConstraint.activate([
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
        for view in root.arrangedSubviews {
            view.removeFromSuperview()
        }
        thicknessView.apply(value: thicknessValue(),
                            limit: AnnotationStyle.maxLineWidth,
                            lineWidthStepped: usesWidthSteps,
                            color: colorNSColor(style.color),
                            animated: hasBuiltOnce)
        hasBuiltOnce = true

        // 编号没有粗细概念（尺寸走滚轮），不摆一个点了没反应的圆点块
        if tool != .number {
            root.addArrangedSubview(makeThicknessGroup())
            root.addArrangedSubview(makeBarSeparator())
        }
        // 画笔和选择没有专属参数：别摆一个空胶囊，那就是一条白条，看着像坏了
        if hasPrimaryControls {
            root.addArrangedSubview(makePrimaryRow())
            root.addArrangedSubview(makeBarSeparator())
        }
        root.addArrangedSubview(makeColorArea())
        root.addArrangedSubview(makeEyedropperButton())
        root.addArrangedSubview(makeMoreButton())

        root.layoutSubtreeIfNeeded()
        let contentHeight = root.arrangedSubviews.map(\.frame.height).max() ?? 0
        let naturalWidth = ceil(root.fittingSize.width)
        let size = NSSize(width: max(naturalWidth, forcedWidth ?? 0),
                          height: ceil(max(contentHeight + root.edgeInsets.top + root.edgeInsets.bottom,
                                           Theme.Metrics.stylePanelHeight)))
        setContentSize(size)
        nativeWidth = size.width
        onLayoutSize?(size)
        container.frame = CGRect(origin: .zero, size: size)
        root.superview?.layoutSubtreeIfNeeded()
        updateSwatchSelection()
    }

    /// 按第一行的宽度把第二行拉齐
    func applyBackdrop(_ image: NSImage?) {
        let dark: Bool
        if let image {
            dark = gate.resolve(luminance: ToolbarBackdrop.meanLuminance(of: image))
        } else {
            dark = contentView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        contentView?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // 图标与圆点的颜色是构建时解析并烘死的（contentTintColor / layer.backgroundColor），
        // 只翻 appearance 不会回头重设。墨色一变就必须整条重建，并在该外观的上下文里构建，
        // 否则夜间模式下会画出白图标压白玻璃
        if appliedTone != dark, !isRebuilding {
            appliedTone = dark
            isRebuilding = true
            defer { isRebuilding = false }
            if let contentView {
                contentView.effectiveAppearance.performAsCurrentDrawingAppearance { [weak self] in
                    self?.buildContent()
                }
            } else {
                buildContent()
            }
        }
        contentView?.subviews.compactMap { $0 as? ToolbarGlassView }
            .forEach { $0.applyBackdrop(image) }
    }

    func setBarWidth(_ width: CGFloat) {
        guard abs(frame.width - width) > 0.5 else { return }
        var frame = self.frame
        frame.size.width = width
        setFrame(frame, display: true)
        contentView?.frame = CGRect(origin: .zero, size: frame.size)
        root.layoutSubtreeIfNeeded()
    }

    private static let itemSpacing: CGFloat = 6

    private func makeFlexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return spacer
    }

    /// 1pt 竖分隔线
    private func makeBarSeparator() -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.widthAnchor.constraint(equalToConstant: 13).isActive = true
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.Palette.border.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            line.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 22)
        ])
        return holder
    }

    /// 左：粗细块 + 下拉箭头（点开连续滑杆，不新造档位）
    private func makeThicknessGroup() -> NSView {
        let group = NSStackView(views: [thicknessView, makeThicknessDisclosure()])
        group.orientation = .horizontal
        group.alignment = .centerY
        group.spacing = 2
        return group
    }

    private func makeThicknessDisclosure() -> NSButton {
        let button = NSButton()
        button.title = ""
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "调整粗细")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        // 原来是 textSecondary：夜间建出来近白，翻到浅底后只剩 1.4:1，等于看不见
        button.contentTintColor = Theme.Palette.textPrimary
        button.imagePosition = .imageOnly
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 14).isActive = true
        button.heightAnchor.constraint(equalToConstant: 20).isActive = true
        button.target = self
        button.action = #selector(showThicknessSlider(_:))
        return button
    }

    @objc private func showThicknessSlider(_ sender: NSButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        let slider = ValueSlider(value: thicknessValue(),
                                 minValue: 1,
                                 maxValue: AnnotationStyle.maxLineWidth)
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 168).isActive = true
        slider.onChange = { [weak self] value in
            guard let self else { return }
            self.changeThickness(value)
        }
        let holder = NSView()
        holder.addSubview(slider)
        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 12),
            slider.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -12),
            slider.topAnchor.constraint(equalTo: holder.topAnchor, constant: 10),
            slider.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -10)
        ])
        let controller = NSViewController()
        controller.view = holder
        popover.contentViewController = controller
        popover.contentSize = holder.fittingSize
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// 滑杆改粗细：与滚轮共用同一条 lineWidth / strength / fontSize，不是新档位
    private func changeThickness(_ value: Double) {
        switch tool {
        case .mosaic: style.mosaicStrength = value / AnnotationStyle.maxLineWidth
        case .text: style.fontSize = max(10, value * 3)
        default: style.lineWidth = value
        }
        thicknessView.apply(value: thicknessValue(),
                            limit: AnnotationStyle.maxLineWidth,
                            lineWidthStepped: usesWidthSteps,
                            color: colorNSColor(style.color),
                            animated: true)
        onChange?(style)
    }

    /// 该工具在"粗细"和"颜色"之间还有没有专属参数（画笔、选择没有）
    private var hasPrimaryControls: Bool {
        switch tool {
        case .rect, .arrow, .mosaic, .text, .number: return true
        case .pen, .select: return false
        }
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

        case .number:
            row.addArrangedSubview(makeNumberShapes())

        case .select:
            break
        }
        return StyleCapsule.wrap(row)
    }

    /// 编号形状：圆形 / 圆角方形 / 空心圆，三选一
    private func makeNumberShapes() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        for shape in NumberShape.allCases {
            let button = NSButton()
            button.title = ""
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.layer?.borderWidth = 1
            button.layer?.borderColor = (style.numberShape == shape
                                         ? Theme.selectionBlue
                                         : Theme.Palette.border).cgColor
            let symbol: String
            switch shape {
            case .circle: symbol = "circle.fill"
            case .roundedRect: symbol = "square.fill"
            case .hollowCircle: symbol = "circle"
            }
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
            button.contentTintColor = style.numberShape == shape ? Theme.selectionBlue : Theme.Palette.textPrimary
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
            button.heightAnchor.constraint(equalToConstant: 26).isActive = true
            button.target = self
            button.action = #selector(numberShapeTapped(_:))
            button.tag = NumberShape.allCases.firstIndex(of: shape) ?? 0
            stack.addArrangedSubview(button)
        }
        return stack
    }

    @objc private func numberShapeTapped(_ sender: NSButton) {
        let shapes = NumberShape.allCases
        guard sender.tag >= 0, sender.tag < shapes.count else { return }
        let shape = shapes[sender.tag]
        style.numberShape = shape
        applyChange()
    }

    /// 右：8 个常用色 + 「更多」。当前色靠蓝环选中，不放大色块（参考图规矩）
    private func makeColorArea() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 3
        stack.alignment = .centerY

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 0
        row.alignment = .centerY
        let colors = Self.primarySwatches
        var gaps: [NSView] = []
        for (index, color) in colors.enumerated() {
            let swatch = makeSwatch(color, size: Theme.Metrics.swatchSize)
            swatches.append(swatch)
            row.addArrangedSubview(swatch)
            if index < colors.count - 1 {
                let gap = NSView()
                gap.translatesAutoresizingMaskIntoConstraints = false
                gap.widthAnchor.constraint(greaterThanOrEqualToConstant: 6).isActive = true
                gap.setContentHuggingPriority(.init(1), for: .horizontal)
                gap.setContentCompressionResistancePriority(.init(1), for: .horizontal)
                gaps.append(gap)
                row.addArrangedSubview(gap)
            }
        }
        // 所有间隔等宽，多出来的宽度才会被均分，而不是被第一个间隔全吃掉
        for gap in gaps.dropFirst() {
            gap.widthAnchor.constraint(equalTo: gaps[0].widthAnchor).isActive = true
        }
        stack.addArrangedSubview(row)
        stack.setContentHuggingPriority(.init(1), for: .horizontal)
        return stack
    }

    /// 吸管：颜色区右边一个图标按钮，和「更多」同规格
    private func makeEyedropperButton() -> NSButton {
        let picker = NSButton()
        picker.title = ""
        picker.isBordered = false
        picker.wantsLayer = true
        picker.layer?.cornerRadius = Theme.Metrics.barButtonRadius
        picker.layer?.borderWidth = 1
        picker.layer?.borderColor = Theme.Palette.border.cgColor
        picker.image = NSImage(systemSymbolName: "eyedropper.halffull", accessibilityDescription: "取色")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        picker.contentTintColor = Theme.Palette.textPrimary
        picker.imagePosition = .imageOnly
        picker.toolTip = "从屏幕取色（Esc 退出）"
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.widthAnchor.constraint(equalToConstant: 28).isActive = true
        picker.heightAnchor.constraint(equalToConstant: 28).isActive = true
        picker.target = self
        picker.action = #selector(pickColorTapped(_:))
        return picker
    }

    @objc private func pickColorTapped(_ sender: NSButton) {
        onPickColor?()
    }

    /// 取色结果回灌：更新当前色、刷新选中环，并按正常改样式路径通知会话
    func applyPickedColor(_ color: RGBAColor) {
        style.color = color
        updateSwatchSelection()
        applyChange()
    }

    private func makeMoreButton() -> NSButton {
        let more = NSButton()
        more.title = ""
        more.isBordered = false
        more.wantsLayer = true
        more.layer?.cornerRadius = Theme.Metrics.barButtonRadius
        more.layer?.borderWidth = 1
        more.layer?.borderColor = Theme.Palette.border.cgColor
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "更多颜色")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        more.contentTintColor = Theme.Palette.textPrimary
        more.imagePosition = .imageOnly
        more.toolTip = "更多颜色（全部 20 色 / 自定义）"
        more.translatesAutoresizingMaskIntoConstraints = false
        more.widthAnchor.constraint(equalToConstant: 28).isActive = true
        more.heightAnchor.constraint(equalToConstant: 28).isActive = true
        more.target = self
        more.action = #selector(showMoreColors(_:))
        return more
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
        grid.onCustom = { [weak self] color in
            guard let self else { return }
            self.style.color = color
            self.updateSwatchSelection()
            self.applyChange()
        }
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
        // B 用 semibold、I 用 caption，系统按钮按字宽自适应会一大一小；钉成同宽
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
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

    private static let side: CGFloat = Theme.Metrics.thicknessBlockSize
    private let dot = NSView()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.side).isActive = true
        heightAnchor.constraint(equalToConstant: Self.side).isActive = true
        wantsLayer = true
        // 不再用高饱和蓝底 + 红点角标：改成一块半透明玻璃底，和整条玻璃同色系
        layer?.cornerRadius = Theme.Radius.control
        layer?.borderWidth = 1
        toolTip = "滚动滚轮调整粗细"

        dot.wantsLayer = true
        addSubview(dot)

        refreshTone()
        setDot(diameter: 5, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 这块是常驻复用的，颜色不能在建视图那一刻定死：夜间模式建出来是白点白底，
    /// 底片变亮之后整块就成了白纸。每次外观变化重算一遍
    private func refreshTone() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance { [self] in
            let fill = dark ? Theme.Palette.sliderFill : NSColor.black.withAlphaComponent(0.06)
            let border = dark ? Theme.Palette.toolbarActiveBorder : NSColor.black.withAlphaComponent(0.16)
            let ink = dark ? ToolbarTone.inkLight : ToolbarTone.inkDark
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = border.cgColor
            dot.layer?.backgroundColor = ink.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTone()
    }

    /// 构建时可能还没进窗口树，那时 effectiveAppearance 跟的是 App（夜间＝白）；
    /// 进树之后再算一次，确保用的是这一条自己的外观
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshTone()
    }

    func apply(value: Double, limit: Double, lineWidthStepped: Bool, color: NSColor, animated: Bool) {
        refreshTone()
        let diameter: CGFloat
        if lineWidthStepped {
            // 线宽走开方映射：小号的差别看得见，大号也不至于撑满方块
            diameter = AnnotationStyle.dotDiameter(for: value)
        } else {
            diameter = 5 + 17 * CGFloat(max(0, min(1, value / limit)))
        }
        setDot(diameter: diameter, animated: animated)
        _ = color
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
        if isChosen {
            Theme.Palette.accentFill.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                         xRadius: Theme.Metrics.barButtonRadius,
                         yRadius: Theme.Metrics.barButtonRadius).fill()
        }
        path.lineWidth = 1.4
        (isChosen ? NSColor.white : Theme.Palette.textPrimary).setStroke()
        path.stroke()
    }

    @objc private func tapped() { onTap?() }
}

final class SwatchButton: NSButton {

    let color: RGBAColor
    private var fillColor: NSColor = .clear
    var onTap: (() -> Void)?
    var isChosen = false { didSet { refresh() } }

    init(color: RGBAColor, size: CGFloat) {
        self.color = color
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 2
        // 色块改由 draw 绘制：选中时色块要内缩，给外环留出 2pt 间隙
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.borderWidth = 0
        fillColor = NSColor(srgbRed: CGFloat(color.red),
                            green: CGFloat(color.green),
                            blue: CGFloat(color.blue),
                            alpha: 1)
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
        // 选中时色块内缩 2.5pt，外面只留一圈 1pt 浅色环；未选中就是干净的色块
        let inset: CGFloat = isChosen ? 2.5 : 0
        fillColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                     xRadius: 2, yRadius: 2).fill()

        if isChosen {
            NSColor.white.withAlphaComponent(0.9).setStroke()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                    xRadius: 3, yRadius: 3)
            ring.lineWidth = 1
            ring.stroke()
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
    var onCustom: ((RGBAColor) -> Void)?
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

        let custom = NSColorWell()
        custom.translatesAutoresizingMaskIntoConstraints = false
        custom.widthAnchor.constraint(equalToConstant: 22).isActive = true
        custom.heightAnchor.constraint(equalToConstant: 22).isActive = true
        custom.target = self
        custom.action = #selector(customColorChanged(_:))
        let customRow = NSStackView(views: [custom])
        customRow.orientation = .horizontal
        customRow.spacing = 6
        stack.addArrangedSubview(customRow)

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

    @objc private func customColorChanged(_ sender: NSColorWell) {
        guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
        onCustom?(RGBAColor(red: Double(rgb.redComponent),
                            green: Double(rgb.greenComponent),
                            blue: Double(rgb.blueComponent)))
    }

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
        layer?.backgroundColor = isChosen ? Theme.Palette.sliderFill.cgColor : NSColor.clear.cgColor
        layer?.borderWidth = isChosen ? 1 : 0
        layer?.borderColor = isChosen ? Theme.Palette.toolbarActiveBorder.cgColor : NSColor.clear.cgColor
        contentTintColor = Theme.Palette.textPrimary
        layer?.cornerRadius = Theme.Metrics.barButtonRadius
        alphaValue = isChosen ? 1 : 0.82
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
        if isChosen {
            // 只留一层很淡的浅色底托，不再描边、不再投影：跟外槽融在一起才不显生硬
            let track = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                     xRadius: Theme.Metrics.barButtonRadius - 2,
                                     yRadius: Theme.Metrics.barButtonRadius - 2)
            Theme.Palette.sliderSoftFill.setFill()
            track.fill()
        }

        let r = CGRect(x: 5, y: 7, width: 16, height: 14)
        let path: NSBezierPath
        switch kind {
        case .rect: path = NSBezierPath(rect: r)
        case .ellipse: path = NSBezierPath(ovalIn: r)
        }
        path.lineWidth = 1.4
        Theme.Palette.textPrimary.setStroke()
        path.stroke()
    }

    @objc private func tapped() { onTap?() }
}


/// 分段样式外层的白胶囊（参考图第二行中段的浅色容器）
enum StyleCapsule {

    static func wrap(_ content: NSView) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        // 不用不透明纯白：那会把整条玻璃盖死；这里只是一层极淡的微槽
        container.layer?.backgroundColor = Theme.Palette.grooveFill.cgColor
        container.layer?.cornerRadius = Theme.Metrics.barButtonRadius
        container.layer?.masksToBounds = true
        // 之前只写了「内容距上下 4pt」的等式，容器没有自己的高度，
        // 被整行拉满 → 白胶囊顶到面板上下边，看起来就是超出。这里写死 36。
        // 内容 28 + 上下各 2pt = 32，滑块与外槽的间距才是均匀的 2pt
        container.heightAnchor.constraint(equalToConstant: 32).isActive = true
        container.setContentHuggingPriority(.init(999), for: .horizontal)

        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2),
            content.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 2),
            content.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -2)
        ])
        return container
    }
}

/// 带回调的滑杆
private final class ValueSlider: NSSlider {

    var onChange: ((Double) -> Void)?

    init(value: Double, minValue: Double, maxValue: Double) {
        super.init(frame: .zero)
        self.minValue = minValue
        self.maxValue = maxValue
        self.doubleValue = value
        target = self
        action = #selector(changed)
        controlSize = .small
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func changed() { onChange?(doubleValue) }
}
