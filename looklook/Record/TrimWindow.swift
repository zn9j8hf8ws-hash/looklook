import AVFoundation
import AVKit
import AppKit

/// 录完之后的裁剪窗口：预览、拖播放头、标记起止点、保存。
///
/// 不做逐帧微调，也不做时间轴缩放——只解决「录长了，掐头去尾」这一个问题。
final class TrimWindow: NSWindow {

    var onSave: ((TimeInterval, TimeInterval) -> Void)?
    var onKeepOriginal: (() -> Void)?
    var onDiscard: (() -> Void)?
    var onExportGIF: ((TimeInterval, TimeInterval) -> Void)?

    private let player: AVPlayer
    /// 自检用只读入口
    var player_forTest: AVPlayer { player }
    private let duration: TimeInterval
    private let playerView = AVPlayerView()
    private let slider = TrimTimeline()
    private let timeLabel = NSTextField(labelWithString: "00:00.0 / 00:00.0")
    private let startLabel = NSTextField(labelWithString: "起点 00:00.0")
    private let endLabel = NSTextField(labelWithString: "终点 00:00.0")
    private let playButton = NSButton(title: "播放", target: nil, action: nil)
    private var observer: Any?

    private var startTime: TimeInterval = 0
    private var endTime: TimeInterval

    init(url: URL, duration: TimeInterval) {
        self.player = AVPlayer(url: url)
        self.duration = duration
        self.endTime = duration
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 430),
                   styleMask: [.titled, .closable],
                   backing: .buffered, defer: false)
        title = "裁剪录制"
        isReleasedWhenClosed = false
        build()
        center()
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        // Esc = 使用原片：不动已录的文件，比「丢弃」安全
        if event.keyCode == 53 {
            keepOriginal()
            return
        }
        super.keyDown(with: event)
    }

    private func build() {
        let root = NSView()
        contentView = root

        playerView.player = player
        playerView.controlsStyle = .none
        playerView.videoGravity = .resizeAspect
        playerView.translatesAutoresizingMaskIntoConstraints = false

        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.onSeek = { [weak self] fraction in self?.seek(to: fraction) }
        slider.onChange = { [weak self] start, end in self?.rangeChanged(start: start, end: end) }

        // 三个时间文案同一字号、同一等宽字面，保证这一行文字在同一基线上
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        timeLabel.font = timeFont
        timeLabel.textColor = Theme.Palette.textSecondary
        timeLabel.alignment = .center
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        startLabel.font = timeFont
        startLabel.textColor = Theme.Palette.textPrimary
        endLabel.font = timeFont
        endLabel.textColor = Theme.Palette.textPrimary
        endLabel.alignment = .right

        playButton.target = self
        playButton.action = #selector(togglePlay)
        playButton.bezelStyle = .rounded
        playButton.controlSize = .regular
        playButton.font = Theme.Typography.body

        let setStart = NSButton(title: "设为起点", target: self, action: #selector(markStart))
        setStart.bezelStyle = .rounded
        let setEnd = NSButton(title: "设为终点", target: self, action: #selector(markEnd))
        setEnd.bezelStyle = .rounded

        let save = NSButton(title: "保存裁剪", target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let keep = NSButton(title: "使用原片", target: self, action: #selector(keepOriginal))
        keep.bezelStyle = .rounded
        let discard = NSButton(title: "丢弃", target: self, action: #selector(discard))
        discard.bezelStyle = .rounded
        let exportGIF = NSButton(title: "导出 GIF", target: self, action: #selector(exportGIFAction))
        exportGIF.bezelStyle = .rounded

        let marks = NSStackView(views: [playButton, setStart, setEnd])
        marks.orientation = .horizontal
        marks.spacing = 8
        marks.translatesAutoresizingMaskIntoConstraints = false

        for label in [startLabel, endLabel, timeLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
        }

        let actions = NSStackView(views: [discard, exportGIF, NSView(), keep, save])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        for view in [playerView, slider, startLabel, endLabel, timeLabel, divider, marks, actions] {
            root.addSubview(view)
        }

        NSLayoutConstraint.activate([
            playerView.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            playerView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            playerView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            playerView.heightAnchor.constraint(equalToConstant: 270),

            slider.topAnchor.constraint(equalTo: playerView.bottomAnchor, constant: 10),
            slider.heightAnchor.constraint(equalToConstant: 22),
            slider.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            slider.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            startLabel.topAnchor.constraint(equalTo: slider.bottomAnchor, constant: 8),
            startLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),

            endLabel.centerYAnchor.constraint(equalTo: startLabel.centerYAnchor),
            endLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            timeLabel.centerYAnchor.constraint(equalTo: startLabel.centerYAnchor),
            timeLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            divider.topAnchor.constraint(equalTo: startLabel.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            divider.heightAnchor.constraint(equalToConstant: 1),

            marks.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            marks.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),

            actions.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            actions.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            actions.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
        ])

        refreshLabels()
        updateTimeLabel(0)
        syncTimeline()
        startObserving()
    }

    private func startObserving() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                                                  queue: .main) { [weak self] time in
            guard let self, duration > 0 else { return }
            let current = time.seconds
            self.slider.setPlayhead(CGFloat(max(0, min(1, current / duration))))
            self.updateTimeLabel(current)
        }
    }

    private func updateTimeLabel(_ current: TimeInterval) {
        timeLabel.stringValue = "\(Self.format(current)) / \(Self.format(duration))"
    }

    private func refreshLabels() {
        startLabel.stringValue = "起点 \(Self.format(startTime))"
        endLabel.stringValue = "终点 \(Self.format(endTime))"
    }

    private var currentTime: TimeInterval {
        player.currentTime().seconds.isFinite ? max(0, player.currentTime().seconds) : 0
    }

    private func seek(to fraction: CGFloat) {
        let seconds = Double(fraction) * duration
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        updateTimeLabel(seconds)
    }

    /// 拖动起止把手：区间跟着变，标签同步
    private func rangeChanged(start: CGFloat, end: CGFloat) {
        startTime = Double(start) * duration
        endTime = Double(end) * duration
        refreshLabels()
    }

    @objc private func togglePlay() {
        if player.rate > 0 {
            player.pause()
            playButton.title = "播放"
        } else {
            // 从头播时从起点开始
            if currentTime >= endTime - 0.05 || currentTime < startTime {
                player.seek(to: CMTime(seconds: startTime, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero)
            }
            player.play()
            playButton.title = "暂停"
        }
    }

    @objc func markStart() {
        startTime = min(currentTime, endTime - 0.3)
        syncTimeline()
        refreshLabels()
    }

    @objc func markEnd() {
        endTime = max(currentTime, startTime + 0.3)
        syncTimeline()
        refreshLabels()
    }

    private func syncTimeline() {
        guard duration > 0 else { return }
        slider.setRange(start: CGFloat(startTime / duration), end: CGFloat(endTime / duration))
    }

    @objc func save() {
        player.pause()
        onSave?(startTime, endTime)
    }

    @objc private func exportGIFAction() {
        player.pause()
        onExportGIF?(startTime, endTime)
    }

    @objc private func keepOriginal() {
        player.pause()
        onKeepOriginal?()
    }

    @objc private func discard() {
        player.pause()
        onDiscard?()
    }

    func teardown() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        orderOut(nil)
    }

    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00.0" }
        let total = Int(seconds)
        let tenths = Int((seconds - Double(total)) * 10)
        return String(format: "%02d:%02d.%d", total / 60, total % 60, tenths)
    }
}
