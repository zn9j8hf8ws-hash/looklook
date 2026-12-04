import AppKit

/// 截图后的图标工具条：只显示图标，无常驻文字标签，无复制按钮（基线 §2.2 / §3.2）。
///
/// 外观走 D-089：macOS 原生毛玻璃底 + 大图标 + 明显分组 + 四态反馈；
/// 高度封顶 44pt，不再靠加高换观感。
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

    static var backdrop: Backdrop = .hud

    static let height: CGFloat = Theme.Metrics.toolbarHeight
    static let padding: CGFloat = 8
    static let itemSpacing: CGFloat = 2
    /// 分隔线所占的总宽度（线本身 1pt，两侧留白凑成 8pt 分组间隔）
    static let separatorWidth: CGFloat = 9

    private let actions: [ToolbarAction]
    private let iconSize: CGFloat
    private var buttons: [ToolbarAction: ToolbarButton] = [:]
    var onAction: ((ToolbarAction) -> Void)?

    init(actions: [ToolbarAction], iconSize: CGFloat) {
        self.actions = actions
        self.iconSize = iconSize
        let size = Self.size(for: actions, iconSize: iconSize)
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
        CGSize(width: max(30, iconSize + 4), height: Theme.Metrics.toolbarButtonSize.height)
    }

    static func size(for actions: [ToolbarAction], iconSize: CGFloat) -> CGSize {
        let button = buttonSize(for: iconSize)
        let separators = CGFloat(separatorCount(for: actions))
        let slots = CGFloat(actions.count) + separators
        let width = padding * 2
            + CGFloat(actions.count) * button.width
            + separators * separatorWidth
            + CGFloat(max(0, slots - 1)) * itemSpacing
        return CGSize(width: ceil(width), height: height)
    }

    /// 分组分隔：按分组编号的真实切换计线，避免多算/少算
    private static func separatorCount(for actions: [ToolbarAction]) -> Int {
        var count = 0
        var previous: Int?
        for action in actions {
            let group = Self.groupIndex(for: action)
            if let previous, previous != group { count += 1 }
            previous = group
        }
        return count
    }

    private func buildContent(size: CGSize) {
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.cornerRadius = Theme.Radius.toolbar
        container.layer?.masksToBounds = true
        container.autoresizingMask = [.width, .height]

        addBackground(to: container, size: size)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Self.itemSpacing
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.padding, bottom: 0, right: Self.padding)
        stack.translatesAutoresizingMaskIntoConstraints = false

        var previousGroup: Int?
        for action in actions {
            let group = Self.groupIndex(for: action)
            if let previousGroup, previousGroup != group {
                stack.addArrangedSubview(makeSeparator())
            }
            previousGroup = group
            let button = makeButton(for: action)
            buttons[action] = button
            stack.addArrangedSubview(button)
        }

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        // 边框画在最上层，避免被按钮盖住；不拦截点击
        let border = BorderOverlay(cornerRadius: Theme.Radius.toolbar)
        border.translatesAutoresizingMaskIntoConstraints = false
        border.autoresizingMask = [.width, .height]
        container.addSubview(border)
        NSLayoutConstraint.activate([
            border.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            border.topAnchor.constraint(equalTo: container.topAnchor),
            border.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        contentView = container
    }

    /// 背景：按 Backdrop 三选一。毛玻璃必须用 behindWindow——工具条窗口自己透明，
    /// withinWindow 拿不到背后的内容，只会得到一块灰。
    private func addBackground(to container: NSView, size: CGSize) {
        switch Self.backdrop {
        case .hud, .popover:
            let effect = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
            effect.material = Self.backdrop == .hud ? .hudWindow : .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.autoresizingMask = [.width, .height]
            container.addSubview(effect)

            // 罩一层语义色纱：毛玻璃单独用不够——白底上 .hudWindow 会糊成中灰，
            // 白图标压上去只有 2.4:1。这层纱让"浅色模式=浅底深图标 / 深色模式=深底白图标"成立
            let tint = NSView(frame: CGRect(origin: .zero, size: size))
            tint.wantsLayer = true
            tint.layer?.backgroundColor = Theme.Palette.background.withAlphaComponent(0.70).cgColor
            tint.autoresizingMask = [.width, .height]
            container.addSubview(tint)
        case .elevated:
            container.layer?.backgroundColor = Theme.Palette.elevated.cgColor
            container.layer?.borderWidth = 0
        }
    }

    private static func groupIndex(for action: ToolbarAction) -> Int {
        switch action {
        case .select, .rect, .arrow, .pen, .highlighter, .mosaic, .text, .eraser: return 0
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
        button.target = self
        button.action = #selector(buttonTapped(_:))
        button.tag = ToolbarAction.allCases.firstIndex(of: action) ?? 0
        button.toolTip = action.accessibilityLabel
        button.setAccessibilityLabel(action.accessibilityLabel)
        button.translatesAutoresizingMaskIntoConstraints = false

        let size = Self.buttonSize(for: iconSize)
        button.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        button.heightAnchor.constraint(equalToConstant: size.height).isActive = true

        // 设置里的「图标大小」是按钮内容尺寸，符号按同一比例缩放，保持原有含义
        let config = NSImage.SymbolConfiguration(pointSize: iconSize * Theme.toolbarSymbolScale,
                                                 weight: Theme.toolbarSymbolWeight)
        if let image = NSImage(systemSymbolName: action.symbolName,
                               accessibilityDescription: action.accessibilityLabel)?
            .withSymbolConfiguration(config) {
            button.image = image
        }

        // 本阶段未实现的动作置灰，不做假交互
        button.isEnabled = action.isImplementedInCurrentStage
        button.refreshChrome()
        return button
    }

    /// 分隔线：1pt 线 + 两侧留白，凑成 8pt 分组间隔（原来只有 1pt，四组糊成一片）
    private func makeSeparator() -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.widthAnchor.constraint(equalToConstant: Self.separatorWidth).isActive = true

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.Palette.border.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(line)
        NSLayoutConstraint.activate([
            line.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            line.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 20)
        ])
        return holder
    }

    @objc private func buttonTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < ToolbarAction.allCases.count else { return }
        onAction?(ToolbarAction.allCases[sender.tag])
    }

    /// 当前工具高亮（不用文字标签，只换底色与图标色）
    func updateActiveAction(_ action: ToolbarAction?) {
        for (item, button) in buttons {
            button.isActiveTool = (item == action)
        }
    }

    /// 按钮在屏幕坐标中的位置，供样式面板吸附
    func screenFrame(for action: ToolbarAction) -> CGRect? {
        guard let button = buttons[action], let window = button.window else { return nil }
        let inWindow = button.convert(button.bounds, to: nil)
        return window.convertToScreen(inWindow)
    }
}

/// 1px 边框层，不吃鼠标事件
private final class BorderOverlay: NSView {
    private let radius: CGFloat

    init(cornerRadius: CGFloat) {
        self.radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 双色发丝边：外侧压深、内侧提亮。单一颜色的 1px 边在饱和底色上必然有一侧失守
    /// （黑边压红底只有 2.4:1，白边压白底为 0），双环让任意底色至少有一侧过 3:1
    override func draw(_ dirtyRect: NSRect) {
        let outer = bounds.insetBy(dx: 0.5, dy: 0.5)
        let inner = bounds.insetBy(dx: 1.5, dy: 1.5)

        NSColor.black.withAlphaComponent(0.38).setStroke()
        let outerPath = NSBezierPath(roundedRect: outer, xRadius: radius - 0.5, yRadius: radius - 0.5)
        outerPath.lineWidth = 1
        outerPath.stroke()

        NSColor.white.withAlphaComponent(0.30).setStroke()
        let innerPath = NSBezierPath(roundedRect: inner, xRadius: radius - 1.5, yRadius: radius - 1.5)
        innerPath.lineWidth = 1
        innerPath.stroke()
    }
}
