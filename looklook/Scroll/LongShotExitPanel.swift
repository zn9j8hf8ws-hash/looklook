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
    private let ocrButton = NSButton(title: "识别文字", target: nil, action: nil)

    init(imageSize: CGSize) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 54),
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

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.84).cgColor
        root.layer?.cornerRadius = 10
        contentView = root

        titleLabel.stringValue = "长截图 \(Int(imageSize.width))×\(Int(imageSize.height)) · 已保存并复制"
        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.lineBreakMode = .byTruncatingTail

        let adjust = NSButton(title: "调接缝", target: self, action: #selector(adjustTapped))
        adjust.bezelStyle = .rounded
        adjust.controlSize = .small
        adjust.translatesAutoresizingMaskIntoConstraints = false
        let pin = NSButton(title: "贴图", target: self, action: #selector(pinTapped))
        let ocr = ocrButton
        ocr.target = self
        ocr.action = #selector(ocrTapped)
        let reveal = NSButton(title: "显示文件", target: self, action: #selector(revealTapped))
        let close = NSButton(title: "关闭", target: self, action: #selector(closeTapped))
        for button in [adjust, pin, ocr, reveal, close] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(button)
        }

        for label in [titleLabel, detailLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(label)
        }

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: adjust.leadingAnchor, constant: -10),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: adjust.leadingAnchor, constant: -10),

            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            close.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            reveal.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -6),
            reveal.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            ocr.trailingAnchor.constraint(equalTo: reveal.leadingAnchor, constant: -6),
            ocr.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            pin.trailingAnchor.constraint(equalTo: ocr.leadingAnchor, constant: -6),
            pin.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            adjust.trailingAnchor.constraint(equalTo: pin.leadingAnchor, constant: -6),
            adjust.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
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
