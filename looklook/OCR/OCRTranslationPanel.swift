import AppKit

/// 翻译浮层：原文 + 译文 + 复制译文 / 关闭。
///
/// 只负责显示与取词，翻译本身在 `OCRTranslator`。尺寸固定宽、高度按内容收，
/// 位置由截图会话贴着选区算（避让屏幕边缘），面板自己不猜位置。
final class OCRTranslationPanel: NSPanel, NSTextFieldDelegate {

    var onCopy: (() -> Void)?
    /// 原文改完 1.5 秒没再动，就把新文本交给会话重译
    var onEditSource: ((String) -> Void)?
    var onClose: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private(set) var translationText: String = ""
    private let header = NSTextField(labelWithString: "翻译")
    /// 原文既是展示区也是编辑区：单段译文时可直接改错字，停手 1.5 秒自动重译。
    /// 用 NSTextField 而不是 NSTextView：这个浮层高度是靠 fittingSize 收出来的，
    /// NSTextView 在 Auto Layout 里算不准高度（译文区那个 0 高度的坑就是这么来的）。
    private let sourceLabel: NSTextField = {
        let field = NSTextField()
        field.isEditable = false
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.Typography.caption
        field.textColor = .secondaryLabelColor
        field.maximumNumberOfLines = 3
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        return field
    }()
    private var editTimer: Timer?
    private let translationView = NSTextView()
    private let scroll = NSScrollView()
    private let copyButton = NSButton(title: "复制译文", target: nil, action: nil)
    private let closeButton = NSButton(title: "关闭", target: nil, action: nil)
    private let settingsButton = NSButton(title: "打开设置", target: nil, action: nil)

    /// 译文区高度：单段 96pt 够看；多段对照要更高的窗口，否则每段都得滚
    /// 必须用真的 `scroll` 去建这条约束——之前拿一个临时 `NSScrollView()` 建约束，
    /// 约束的第一项挂在临时视图上，加进布局后译文区高度算成 0，失败提示整块看不见。
    private var scrollHeight: NSLayoutConstraint!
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
        let container = TranslationContainerView()
        container.onAppearanceChange = { [weak self] in self?.refreshFieldFill() }
        container.wantsLayer = true
        container.layer?.cornerRadius = Theme.Radius.panel
        container.layer?.masksToBounds = true

        // 背景色必须按面板自己的外观实时取：创建时若外面正处在亮色上下文（如亮底片工具条），
        // 烘死的颜色会和深色外观下的白字对不上，变成白字白底。
        let backdrop = TranslationBackdropView()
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
        sourceLabel.lineBreakMode = .byWordWrapping
        sourceLabel.delegate = self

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
        scroll.layer?.cornerRadius = Theme.Radius.control
        refreshFieldFill()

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

        scrollHeight = scroll.heightAnchor.constraint(equalToConstant: 96)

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
            scrollHeight,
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
        sourceLabel.isHidden = false
        setSourceEditable(true)
        // 重译回来的文本就是输入框里那串，别回写，否则光标会跳回开头
        if sourceLabel.stringValue != source { sourceLabel.stringValue = source }
        copyButton.isEnabled = true
        settingsButton.isHidden = true
        translationView.string = outcome.translated
        translationView.scrollToBeginningOfDocument(nil)
        layoutIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    /// 一段原文、一段译文交替显示（行间插译文）。
    ///
    /// 为什么不用一张大文本框把原文译文混在一起：混排之后复制会连原文一起带走。
    /// 这里译文单独存 `translationText`，「复制译文」拿到的仍然只有译文。
    func update(pairs: [(source: String, translated: String)],
                sourceLanguage: String, targetLanguage: String) {
        translationText = pairs.map(\.translated).joined(separator: "\n\n")
        header.stringValue = pairs.count > 1
            ? "翻译 · \(sourceLanguage) → \(targetLanguage) · \(pairs.count) 段"
            : "翻译 · \(sourceLanguage) → \(targetLanguage)"
        sourceLabel.isHidden = true
        setSourceEditable(false)
        sourceLabel.stringValue = ""
        translationView.textStorage?.setAttributedString(Self.bilingual(pairs))
        copyButton.isEnabled = !translationText.isEmpty
        settingsButton.isHidden = true
        scrollHeight.constant = pairs.count > 1 ? 220 : 96
        translationView.scrollToBeginningOfDocument(nil)
        layoutIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    /// 原文用次要色小字，译文用正文字号；空译文（翻译失败那一段）不留空行
    private static func bilingual(_ pairs: [(source: String, translated: String)]) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let sourceAttrs: [NSAttributedString.Key: Any] = [
            .font: Theme.Typography.caption,
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let translatedAttrs: [NSAttributedString.Key: Any] = [
            .font: Theme.Typography.body,
            .foregroundColor: NSColor.labelColor
        ]
        for (index, pair) in pairs.enumerated() {
            if index > 0 { output.append(NSAttributedString(string: "\n")) }
            output.append(NSAttributedString(string: pair.source + "\n", attributes: sourceAttrs))
            output.append(NSAttributedString(string: pair.translated, attributes: translatedAttrs))
        }
        return output
    }

    /// 等待态：引擎冷启动要几秒到十几秒，先给个「正在翻译…」，别让面板不出声
    func updatePending(source: String) {
        translationText = ""
        header.stringValue = "翻译"
        sourceLabel.isHidden = false
        setSourceEditable(true)
        if sourceLabel.stringValue != source { sourceLabel.stringValue = source }
        translationView.string = "正在翻译…"
        copyButton.isEnabled = false
        settingsButton.isHidden = true
        scrollHeight.constant = 96
        layoutIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    /// 失败态：只有一个原因和一个关闭按钮，不给假译文
    func updateFailure(source: String, message: String) {
        translationText = ""
        header.stringValue = "翻译"
        setSourceEditable(true)
        if sourceLabel.stringValue != source { sourceLabel.stringValue = source }
        translationView.string = message
        copyButton.isEnabled = false
        settingsButton.isHidden = !message.contains("语言包")
        scrollHeight.constant = 96
        layoutIfNeeded()
        setContentSize(contentView?.fittingSize ?? frame.size)
    }

    private func setSourceEditable(_ editable: Bool) {
        sourceLabel.isEditable = editable
        sourceLabel.drawsBackground = editable
        refreshFieldFill()
    }

    /// 原文框与译文区的淡底：深色用淡白、浅色用淡黑，并跟着面板外观重算
    private func refreshFieldFill() {
        let appearance = contentView?.effectiveAppearance ?? effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            let fill = Self.fieldFill(for: appearance)
            scroll.layer?.backgroundColor = fill.cgColor
            sourceLabel.backgroundColor = sourceLabel.drawsBackground ? fill : .clear
        }
    }

    private static func fieldFill(for appearance: NSAppearance) -> NSColor {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.05)
    }

    /// 改完停手 1.5 秒再翻，避免一边打字一边发请求
    func controlTextDidChange(_ obj: Notification) {
        guard sourceLabel.isEditable else { return }
        editTimer?.invalidate()
        editTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.onEditSource?(self.sourceLabel.stringValue)
        }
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


/// 按自己的 `effectiveAppearance` 解析动态背景色；外观变化或进入窗口时重新取色
private final class TranslationBackdropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Theme.Palette.elevated.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsDisplay = true
    }
}

private final class TranslationContainerView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onAppearanceChange?()
    }
}
