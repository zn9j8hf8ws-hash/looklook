import AppKit

/// 截图后的工具条（第一行）：浅色毛玻璃、大圆角、图标式按钮。
///
/// D-115（2026-12-05 参考图改造）：结构改为
/// `[当前工具 ▾] | 箭头 画笔 马赛克 文字 | 撤销 重做 | 关闭 贴图 保存 复制 … 更多`
/// 长截图 / 录屏 / 文字识别收进最右侧「更多」，不再各占一个图标位。
/// 高度、圆角、图标尺寸统一走 `Theme.Metrics`，与第二行属性条等高同宽。
final class CaptureToolbarPanel: NSPanel {

    /// 背景材质。默认值由 P2 的三背景实测决定，别凭观感改。
    enum Backdrop {
        /// 系统 HUD 材质（偏深，任何背景上都稳）
        case hud
        /// popover 材质（跟随浅深色）
        case popover
        /// 不用毛玻璃，直接语义色实心底（降级方案）
        case elevated
    }

    static var backdrop: Backdrop = .popover

    static let height: CGFloat = Theme.Metrics.toolbarHeight
    static let padding: CGFloat = 10
    static let itemSpacing: CGFloat = 6
    /// 分隔线所占的总宽度（线本身 1pt，两侧留白凑成 8pt 分组间隔）
    static let separatorWidth: CGFloat = 13

    /// 第一行四组（2026-12-06 用户定稿）：
    /// 笔｜区域手段｜一次性动作｜结果。组间竖线分开，撤销/重做/关闭/复制不再上条（⌘Z、Esc、双击代替）
    static let toolGroup: [ToolbarAction] = [.rect, .arrow, .pen, .text]
    static let markGroup: [ToolbarAction] = [.mosaic, .number]
    static let actionGroup: [ToolbarAction] = [.scrollCapture, .record]
    static let resultGroup: [ToolbarAction] = [.pin, .save]
    /// 第一行所有按钮（按显示顺序拉平，供宽度计算与回归测试）
    static let inlineTools: [ToolbarAction] = toolGroup + markGroup + actionGroup + resultGroup
    static let inlineResults: [ToolbarAction] = []
    /// 收进「更多」的低频功能
    static let moreActions: [ToolbarAction] = [.beautify, .ocr, .colorPick]
    /// 分组：每组之间插一条竖线
    static var groups: [[ToolbarAction]] { [toolGroup, markGroup, actionGroup, resultGroup] }

    private let iconSize: CGFloat
    /// 本次真正画出来的内联工具（顺序由外观设置决定，已过滤隐藏项）
    private let inlineActions: [ToolbarAction]
    private let showsSelector: Bool
    private var buttons: [ToolbarAction: ToolbarButton] = [:]
    private let selector = ToolSelectorButton()
    private let stack = NSStackView()
    /// 当前工具的浅灰底：整块一个视图，切换时在按钮之间滑动，而不是每个按钮各闪一下
    private let highlight = NSView()
    private var container: NSView?
    /// 分隔线：深底模式要整体换成浅色，得留着引用
    private var separatorLines: [NSView] = []

    var onAction: ((ToolbarAction) -> Void)?
    /// 通过左侧选择块切换工具（与点图标走同一条分发）
    var onToolSelect: ((ToolbarAction) -> Void)?

    init(actions: [ToolbarAction], iconSize: CGFloat, includeSelector: Bool = true) {
        self.iconSize = iconSize
        self.inlineActions = Self.inlineList(from: actions)
        self.showsSelector = includeSelector
        let size = Self.size(for: actions, iconSize: iconSize, includeSelector: includeSelector)
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        buildContent(size: size)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func buttonSize(for iconSize: CGFloat) -> CGSize {
        CGSize(width: max(30, iconSize + 6), height: Theme.Metrics.toolbarButtonSize.height)
    }

    /// 只保留会在第一行出现的工具，顺序按传入的来（未知/更多里的动作直接丢掉）
    static func inlineList(from actions: [ToolbarAction]) -> [ToolbarAction] {
        let allowed = Set(inlineTools)
        return actions.filter { allowed.contains($0) }
    }

    /// 相邻两个工具跨组才画竖线，外加「最右一条」和「选择块后一条」。
    /// 默认顺序下应恰好是 5 条，和定稿版一致（有测试钉住）。
    static func separators(for inline: [ToolbarAction], includeSelector: Bool) -> Int {
        guard !inline.isEmpty else { return includeSelector ? 1 : 0 }
        var count = includeSelector ? 1 : 0
        for pair in zip(inline, inline.dropFirst()) where layoutGroup(for: pair.0) != layoutGroup(for: pair.1) {
            count += 1
        }
        return count + 1   // 「更多」前面那条
    }

    private static func layoutGroup(for action: ToolbarAction) -> Int {
        if toolGroup.contains(action) { return 0 }
        if markGroup.contains(action) { return 1 }
        if actionGroup.contains(action) { return 2 }
        if resultGroup.contains(action) { return 3 }
        return 4
    }

    /// 第一行自然宽度：选择块 + 各组按钮 + 更多 + 竖线
    static func size(for actions: [ToolbarAction], iconSize: CGFloat, includeSelector: Bool = true) -> CGSize {
        // 空列表是「按默认工具条算宽度」的旧约定（二级条收起时用来还原第一行）
        let inline = actions.isEmpty ? inlineTools : inlineList(from: actions)
        let button = buttonSize(for: iconSize).width
        let selectorWidth = includeSelector ? Theme.Metrics.toolSelectorSize.width : 0
        let moreWidth = Theme.Metrics.toolbarButtonSize.width
        let itemSpacing = Self.itemSpacing
        let lines = CGFloat(separators(for: inline, includeSelector: includeSelector))
        let items = selectorWidth + CGFloat(inline.count) * button + moreWidth
        // 子视图 = 选择块 + 按钮 + 分隔线 + 弹性空隙 + 更多
        let subviews = (includeSelector ? 1 : 0) + inline.count + Int(lines) + 2
        let gaps = CGFloat(max(0, subviews - 1)) * itemSpacing
        let width = padding * 2 + items + lines * separatorWidth + gaps
        return CGSize(width: ceil(width), height: height)
    }

    private func buildContent(size: CGSize) {
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.cornerRadius = Theme.Metrics.barRadius
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.width, .height]
        self.container = container

        ToolbarChrome.addBackground(to: container, size: size, backdrop: Self.backdrop)
        // 玻璃自己判完明暗再回调：不管是会话铺底还是离屏自检铺底，图标都跟着一起翻
        (container.subviews.compactMap { $0 as? ToolbarGlassView }).forEach { glass in
            glass.onToneResolved = { [weak self] dark in self?.applyTone(dark) }
        }

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Self.itemSpacing
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.padding, bottom: 0, right: Self.padding)
        stack.translatesAutoresizingMaskIntoConstraints = false

        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = Theme.Metrics.barButtonRadius
        highlight.layer?.backgroundColor = Theme.Palette.toolbarActiveFill.cgColor
        highlight.layer?.borderWidth = 1
        highlight.layer?.borderColor = Theme.Palette.toolbarActiveBorder.cgColor
        highlight.alphaValue = 0
        container.addSubview(highlight)

        stack.addArrangedSubview(selector)
        selector.isHidden = !showsSelector
        selector.target = self
        selector.action = #selector(selectToolTapped)

        // 顺序来自设置：相邻工具跨组才加线，用户把同组工具排在一起就不会出现双线
        if showsSelector && !inlineActions.isEmpty {
            stack.addArrangedSubview(makeSeparator())
        }
        var previous: ToolbarAction?
        for action in inlineActions {
            if let previous, Self.layoutGroup(for: previous) != Self.layoutGroup(for: action) {
                stack.addArrangedSubview(makeSeparator())
            }
            stack.addArrangedSubview(makeButton(for: action))
            previous = action
        }
        if showsSelector || !inlineActions.isEmpty {
            stack.addArrangedSubview(makeSeparator())
        }

        // 弹性空隙：两行要求同宽，宽出来的部分放在最后，让「更多」贴右边
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        stack.addArrangedSubview(spacer)
        stack.addArrangedSubview(makeMoreButton())

        // 边框先加、按钮后加：圆角弧线不能被蓝块压住，也不能反过来压在蓝块上
        let border = SoftHairlineBorder(cornerRadius: Theme.Metrics.barRadius)
        border.translatesAutoresizingMaskIntoConstraints = false
        border.autoresizingMask = [.width, .height]
        container.addSubview(border)
        NSLayoutConstraint.activate([
            border.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            border.topAnchor.constraint(equalTo: container.topAnchor),
            border.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        contentView = container
    }

    /// 按第二行的宽度把第一行拉齐；内容靠弹性空隙吸收多出来的宽度
    func setBarWidth(_ width: CGFloat) {
        guard abs(frame.width - width) > 0.5 else { return }
        var frame = self.frame
        frame.size.width = width
        setFrame(frame, display: true)
        container?.frame = CGRect(origin: .zero, size: frame.size)
        stack.layoutSubtreeIfNeeded()
    }

    private static func groupIndex(for action: ToolbarAction) -> Int {
        switch action {
        case .select, .rect, .arrow, .pen, .highlighter, .mosaic, .text, .number, .beautify, .colorPick, .eraser: return 0
        case .scrollCapture, .ocr, .record: return 1
        case .undo, .redo: return 2
        case .close, .pin, .save, .copy: return 3
        }
    }

    private func makeButton(for action: ToolbarAction) -> ToolbarButton {
        let button = ToolbarButton()
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.wantsLayer = true
        button.layer?.cornerRadius = Theme.Metrics.barButtonRadius
        button.target = self
        button.action = #selector(buttonTapped(_:))
        button.tag = ToolbarAction.allCases.firstIndex(of: action) ?? 0
        // 悬停名称可关：关掉仅去掉气泡，VoiceOver 的名称保留
        button.toolTip = SettingsStore.shared.settings.toolbar.showHoverNames ? action.accessibilityLabel : nil
        button.setAccessibilityLabel(action.accessibilityLabel)
        button.translatesAutoresizingMaskIntoConstraints = false

        let size = Self.buttonSize(for: iconSize)
        button.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        button.heightAnchor.constraint(equalToConstant: size.height).isActive = true

        let config = NSImage.SymbolConfiguration(pointSize: iconSize * Theme.toolbarSymbolScale,
                                                 weight: Theme.toolbarSymbolWeight)
        if action == .scrollCapture {
            button.image = ToolbarGlyph.scrollCapture(pointSize: iconSize * Theme.toolbarSymbolScale * 1.12)
        } else if let image = NSImage(systemSymbolName: action.symbolName,
                                      accessibilityDescription: action.accessibilityLabel)?
            .withSymbolConfiguration(config) {
            button.image = image
        }

        button.isEnabled = action.isImplementedInCurrentStage
        button.refreshChrome()
        buttons[action] = button
        return button
    }

    private func makeMoreButton() -> NSButton {
        let button = ToolbarButton()
        button.isBordered = false
        button.wantsLayer = true
        button.target = self
        button.action = #selector(showMoreMenu(_:))
        button.toolTip = "更多"
        button.setAccessibilityLabel("更多")
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: Theme.Metrics.toolbarButtonSize.width).isActive = true
        button.heightAnchor.constraint(equalToConstant: Theme.Metrics.toolbarButtonSize.height).isActive = true
        let config = NSImage.SymbolConfiguration(pointSize: iconSize * Theme.toolbarSymbolScale,
                                                 weight: Theme.toolbarSymbolWeight)
        button.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "更多")?
            .withSymbolConfiguration(config)
        button.refreshChrome()
        return button
    }

    /// 分隔线：1pt 线 + 两侧留白
    private func makeSeparator() -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.widthAnchor.constraint(equalToConstant: Self.separatorWidth).isActive = true

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.Palette.border.cgColor
        separatorLines.append(line)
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

    // MARK: - 菜单

    @objc private func selectToolTapped() {
        onToolSelect?(.select)
    }

    @objc private func showMoreMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for action in Self.moreActions {
            let item = NSMenuItem(title: action.accessibilityLabel,
                                  action: #selector(moreItemPicked(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            item.isEnabled = action.isImplementedInCurrentStage
            menu.addItem(item)
        }
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: sender.bounds.minY - 4),
                   in: sender)
    }

    @objc private func moreItemPicked(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let action = ToolbarAction(rawValue: raw) else { return }
        onToolSelect?(action)
    }

    // MARK: - 状态

    private var currentToolAction: ToolbarAction?

    @objc private func buttonTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < ToolbarAction.allCases.count else { return }
        onAction?(ToolbarAction.allCases[sender.tag])
    }

    /// 当前工具高亮：第一行只高亮 4 个内联工具；其它工具体现在左侧选择块上
    func updateActiveAction(_ action: ToolbarAction?) {
        currentToolAction = action
        // 高亮由整块胶囊表达，按钮自己不再填色，否则会看到"两块灰"错位
        for (item, button) in buttons {
            // 长截图/录屏/贴图/保存是一次性动作：点完就执行，不能留成"正在使用"
            button.isActiveTool = item.isToolLike && item == action
        }
        selector.isActive = false
        container?.layoutSubtreeIfNeeded()
        if !positionHighlight(animated: true) {
            // 面板刚建、还没布局时拿不到 frame：下一轮主线程再摆一次
            DispatchQueue.main.async { [weak self] in
                self?.container?.layoutSubtreeIfNeeded()
                _ = self?.positionHighlight(animated: false)
            }
        }
    }

    /// 把胶囊移到当前工具下面。返回 false 表示这一轮拿不到有效 frame。
    @discardableResult
    private func positionHighlight(animated: Bool) -> Bool {
        // 减弱动态效果：直接落位，不做滑动和回弹
        let animated = animated && !AppearanceRuntime.isReduceMotionOn
        guard let container else { return false }
        var target: NSView?
        if let action = currentToolAction {
            if action == .select {
                target = showsSelector ? selector : nil
            } else {
                target = buttons[action]
            }
        }
        guard let target, !target.frame.isEmpty else {
            if highlight.alphaValue != 0 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.16
                    highlight.animator().alphaValue = 0
                }
            }
            return false
        }

        let rect = container.convert(target.bounds, from: target)
        if rect.width < 1 || rect.height < 1 { return false }
        highlight.isHidden = false
        if highlight.alphaValue < 1 {
            highlight.frame = rect
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                highlight.animator().alphaValue = 1
            }
            return true
        }
        if abs(highlight.frame.minX - rect.minX) < 0.5,
           abs(highlight.frame.width - rect.width) < 0.5 { return true }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                highlight.animator().frame = rect
            }
            // 落位时轻轻"吸"一下：只有 6% 的缩放，不弹跳，多了就成玩具
            let pulse = CABasicAnimation(keyPath: "transform.scale")
            pulse.fromValue = 0.94
            pulse.toValue = 1
            pulse.duration = 0.26
            pulse.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            highlight.layer?.add(pulse, forKey: "pulse")
        } else {
            highlight.frame = rect
        }
        return true
    }

    /// 铺真实模糊底：截图会话已经冻结了画面，裁工具条这一块模糊后铺进来
    func applyBackdrop(_ image: NSImage?) {
        container?.subviews.compactMap { $0 as? ToolbarGlassView }.forEach { $0.applyBackdrop(image) }
        applyBackdropTone()
    }

    /// 底片判定为深底时，整条内容切成浅色方案：图标、分隔线、选中胶囊
    private func applyBackdropTone() {
        applyTone(BackdropToneState.shared.isDarkBackdrop)
    }

    private func applyTone(_ dark: Bool) {
        // 动态色（textPrimary / border / disabledText）都跟着 appearance 走，切一次全条一起翻
        container?.appearance = dark ? NSAppearance(named: .darkAqua) : nil
        buttons.values.forEach { $0.lightContent = dark }
        selector.lightContent = dark
        buttons.values.forEach { $0.refreshChrome() }
        selector.refreshChrome()

        highlight.layer?.backgroundColor = (dark ? ToolbarTone.pillFill : Theme.Palette.toolbarActiveFill).cgColor
        highlight.layer?.borderColor = (dark ? ToolbarTone.pillBorder : Theme.Palette.toolbarActiveBorder).cgColor
        highlight.layer?.borderWidth = dark ? 0.5 : 1
        for line in separatorLines {
            line.layer?.backgroundColor = (dark ? ToolbarTone.separatorLight : Theme.Palette.border).cgColor
        }
    }

    /// 按钮在屏幕坐标中的位置，供样式面板吸附
    func screenFrame(for action: ToolbarAction) -> CGRect? {
        guard let button = buttons[action], let window = button.window else { return nil }
        let inWindow = button.convert(button.bounds, to: nil)
        return window.convertToScreen(inWindow)
    }
}

/// 第一行最左的工具菜单按钮：只有一个下拉箭头，不再占一块蓝底。
/// 点开是「选择 / 矩形 / 箭头 / 画笔 / 马赛克 / 文字」，其余工具仍然在第一行常驻。
final class ToolSelectorButton: NSButton {

    var isActive = false {
        didSet { refreshChrome() }
    }

    /// 深底模式：箭头图标改浅色
    var lightContent = false {
        didSet { refreshChrome() }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        title = ""
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: "切换工具")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        contentTintColor = Theme.Palette.textPrimary
        toolTip = "切换工具"
        setAccessibilityLabel("切换工具")
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Theme.Metrics.toolSelectorSize.width).isActive = true
        heightAnchor.constraint(equalToConstant: Theme.Metrics.toolSelectorSize.height).isActive = true
        (cell as? NSButtonCell)?.highlightsBy = []
        refreshChrome()
    }

    func refreshChrome() {
        // 选中底交给工具条上的滑动胶囊，这里永远透明
        layer?.cornerRadius = Theme.Metrics.barButtonRadius
        layer?.backgroundColor = NSColor.clear.cgColor
        contentTintColor = lightContent ? ToolbarTone.inkLight : Theme.Palette.textPrimary
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// 两行工具条共用的底：毛玻璃 + 语义色纱 + 细边
enum ToolbarChrome {

    static func addBackground(to container: NSView,
                              size: CGSize,
                              backdrop: CaptureToolbarPanel.Backdrop) {
        switch backdrop {
        case .hud, .popover:
            let glass = ToolbarGlassView(frame: CGRect(origin: .zero, size: size),
                                         radius: Theme.Metrics.barRadius,
                                         material: backdrop == .hud ? .fullScreenUI : .popover)
            glass.autoresizingMask = [.width, .height]
            container.addSubview(glass)
        case .elevated:
            container.layer?.backgroundColor = Theme.Palette.elevated.cgColor
            container.layer?.borderWidth = 0
        }
    }
}


/// 浅色工具条用的单层细边（已有 HairlineBorder 是深色 HUD 用的双色边，压在浅底上会发黑）
final class SoftHairlineBorder: NSView {

    private let radius: CGFloat

    init(cornerRadius: CGFloat) {
        self.radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        Theme.Palette.border.setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: radius, yRadius: radius)
        path.lineWidth = 1
        path.stroke()
    }
}
