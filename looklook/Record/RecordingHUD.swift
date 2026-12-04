import AppKit

/// 录制时的悬浮控制条：计时、暂停/继续、停止、丢弃。
///
/// 它是独立的高层窗口，创建后把 windowNumber 交给录制过滤器排除，保证不录进画面。
final class RecordingHUD: NSPanel {

    var onPauseToggle: (() -> Void)?
    var onStop: (() -> Void)?
    var onDiscard: (() -> Void)?

    private let timeLabel = NSTextField(labelWithString: "00:00")
    private let statusLabel = NSTextField(labelWithString: "录制中")
    private let pauseButton = NSButton(title: "暂停", target: nil, action: nil)
    private let dot = NSView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 268, height: 44),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isMovableByWindowBackground = true
        build()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func build() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        root.layer?.cornerRadius = 10

        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        timeLabel.textColor = .white
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        pauseButton.bezelStyle = .rounded
        pauseButton.controlSize = .small
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        pauseButton.translatesAutoresizingMaskIntoConstraints = false

        let stop = NSButton(title: "停止", target: self, action: #selector(stop))
        stop.bezelStyle = .rounded
        stop.controlSize = .small
        stop.translatesAutoresizingMaskIntoConstraints = false

        let discard = NSButton(title: "丢弃", target: self, action: #selector(discard))
        discard.bezelStyle = .rounded
        discard.controlSize = .small
        discard.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(dot)
        root.addSubview(timeLabel)
        root.addSubview(statusLabel)
        root.addSubview(pauseButton)
        root.addSubview(stop)
        root.addSubview(discard)
        contentView = root

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            dot.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),

            timeLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            timeLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),

            statusLabel.leadingAnchor.constraint(equalTo: timeLabel.leadingAnchor),
            statusLabel.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 0),

            pauseButton.leadingAnchor.constraint(greaterThanOrEqualTo: timeLabel.trailingAnchor, constant: 12),
            pauseButton.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            stop.leadingAnchor.constraint(equalTo: pauseButton.trailingAnchor, constant: 6),
            stop.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            discard.leadingAnchor.constraint(equalTo: stop.trailingAnchor, constant: 6),
            discard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            discard.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
    }

    /// 放到录制区域上方居中；上方放不下就压到区域顶部内侧
    func place(near region: CGRect, visible: CGRect) {
        var origin = CGPoint(x: region.midX - frame.width / 2, y: region.maxY + 10)
        if origin.y + frame.height > visible.maxY - 4 {
            origin.y = min(region.maxY - frame.height - 10, visible.maxY - frame.height - 4)
        }
        origin.x = min(max(visible.minX + 8, origin.x), visible.maxX - frame.width - 8)
        origin.y = min(max(visible.minY + 8, origin.y), visible.maxY - frame.height - 8)
        setFrameOrigin(origin)
    }

    func update(elapsed: TimeInterval, paused: Bool) {
        let total = max(0, Int(elapsed))
        timeLabel.stringValue = String(format: "%02d:%02d", total / 60, total % 60)
        statusLabel.stringValue = paused ? "已暂停" : "录制中"
        pauseButton.title = paused ? "继续" : "暂停"
        dot.layer?.backgroundColor = (paused ? NSColor.systemOrange : NSColor.systemRed).cgColor
        dot.layer?.opacity = paused ? 0.6 : 1
    }

    /// 倒计时/提示文案：数字占计时位，说明放状态位
    func show(text: String, detail: String) {
        timeLabel.stringValue = text
        statusLabel.stringValue = detail
        pauseButton.isHidden = true
    }

    func showControls() {
        pauseButton.isHidden = false
    }

    @objc private func togglePause() { onPauseToggle?() }
    @objc private func stop() { onStop?() }
    @objc private func discard() { onDiscard?() }
}
