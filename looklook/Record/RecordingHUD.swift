import AppKit

/// 录制时的悬浮控制条：计时、暂停/继续、停止、丢弃。
///
/// 它是独立的高层窗口，创建后把 windowNumber 交给录制过滤器排除，保证不录进画面。
final class RecordingHUD: NSPanel {

    var onPauseToggle: (() -> Void)?
    var onStop: (() -> Void)?
    var onDiscard: (() -> Void)?
    /// 进/出标注态
    var onAnnotateToggle: (() -> Void)?
    /// 标注态里选工具
    var onSelectMarkTool: ((RecordingMark.Kind) -> Void)?
    /// 清空已画的标注
    var onClearMarks: (() -> Void)?

    private let timeLabel = NSTextField(labelWithString: "00:00")
    private let statusLabel = NSTextField(labelWithString: "录制中")
    private let pauseButton = NSButton(title: "暂停", target: nil, action: nil)
    private let dot = NSView()
    private let normalStack = NSStackView()
    private let markStack = NSStackView()
    private let annotateButton = NSButton(title: "标注", target: nil, action: nil)

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 44),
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

        func smallButton(_ title: String, _ action: Selector) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.translatesAutoresizingMaskIntoConstraints = false
            return button
        }

        pauseButton.bezelStyle = .rounded
        pauseButton.controlSize = .small
        pauseButton.target = self
        pauseButton.action = #selector(togglePause)

        annotateButton.bezelStyle = .rounded
        annotateButton.controlSize = .small
        annotateButton.target = self
        annotateButton.action = #selector(toggleAnnotate)
        annotateButton.toolTip = "在画面上画箭头/方框（会录进视频）"

        normalStack.orientation = .horizontal
        normalStack.spacing = 6
        normalStack.translatesAutoresizingMaskIntoConstraints = false
        for view in [annotateButton, pauseButton,
                     smallButton("停止", #selector(stop)),
                     smallButton("丢弃", #selector(discard))] {
            normalStack.addArrangedSubview(view)
        }

        markStack.orientation = .horizontal
        markStack.spacing = 6
        markStack.translatesAutoresizingMaskIntoConstraints = false
        markStack.isHidden = true
        for view in [smallButton("箭头", #selector(useArrow)),
                     smallButton("方框", #selector(useRect)),
                     smallButton("清空", #selector(clearMarks)),
                     smallButton("完成", #selector(toggleAnnotate))] {
            markStack.addArrangedSubview(view)
        }

        for view in [dot, timeLabel, statusLabel, normalStack, markStack] {
            root.addSubview(view)
        }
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

            normalStack.leadingAnchor.constraint(greaterThanOrEqualTo: statusLabel.trailingAnchor, constant: 12),
            normalStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            normalStack.centerYAnchor.constraint(equalTo: root.centerYAnchor),

            markStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            markStack.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
    }

    /// 标注态：把「暂停/停止/丢弃」换成「箭头/方框/清空/完成」
    func setAnnotationMode(_ active: Bool) {
        normalStack.isHidden = active
        markStack.isHidden = !active
        annotateButton.title = active ? "完成" : "标注"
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
    }

    /// 倒计时等阶段把暂停/标注收起来，只留停止和丢弃
    func hideControls() {
        pauseButton.isHidden = true
        annotateButton.isHidden = true
    }

    /// 供单测断言：暂停/标注两个按钮当前是否露出
    var controlsVisible: Bool { !pauseButton.isHidden && !annotateButton.isHidden }

    func showControls() {
        pauseButton.isHidden = false
        annotateButton.isHidden = false
    }

    @objc private func toggleAnnotate() { onAnnotateToggle?() }
    @objc private func useArrow() { onSelectMarkTool?(.arrow) }
    @objc private func useRect() { onSelectMarkTool?(.rect) }
    @objc private func clearMarks() { onClearMarks?() }
    @objc private func togglePause() { onPauseToggle?() }
    @objc private func stop() { onStop?() }
    @objc private func discard() { onDiscard?() }
}
