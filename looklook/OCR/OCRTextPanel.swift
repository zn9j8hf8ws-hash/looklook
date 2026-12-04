import AppKit

/// 截图界面内的文字结果面板（不是独立结果窗口）。
///
/// 手册 §7 要求“可展开的文字结果面板”，所以它默认收起，只在用户点「文字列表」时出现，
/// 和截图覆盖层同属一次截图会话，Esc/换工具就一起退出。
final class OCRTextPanel: NSPanel {

    var onCopyAll: (() -> Void)?
    var onCopySelection: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onPinText: (() -> Void)?
    var onExportTXT: (() -> Void)?
    var onExportMarkdown: (() -> Void)?
    var onRetry: (() -> Void)?
    var onShowTable: (() -> Void)?
    var onCollapse: (() -> Void)?

    private(set) var textView: NSTextView?
    private var headerLabel: NSTextField?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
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
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = Theme.Radius.panel
        root.layer?.masksToBounds = true

        // 面板底：语义色 + 发丝边，和工具条/样式面板同一族（D-092 的双色边，任意壁纸上都立得住）
        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = Theme.Palette.elevated.cgColor
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)

        let border = HairlineBorder(cornerRadius: Theme.Radius.panel)
        border.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(border)

        let header = NSTextField(labelWithString: "识别结果")
        header.font = Theme.Typography.section
        header.textColor = .secondaryLabelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let textView = OCRPanelTextView(frame: NSRect(x: 0, y: 0, width: 388, height: 200))
        textView.onEscape = { [weak self] in self?.orderOut(nil) }
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = Theme.Typography.body
        // 文本区不另起一层底色，跟着面板语义底走，深浅色下都不出现"两种灰拼在一起"
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.spacing = Theme.Spacing.s
        rows.translatesAutoresizingMaskIntoConstraints = false

        let row1 = rowStack([makeButton("复制全文", #selector(copyAll)),
                             makeButton("复制选中", #selector(copySelection)),
                             makeButton("全选", #selector(selectAllAction)),
                             makeButton("贴为文字", #selector(pinText))])
        let row2 = rowStack([makeButton("导出 TXT", #selector(exportTXT)),
                             makeButton("导出 Markdown", #selector(exportMarkdown)),
                             makeButton("表格", #selector(showTable)),
                             makeButton("重新识别", #selector(retry))])
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row3 = rowStack([spacer, makeButton("收起", #selector(collapse))])
        rows.addArrangedSubview(row1)
        rows.addArrangedSubview(row2)
        rows.addArrangedSubview(row3)

        root.addSubview(header)
        root.addSubview(scroll)
        root.addSubview(rows)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            border.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            border.topAnchor.constraint(equalTo: root.topAnchor),
            border.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Theme.Spacing.s),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: rows.topAnchor, constant: -Theme.Spacing.s),

            rows.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            rows.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            rows.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])

        contentView = root
        self.textView = textView
        self.headerLabel = header
    }

    private func rowStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        return stack
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    func configure(result: OCRResult, text: String) {
        textView?.string = text
        let ms = Int((result.duration * 1000).rounded())
        headerLabel?.stringValue = "识别结果 · \(result.lines.count) 行 · \(ms) ms"
    }

    // MARK: - 动作

    @objc private func copyAll() { onCopyAll?() }
    @objc private func copySelection() { onCopySelection?() }
    @objc private func selectAllAction() { onSelectAll?() }
    @objc private func pinText() { onPinText?() }
    @objc private func exportTXT() { onExportTXT?() }
    @objc private func exportMarkdown() { onExportMarkdown?() }
    @objc private func retry() { onRetry?() }
    @objc private func showTable() { onShowTable?() }
    @objc private func collapse() { onCollapse?() }
}

/// 轻量状态提示：识别中 / 没识别到文字。浮在选区角落，不遮挡内容、不抢焦点。
final class OCRStatusHUD: NSPanel {

    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 160, height: 28),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        container.layer?.cornerRadius = Theme.Radius.control + 2
        label.font = Theme.Typography.caption
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10)
        ])
        contentView = container
    }

    func show(_ message: String, near point: CGPoint, autoHide: TimeInterval? = nil) {
        label.stringValue = message
        let width = max(96, ceil((message as NSString).size(withAttributes: [.font: label.font as Any]).width) + 24)
        setFrame(CGRect(x: point.x, y: point.y - 34, width: width, height: 28), display: true)
        orderFrontRegardless()
        if let autoHide {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideNow), object: nil)
            perform(#selector(hideNow), with: nil, afterDelay: autoHide)
        }
    }

    @objc func hideNow() {
        orderOut(nil)
    }
}

/// OCR 模式下的常驻小按钮：截图页面里唯一"看得见"的文字列表入口。
/// 不抢焦点、不挡内容，跟着选区走。
///
/// 原来用系统 bezel 按钮，在深色截图和任意壁纸上都是"系统灰"，且离屏渲染画不出标题。
/// 改成自绘胶囊：暗底 + 发丝边 + 11pt 白字，压在什么图上都立得住（D-096）。
final class OCRListChip: NSPanel {

    var onToggle: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 96, height: 26),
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
        becomesKeyOnlyIfNeeded = true

        let capsule = ChipCapsule(title: "文字列表")
        capsule.onTap = { [weak self] in self?.onToggle?() }
        contentView = capsule
        setContentSize(NSSize(width: capsule.fittingSize.width, height: capsule.fittingSize.height))
    }
}

/// 自绘胶囊：暗底、发丝边、白字。悬停时提亮一档，按下再压一档。
final class ChipCapsule: NSView {

    var onTap: (() -> Void)?

    private let title: String
    private var hovered = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }
    private var trackingAreaRef: NSTrackingArea?

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        let attributes: [NSAttributedString.Key: Any] = [.font: Theme.Typography.caption]
        let width = ceil((title as NSString).size(withAttributes: attributes).width)
        return NSSize(width: width + 24, height: 26)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let base = NSColor.black.withAlphaComponent(pressed ? 0.88 : (hovered ? 0.78 : 0.72))
        base.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius).fill()

        NSColor.white.withAlphaComponent(0.22).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        border.lineWidth = 1
        border.stroke()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.Typography.caption,
            .foregroundColor: NSColor.white
        ]
        let string = NSAttributedString(string: title, attributes: attributes)
        let size = string.size()
        string.draw(at: CGPoint(x: (bounds.width - size.width) / 2,
                                y: (bounds.height - size.height) / 2))
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false; pressed = false }
}

/// 面板里的文本视图：Esc 收起面板（不退出整个选字模式，再按一次 Esc 才退出）
final class OCRPanelTextView: NSTextView {

    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
