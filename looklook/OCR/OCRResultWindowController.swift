import AppKit

/// OCR 结果窗口：原生文本控件，能选词、划选、输入法、复制全文或选中片段，也能导出。
///
/// 独立窗口的意义之一（手册 §7 第 9 条）：它的双击只做文本选择，不会传到截图覆盖层上去触发“双击复制关闭”。
final class OCRResultWindowController: NSObject, NSWindowDelegate {

    static let shared = OCRResultWindowController()

    private var window: NSWindow?
    private var textView: NSTextView?
    private var headerLabel: NSTextField?
    private var result: OCRResult?
    private var sourceImage: CGImage?
    private var sourcePointSize: CGSize = .zero
    private var isRetrying = false
    private var currentOptions = OCROptions()
    private var languagePopup: NSPopUpButton?
    private var levelPopup: NSPopUpButton?

    private override init() { super.init() }

    func show(result: OCRResult, image: CGImage, pointSize: CGSize) {
        self.result = result
        self.sourceImage = image
        self.sourcePointSize = pointSize
        OCRMetadataStore.shared.record(result, image: image, pointSize: pointSize, accurate: true)
        let window = ensureWindow()
        textView?.string = result.text
        headerLabel?.stringValue = headerText(for: result)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(textView)
        Log.ocr.info("result window shown: lines=\(result.lines.count, privacy: .public) duration=\(result.duration, privacy: .public)")
    }

    private func headerText(for result: OCRResult) -> String {
        let langs = result.languages.joined(separator: " / ")
        let ms = Int((result.duration * 1000).rounded())
        return "\(result.lines.count) 行 · \(ms) ms · \(langs) · 离线识别"
    }

    // MARK: - 窗口搭建

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered,
                              defer: false)
        window.title = "文字识别结果"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        let header = NSTextField(labelWithString: "")
        header.font = .systemFont(ofSize: 12)
        header.textColor = .secondaryLabelColor
        header.lineBreakMode = .byTruncatingTail
        header.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 380))
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 14)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.addArrangedSubview(makeButton("复制全文", action: #selector(copyAll)))
        buttons.addArrangedSubview(makeButton("复制选中", action: #selector(copySelection)))
        buttons.addArrangedSubview(makeButton("导出 TXT…", action: #selector(exportTXT)))
        buttons.addArrangedSubview(makeButton("导出 Markdown…", action: #selector(exportMarkdown)))
        buttons.addArrangedSubview(makeButton("贴为文字", action: #selector(pinAsText)))
        buttons.addArrangedSubview(makeButton("重新识别", action: #selector(retry)))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttons.addArrangedSubview(spacer)
        buttons.addArrangedSubview(makeButton("关闭", action: #selector(closeWindow)))

        let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        languagePopup.addItems(withTitles: ["中英混排", "仅中文", "仅英文"])
        languagePopup.target = self
        languagePopup.action = #selector(optionsChanged)
        languagePopup.controlSize = .small
        languagePopup.translatesAutoresizingMaskIntoConstraints = false

        let levelPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        levelPopup.addItems(withTitles: ["精确", "快速"])
        levelPopup.target = self
        levelPopup.action = #selector(optionsChanged)
        levelPopup.controlSize = .small
        levelPopup.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(header)
        content.addSubview(languagePopup)
        content.addSubview(levelPopup)
        content.addSubview(scroll)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(lessThanOrEqualTo: languagePopup.leadingAnchor, constant: -8),

            languagePopup.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            languagePopup.trailingAnchor.constraint(equalTo: levelPopup.leadingAnchor, constant: -8),
            levelPopup.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            levelPopup.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),

            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
        window.contentView = content

        self.window = window
        self.textView = textView
        self.headerLabel = header
        self.languagePopup = languagePopup
        self.levelPopup = levelPopup
        return window
    }

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .regular
        return button
    }

    // MARK: - 动作

    @objc private func copyAll() {
        guard let text = textView?.string, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Log.ocr.info("copy all: chars=\(text.count, privacy: .public)")
    }

    @objc private func copySelection() {
        guard let textView else { return }
        let range = textView.selectedRange()
        guard range.length > 0,
              let text = (textView.string as NSString?)?.substring(with: range) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Log.ocr.info("copy selection: chars=\(text.count, privacy: .public)")
    }

    @objc private func exportTXT() { export(asMarkdown: false) }

    @objc private func exportMarkdown() { export(asMarkdown: true) }

    private func export(asMarkdown: Bool) {
        guard let text = textView?.string else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = asMarkdown ? "识别文本.md" : "识别文本.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let body = asMarkdown ? "# 识别文本\n\n\(text)\n" : text
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            Log.ocr.info("exported: markdown=\(asMarkdown, privacy: .public)")
        } catch {
            let alert = NSAlert()
            alert.messageText = "导出失败"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    /// 重新识别：对窗口里存的同一张原图重跑一次，不依赖已经结束的截图会话
    /// 一键把识别文本贴成文字贴图：有选区就贴选区，否则贴全文
    @objc private func pinAsText() {
        guard let textView else { return }
        let range = textView.selectedRange()
        var text = textView.string
        if range.length > 0, let substring = (text as NSString?)?.substring(with: range) {
            text = substring
        }
        guard !text.isEmpty else { return }
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = 14
        MainActor.assumeIsolated {
            PinManager.shared.pin(text: text, style: style, at: nil)
        }
        Log.ocr.info("text pin from OCR: chars=\(text.count, privacy: .public)")
    }

    @objc private func optionsChanged() {
        switch languagePopup?.indexOfSelectedItem {
        case 1: currentOptions.languages = ["zh-Hans"]
        case 2: currentOptions.languages = ["en-US"]
        default: currentOptions.languages = ["zh-Hans", "zh-Hant", "en-US"]
        }
        currentOptions.accurate = (levelPopup?.indexOfSelectedItem ?? 0) == 0
        retry()
    }

    @objc private func retry() {
        guard !isRetrying, let image = sourceImage else { return }
        isRetrying = true
        headerLabel?.stringValue = "重新识别中…"
        let pointSize = sourcePointSize
        let options = currentOptions
        Task { [weak self] in
            do {
                let result = try await VisionOCRProvider().recognize(image: image, options: options)
                await MainActor.run {
                    guard let self else { return }
                    self.isRetrying = false
                    self.result = result
                    self.textView?.string = result.text
                    self.headerLabel?.stringValue = self.headerText(for: result)
                    OCRMetadataStore.shared.record(result, image: image, pointSize: pointSize, accurate: true)
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isRetrying = false
                    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    self.headerLabel?.stringValue = message
                }
            }
        }
    }

    @objc private func closeWindow() {
        window?.orderOut(nil)
    }
}
