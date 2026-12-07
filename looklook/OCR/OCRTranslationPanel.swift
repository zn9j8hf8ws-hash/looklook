import AppKit

/// 翻译浮层：原文 + 译文 + 复制译文 / 关闭。
///
/// 只负责显示与取词，翻译本身在 `OCRTranslator`。尺寸固定宽、高度按内容收，
/// 位置由截图会话贴着选区算（避让屏幕边缘），面板自己不猜位置。
final class OCRTranslationPanel: NSPanel {

    var onCopy: (() -> Void)?
    var onClose: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private(set) var translationText: String = ""
    private let header = NSTextField(labelWithString: "翻译")
    private let sourceLabel = NSTextField(wrappingLabelWithString: "")
    private let translationView = NSTextView()
    private let scroll = NSScrollView()
    private let copyButton = NSButton(title: "复制译文", target: nil, action: nil)
    private let closeButton = NSButton(title: "关闭", target: nil, action: nil)
    private let settingsButton = NSButton(title: "打开设置", target: nil, action: nil)

    private static let width: CGFloat = 372
    private static let contentWidth: CGFloat = 344

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 220),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        buildContent()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func buildContent() {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = Theme.Radius.panel
        container.layer?.masksToBounds = true

        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = Theme.Palette.elevated.cgColor
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(backdrop)

        let border = HairlineBorder(cornerRadius: Theme.Radius.panel)
        border.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(border)

        header.font = Theme.Typography.section
        header.textColor = .secondaryLabelColor

        sourceLabel.font = Theme.Typography.caption
        sourceLabel.textColor = .secondaryLabelColor
        sourceLabel.maximumNumberOfLines = 3
        sourceLabel.lineBreakMode = .byTruncatingTail

        translationView.isEditable = false
        translationView.isSelectable = true
        translationView.isRichText = false
        translationView.drawsBackground = false
        translationView.font = Theme.Typography.body
        translationView.textContainerInset = NSSize(width: 8, height: 6)
        translationView.isVerticallyResizable = true
        translationView.isHorizontallyResizable = false
        translationView.autoresizingMask = [.width]
        translationView.textContainer?.widthTracksTextView = true

        scroll.documentView = translationView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        scroll.layer?.cornerRadius = Theme.Radius.control

        copyButton.bezelStyle = .rounded
        copyButton.controlSize = .small
        copyButton.target = self
        copyButton.action = #selector(copyTapped)
        closeButton.bezelStyle = .rounded
        closeButton.controlSize = .small
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        settingsButton.bezelStyle = .rounded
        settingsButton.controlSize = .small
        settingsButton.target = self
        settingsButton.action = #selector(settingsTapped)
        settingsButton.isHidden = true

        let buttons = NSStackView(views: [NSView(), settingsButton, closeButton, copyButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [header, sourceLabel, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: container.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            border.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            border.topAnchor.constraint(equalTo: container.topAnchor),
            border.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),

            sourceLabel.widthAnchor.constraint(equalToConstant: Self.contentWidth),
            scroll.widthAnchor.constraint(equalToConstant: Self.contentWidth),
            scroll.heightAnchor.constraint(equalToConstant: 96),
            buttons.widthAnchor.constraint(equalToConstant: Self.contentWidth)
        ])

        contentView = container
        layoutIfNeeded()
        setContentSize(container.fittingSize)
    }

    /// 显示一条翻译；原文最多三行，译文给 96pt 高可滚
    func update(source: String, outcome: OCRTranslationOutcome) {
        translationText = outcome.translated
        header.stringValue = "翻译 · \(outcome.sourceLanguage) → \(outcome.targetLanguage)"
        sourceLabel.stringValue = source
        copyButton.isEnabled = true
        settingsButton.isHidden = true
        translationView.string = outcome.translated
        translationView.scrollToBeginningOfDocument(nil)
        layoutIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    /// 失败态：只有一个原因和一个关闭按钮，不给假译文
    func updateFailure(source: String, message: String) {
        translationText = ""
        header.stringValue = "翻译"
        sourceLabel.stringValue = source
        translationView.string = message
        copyButton.isEnabled = false
        settingsButton.isHidden = !message.contains("语言包")
        layoutIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    @objc private func copyTapped() { onCopy?() }
    @objc private func settingsTapped() { onOpenSettings?() }
    @objc private func closeTapped() { onClose?() }

    override func keyDown(with event: NSEvent) {
        // 面板里没有文本输入，Esc 直接等价「关闭」；不走 cancelOperation 那条链，因为它依赖 interpretKeyEvents
        if event.keyCode == 53 {
            onClose?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }
}
