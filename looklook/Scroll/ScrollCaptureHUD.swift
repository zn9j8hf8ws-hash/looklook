import AppKit

/// 长截图进行中的提示条：一行状态 + 完成/取消。
///
/// 它属于本应用，而采集用的 `SCContentFilter` 本来就排除了本应用窗口，所以不会被拼进长图里。
@MainActor
final class ScrollCaptureHUD: NSPanel {

    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?

    private let label = NSTextField(labelWithString: "长截图 · 准备中…")

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 372, height: 46),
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
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        root.layer?.cornerRadius = 10
        contentView = root

        label.textColor = .white
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let finish = NSButton(title: "完成", target: self, action: #selector(finishTapped))
        finish.bezelStyle = .rounded
        finish.controlSize = .small
        finish.translatesAutoresizingMaskIntoConstraints = false

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.controlSize = .small
        cancel.translatesAutoresizingMaskIntoConstraints = false

        for view in [label, finish, cancel] { root.addSubview(view) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: finish.leadingAnchor, constant: -10),

            cancel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            cancel.centerYAnchor.constraint(equalTo: root.centerYAnchor),

            finish.trailingAnchor.constraint(equalTo: cancel.leadingAnchor, constant: -6),
            finish.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
    }

    func update(height: Int) {
        label.stringValue = "长截图 · 已拼 \(height) px · 滚动页面，完成后点「完成」"
    }

    func show(text: String) {
        label.stringValue = text
    }

    /// 放在选区上方居中；上方放不下就贴到选区顶部内侧
    func place(near region: CGRect, visible: CGRect) {
        var origin = CGPoint(x: region.midX - frame.width / 2, y: region.maxY + 10)
        if origin.y + frame.height > visible.maxY - 4 {
            origin.y = min(region.maxY - frame.height - 10, visible.maxY - frame.height - 4)
        }
        origin.x = min(max(visible.minX + 8, origin.x), visible.maxX - frame.width - 8)
        origin.y = min(max(visible.minY + 8, origin.y), visible.maxY - frame.height - 8)
        setFrameOrigin(origin)
    }

    @objc private func finishTapped() { onFinish?() }
    @objc private func cancelTapped() { onCancel?() }
}
