import AppKit
import UniformTypeIdentifiers

/// 截图美化工作区：独立窗口，左侧预览、右侧参数，预览与成品共用 BeautifyRenderer。
/// 只接收一张已经合成好的截图（含标注），不参与截图主链路。
final class BeautifyWindowController: NSWindowController {

    private let base: CGImage
    private var style = BeautifyStyle()
    private var rendered: CGImage?

    private let preview = NSImageView()
    private let backgroundRow = NSStackView()
    private var aspectPopup = NSPopUpButton()
    private var paddingSlider = NSSlider()
    private var cornerSlider = NSSlider()
    private var shadowSlider = NSSlider()
    private let sizeLabel = NSTextField(labelWithString: "")

    /// 关闭窗口（返回编辑）时回调，会话用它恢复状态
    var onClose: (() -> Void)?

    init(base: CGImage) {
        self.base = base
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.title = "截图美化"
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        super.init(window: panel)
        buildUI()
        renderPreview()
        panel.contentMinSize = NSSize(width: 620, height: 420)
        panel.isMovableByWindowBackground = true
        panel.center()
        panel.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - UI

    private func buildUI() {
        guard let window else { return }
        let root = NSView()

        preview.imageScaling = .scaleProportionallyUpOrDown
        // 预览图不能拿图片像素尺寸当最小宽度，否则窗口被顶到 1000+ 缩不下去
        preview.setContentHuggingPriority(.init(1), for: .horizontal)
        preview.setContentHuggingPriority(.init(1), for: .vertical)
        preview.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        preview.setContentCompressionResistancePriority(.init(1), for: .vertical)
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 10
        preview.layer?.backgroundColor = NSColor(white: 0.09, alpha: 1).cgColor
        preview.translatesAutoresizingMaskIntoConstraints = false

        let controls = NSStackView()
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 14
        controls.translatesAutoresizingMaskIntoConstraints = false

        controls.addArrangedSubview(label("背景", size: 13, weight: .semibold))
        backgroundRow.orientation = .horizontal
        backgroundRow.spacing = 8
        for (index, preset) in BeautifyStyle.presets.enumerated() {
            let button = NSButton()
            button.title = ""
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.layer?.borderWidth = 2
            button.layer?.borderColor = NSColor.clear.cgColor
            button.layer?.backgroundColor = swatchColor(for: preset.1).cgColor
            button.toolTip = preset.0
            button.tag = index
            button.target = self
            button.action = #selector(backgroundPicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 34).isActive = true
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
            backgroundRow.addArrangedSubview(button)
        }
        controls.addArrangedSubview(backgroundRow)

        controls.addArrangedSubview(label("比例", size: 13, weight: .semibold))
        aspectPopup.addItems(withTitles: BeautifyStyle.Aspect.allCases.map(\.title))
        aspectPopup.target = self
        aspectPopup.action = #selector(aspectChanged(_:))
        controls.addArrangedSubview(aspectPopup)

        controls.addArrangedSubview(label("留白", size: 13, weight: .semibold))
        configure(paddingSlider, range: BeautifyStyle.paddingRange, value: style.padding, action: #selector(paddingChanged(_:)))
        controls.addArrangedSubview(paddingSlider)

        controls.addArrangedSubview(label("圆角", size: 13, weight: .semibold))
        configure(cornerSlider, range: BeautifyStyle.cornerRange, value: style.cornerRadius, action: #selector(cornerChanged(_:)))
        controls.addArrangedSubview(cornerSlider)

        controls.addArrangedSubview(label("阴影", size: 13, weight: .semibold))
        configure(shadowSlider, range: BeautifyStyle.shadowRange, value: style.shadow, action: #selector(shadowChanged(_:)))
        controls.addArrangedSubview(shadowSlider)

        sizeLabel.textColor = NSColor.secondaryLabelColor
        sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        controls.addArrangedSubview(sizeLabel)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        controls.addArrangedSubview(spacer)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.addArrangedSubview(makeButton("返回编辑", action: #selector(closeWorkspace)))
        buttons.addArrangedSubview(makeButton("复制", action: #selector(copyImage)))
        buttons.addArrangedSubview(makeButton("保存…", action: #selector(saveImage), emphasized: true))
        controls.addArrangedSubview(buttons)

        root.addSubview(preview)
        root.addSubview(controls)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            preview.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            preview.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            preview.trailingAnchor.constraint(equalTo: controls.leadingAnchor, constant: -20),

            controls.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            controls.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            controls.widthAnchor.constraint(equalToConstant: 200)
        ])
        window.contentView = root
        updateSwatchSelection()
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: size, weight: weight)
        return field
    }

    private func configure(_ slider: NSSlider,
                           range: ClosedRange<Double>,
                           value: Double,
                           action: Selector) {
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.doubleValue = value
        slider.target = self
        slider.action = action
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 200).isActive = true
    }

    private func makeButton(_ title: String, action: Selector, emphasized: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        if emphasized { button.keyEquivalent = "\r" }
        return button
    }

    private func swatchColor(for background: BeautifyStyle.Background) -> NSColor {
        switch background {
        case .transparent:
            return NSColor(white: 0.98, alpha: 0.12)
        case .solid(let color):
            return NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        case .gradient(let start, let end):
            return NSColor(srgbRed: (start.red + end.red) / 2,
                           green: (start.green + end.green) / 2,
                           blue: (start.blue + end.blue) / 2, alpha: 1)
        }
    }

    private func updateSwatchSelection() {
        for (index, view) in backgroundRow.arrangedSubviews.enumerated() {
            view.layer?.borderColor = (index == currentPresetIndex
                                       ? NSColor.controlAccentColor
                                       : NSColor.clear).cgColor
        }
    }

    private var currentPresetIndex: Int {
        BeautifyStyle.presets.firstIndex { $0.1 == style.background } ?? -1
    }

    // MARK: - 参数

    @objc private func backgroundPicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < BeautifyStyle.presets.count else { return }
        style.background = BeautifyStyle.presets[sender.tag].1
        updateSwatchSelection()
        renderPreview()
    }

    @objc private func aspectChanged(_ sender: NSPopUpButton) {
        let all = BeautifyStyle.Aspect.allCases
        guard sender.indexOfSelectedItem >= 0, sender.indexOfSelectedItem < all.count else { return }
        style.aspect = all[sender.indexOfSelectedItem]
        renderPreview()
    }

    @objc private func paddingChanged(_ sender: NSSlider) {
        style.padding = sender.doubleValue
        renderPreview()
    }

    @objc private func cornerChanged(_ sender: NSSlider) {
        style.cornerRadius = sender.doubleValue
        renderPreview()
    }

    @objc private func shadowChanged(_ sender: NSSlider) {
        style.shadow = sender.doubleValue
        renderPreview()
    }

    // MARK: - 渲染与输出

    private func renderPreview() {
        guard let output = BeautifyRenderer.render(base: base, style: style) else { return }
        rendered = output.image
        preview.image = NSImage(cgImage: output.image,
                                size: NSSize(width: output.image.width, height: output.image.height))
        sizeLabel.stringValue = "\(output.image.width) × \(output.image.height)"
    }

    @objc private func copyImage() {
        guard let rendered else { return }
        do {
            try ClipboardService.copyImage(rendered)
            NSSound(named: "Tink")?.play()
        } catch {
            NSSound.beep()
        }
    }

    @objc private func saveImage() {
        guard let rendered, let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = NamingTemplate.render(template: SettingsStore.shared.settings.output.namingTemplate,
                                                          date: Date(), index: nil,
                                                          appName: nil, windowTitle: nil)
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = Self.pngData(rendered) else { return }
            try? data.write(to: url)
        }
    }

    private static func pngData(_ image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }

    @objc private func closeWorkspace() {
        window?.close()
    }
}

extension BeautifyWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
