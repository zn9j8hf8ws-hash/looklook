import AppKit

/// 长截图收尾条：图已经存好、也复制过了，这里只给「接下来拿它干什么」。
///
/// 贴图那条有个硬约束：贴图窗口按点尺寸开，640×2300 的长图直接贴会被屏幕可见区域夹成负坐标，
/// 所以先按「不超过 0.9 屏高」等比缩小再贴；缩略图本身是矢量缩放，画质不损失。
@MainActor
final class LongShotExitPanel: NSPanel {

    var onAdjust: (() -> Void)?
    var onPin: (() -> Void)?
    var onOCR: (() -> Void)?
    var onReveal: (() -> Void)?
    var onClose: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var ocrButton: HUDTextButton!

    init(imageSize: CGSize) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 660, height: HUDMetrics.height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let root = HUDSurface(frame: NSRect(x: 0, y: 0, width: 660, height: HUDMetrics.height))
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView = root
        // 窗口会按 contentView 的 fittingSize 收缩，必须显式钉死悬浮条尺寸
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 660),
            root.heightAnchor.constraint(equalToConstant: HUDMetrics.height)
        ])

        titleLabel.stringValue = "长截图 \(Int(imageSize.width))×\(Int(imageSize.height)) · 已保存并复制"
        titleLabel.textColor = .white
        titleLabel.font = Theme.Typography.badge
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .left
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.invalidateIntrinsicContentSize()

        detailLabel.textColor = Theme.Palette.textOnDarkSecondary
        detailLabel.font = Theme.Typography.caption
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.alignment = .left
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailLabel.invalidateIntrinsicContentSize()

        let adjust = HUDTextButton(title: "调接缝")
        adjust.onTap = { [weak self] in self?.onAdjust?() }
        let pin = HUDTextButton(title: "贴图", primary: true)
        pin.onTap = { [weak self] in self?.onPin?() }
        let ocr = HUDTextButton(title: "识别文字")
        ocr.onTap = { [weak self] in self?.onOCR?() }
        self.ocrButton = ocr
        let reveal = HUDTextButton(title: "显示文件")
        reveal.onTap = { [weak self] in self?.onReveal?() }
        let close = HUDTextButton(title: "关闭")
        close.onTap = { [weak self] in self?.onClose?() }

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(textStack)
        let buttons = [adjust, pin, ocr, reveal, close]
        for button in buttons { root.addSubview(button) }

        var constraints: [NSLayoutConstraint] = [
            textStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HUDMetrics.horizontalPadding),
            textStack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: adjust.leadingAnchor, constant: -10),

            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HUDMetrics.horizontalPadding),
            close.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ]
        var previous: NSView = close
        for button in buttons.dropLast().reversed() {
            constraints.append(button.trailingAnchor.constraint(equalTo: previous.leadingAnchor,
                                                               constant: -HUDMetrics.buttonSpacing))
            constraints.append(button.centerYAnchor.constraint(equalTo: root.centerYAnchor))
            previous = button
        }
        NSLayoutConstraint.activate(constraints)
    }
    func show(detail: String) {
        detailLabel.stringValue = detail
    }

    func setOCRBusy(_ busy: Bool, message: String? = nil) {
        ocrButton.isEnabled = !busy
        if let message { detailLabel.stringValue = message }
    }

    /// 贴着鼠标放，夹进可见区域
    func placeNearCursor() {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = CGPoint(x: point.x - frame.width / 2, y: point.y - frame.height - 24)
        origin.x = min(max(visible.minX + 8, origin.x), visible.maxX - frame.width - 8)
        origin.y = min(max(visible.minY + 8, origin.y), visible.maxY - frame.height - 8)
        setFrameOrigin(origin)
    }

    @objc private func adjustTapped() { onAdjust?() }

    @objc private func pinTapped() { onPin?() }

    /// 调完接缝后刷新标题（高度会变）
    func updateTitle(_ text: String) {
        titleLabel.stringValue = text
    }
    @objc private func ocrTapped() { onOCR?() }
    @objc private func revealTapped() { onReveal?() }
    @objc private func closeTapped() { onClose?() }
}
