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
        super.init(contentRect: NSRect(x: 0, y: 0, width: 396, height: HUDMetrics.height),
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

        let root = HUDSurface(frame: NSRect(x: 0, y: 0, width: 396, height: HUDMetrics.height))
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView = root
        // 窗口会按 contentView 的 fittingSize 收缩，必须显式钉死悬浮条尺寸
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 396),
            root.heightAnchor.constraint(equalToConstant: HUDMetrics.height)
        ])

        label.textColor = .white
        label.font = Theme.Typography.badge
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .left
        label.translatesAutoresizingMaskIntoConstraints = false

        let cancel = HUDTextButton(title: "取消")
        cancel.onTap = { [weak self] in self?.onCancel?() }

        let finish = HUDTextButton(title: "完成", primary: true)
        finish.onTap = { [weak self] in self?.onFinish?() }

        for view in [label, finish, cancel] { root.addSubview(view) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HUDMetrics.horizontalPadding),
            label.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: finish.leadingAnchor, constant: -10),

            cancel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HUDMetrics.horizontalPadding),
            cancel.centerYAnchor.constraint(equalTo: root.centerYAnchor),

            finish.trailingAnchor.constraint(equalTo: cancel.leadingAnchor, constant: -HUDMetrics.buttonSpacing),
            finish.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
    }

    func update(height: Int, screens: CGFloat) {
        latestProgress = "长截图 · 已拼 \(height) px（\(String(format: "%.1f", screens)) 屏）· 完成后保存并复制"
        guard !showsHint else { return }
        label.stringValue = latestProgress
    }

    /// 认不出滚动时的临时提示：过一会儿自动回到进度
    private var showsHint = false

    func flash(_ text: String) {
        showsHint = true
        label.stringValue = text
        hintReset?.invalidate()
        hintReset = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.showsHint = false
                self.label.stringValue = self.latestProgress
            }
        }
    }

    private var hintReset: Timer?
    private var latestProgress = "长截图 · 准备中…"

    func show(text: String) {
        latestProgress = text
        guard !showsHint else { return }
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

}
