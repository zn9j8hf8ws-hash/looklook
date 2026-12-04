import AppKit

/// 截图后的图标工具条：只显示图标，无常驻文字标签，无复制按钮（基线 §2.2 / §3.2）。
final class CaptureToolbarPanel: NSPanel {

    static let height: CGFloat = 40
    static let padding: CGFloat = 6
    static let itemSpacing: CGFloat = 1

    private let actions: [ToolbarAction]
    private let iconSize: CGFloat
    private var buttons: [ToolbarAction: NSButton] = [:]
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

    static func size(for actions: [ToolbarAction], iconSize: CGFloat) -> CGSize {
        let buttonWidth = buttonWidth(for: iconSize)
        let separators = separatorCount(for: actions)
        let elements = actions.count + separators
        let width = padding * 2
            + CGFloat(actions.count) * buttonWidth
            + CGFloat(separators) * 11
            + CGFloat(max(0, elements - 1)) * itemSpacing
        return CGSize(width: ceil(width), height: height)
    }

    private static func buttonWidth(for iconSize: CGFloat) -> CGFloat {
        iconSize + 12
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
        let effect = NSView(frame: CGRect(origin: .zero, size: size))
        effect.wantsLayer = true
        effect.layer?.backgroundColor = Theme.toolbarBackground.cgColor
        effect.layer?.cornerRadius = Theme.toolbarCornerRadius
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = Theme.toolbarBorder.cgColor
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]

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

        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])
        contentView = effect
    }

    private static func groupIndex(for action: ToolbarAction) -> Int {
        switch action {
        case .select, .rect, .arrow, .pen, .highlighter, .mosaic, .text, .eraser: return 0
        case .scrollCapture, .ocr, .record: return 1
        case .undo, .redo: return 2
        case .close, .pin, .save, .copy: return 3
        }
    }

    private func makeButton(for action: ToolbarAction) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = Theme.toolbarIconColor
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.target = self
        button.action = #selector(buttonTapped(_:))
        button.tag = ToolbarAction.allCases.firstIndex(of: action) ?? 0
        button.toolTip = action.accessibilityLabel
        button.setAccessibilityLabel(action.accessibilityLabel)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: Self.buttonWidth(for: iconSize)).isActive = true
        button.heightAnchor.constraint(equalToConstant: iconSize + 8).isActive = true

        let config = NSImage.SymbolConfiguration(pointSize: iconSize * Theme.toolbarSymbolScale,
                                                 weight: Theme.toolbarSymbolWeight)
        if action == .text {
            button.image = nil
            button.title = "T"
            button.font = .systemFont(ofSize: iconSize * 0.86, weight: .regular)
            button.contentTintColor = Theme.toolbarIconColor
        } else if let image = NSImage(systemSymbolName: action.symbolName, accessibilityDescription: action.accessibilityLabel)?
            .withSymbolConfiguration(config) {
            button.image = image
        }

        // 本阶段未实现的动作置灰，不做假交互
        button.isEnabled = action.isImplementedInCurrentStage
        button.alphaValue = action.isImplementedInCurrentStage ? 1.0 : Theme.toolbarDisabledAlpha
        return button
    }

    private func makeSeparator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 11).isActive = true
        box.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return box
    }

    @objc private func buttonTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < ToolbarAction.allCases.count else { return }
        onAction?(ToolbarAction.allCases[sender.tag])
    }

    /// 当前工具高亮（不用文字标签，只换色与底色）
    func updateActiveAction(_ action: ToolbarAction?) {
        for (item, button) in buttons {
            let active = item == action
            button.contentTintColor = active ? Theme.toolbarActiveIcon : Theme.toolbarIconColor
            if item == .text, button.title.isEmpty == false {
                button.attributedTitle = NSAttributedString(string: "T", attributes: [
                    .foregroundColor: active ? Theme.toolbarActiveIcon : Theme.toolbarIconColor,
                    .font: NSFont.systemFont(ofSize: iconSize * 0.86, weight: .regular)
                ])
            }
            button.layer?.backgroundColor = active ? Theme.selectionBlue.cgColor : NSColor.clear.cgColor
        }
    }

    /// 按钮在屏幕坐标中的位置，供样式面板吸附
    func screenFrame(for action: ToolbarAction) -> CGRect? {
        guard let button = buttons[action], let window = button.window else { return nil }
        let inWindow = button.convert(button.bounds, to: nil)
        return window.convertToScreen(inWindow)
    }
}
