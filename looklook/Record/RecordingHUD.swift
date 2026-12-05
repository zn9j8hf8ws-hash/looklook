import AppKit

/// 录制时的悬浮控制条：计时、暂停/继续、停止、丢弃、标注。
///
/// 它是独立的高层窗口，创建后把 windowNumber 交给录制过滤器排除，保证不录进画面。
///
/// 布局原则（P5）：单行、全部垂直居中。计时用等宽 17pt，状态文案 11pt 跟在计时右侧，
/// 控制按钮统一 28pt 圆形图标；不再把计时和状态叠成两行——那样两行文字都没法和左侧红点对齐。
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
    private let dot = NSView()
    private let normalStack = NSStackView()
    private let markStack = NSStackView()
    private let micIcon = NSImageView()

    private let annotateButton: HUDIconButton
    private let pauseButton: HUDIconButton
    private let stopButton: HUDIconButton
    private let discardButton: HUDIconButton

    private let normalWidth: CGFloat = 340
    /// 标注态按钮是四个文字胶囊，比图标宽一圈
    private let markWidth: CGFloat = 404

    init() {
        annotateButton = HUDIconButton(symbol: "pencil")
        pauseButton = HUDIconButton(symbol: "pause.fill")
        stopButton = HUDIconButton(symbol: "stop.fill", fill: Theme.Palette.error)
        discardButton = HUDIconButton(symbol: "xmark")

        super.init(contentRect: NSRect(x: 0, y: 0, width: normalWidth, height: HUDMetrics.height),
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
        let root = HUDSurface(frame: NSRect(x: 0, y: 0, width: normalWidth, height: HUDMetrics.height))
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView = root
        // 窗口会按 contentView 的 fittingSize 收缩，必须显式钉死悬浮条尺寸
        widthConstraint = root.widthAnchor.constraint(equalToConstant: normalWidth)
        NSLayoutConstraint.activate([
            widthConstraint!,
            root.heightAnchor.constraint(equalToConstant: HUDMetrics.height)
        ])

        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 5
        dot.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = Theme.Typography.timer
        timeLabel.textColor = .white
        timeLabel.alignment = .left
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        statusLabel.font = Theme.Typography.caption
        statusLabel.textColor = Theme.Palette.textOnDarkSecondary
        statusLabel.alignment = .left
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(751), for: .horizontal)
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        micIcon.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "麦克风已开启")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))?
            .tinted(with: Theme.Palette.textOnDarkSecondary)
        micIcon.isHidden = true
        micIcon.translatesAutoresizingMaskIntoConstraints = false

        annotateButton.onTap = { [weak self] in self?.onAnnotateToggle?() }
        pauseButton.onTap = { [weak self] in self?.onPauseToggle?() }
        stopButton.onTap = { [weak self] in self?.onStop?() }
        discardButton.onTap = { [weak self] in self?.onDiscard?() }

        annotateButton.toolTip = "在画面上画箭头/方框（会录进视频）"
        pauseButton.toolTip = "暂停 / 继续"
        stopButton.toolTip = "停止并导出"
        discardButton.toolTip = "丢弃这段录制"

        normalStack.orientation = .horizontal
        normalStack.spacing = HUDMetrics.buttonSpacing
        normalStack.translatesAutoresizingMaskIntoConstraints = false
        for view in [annotateButton, pauseButton, stopButton, discardButton] {
            normalStack.addArrangedSubview(view)
        }

        markStack.orientation = .horizontal
        markStack.spacing = HUDMetrics.buttonSpacing
        markStack.translatesAutoresizingMaskIntoConstraints = false
        markStack.isHidden = true
        let arrow = HUDTextButton(title: "箭头")
        arrow.onTap = { [weak self] in self?.onSelectMarkTool?(.arrow) }
        let rect = HUDTextButton(title: "方框")
        rect.onTap = { [weak self] in self?.onSelectMarkTool?(.rect) }
        let clear = HUDTextButton(title: "清空")
        clear.onTap = { [weak self] in self?.onClearMarks?() }
        let done = HUDTextButton(title: "完成", primary: true)
        done.onTap = { [weak self] in self?.onAnnotateToggle?() }
        for view in [arrow, rect, clear, done] {
            markStack.addArrangedSubview(view)
        }

        for view in [dot, timeLabel, micIcon, statusLabel, normalStack, markStack] {
            root.addSubview(view)
        }

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: HUDMetrics.horizontalPadding),
            dot.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),

            timeLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            timeLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            timeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 58),

            micIcon.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 6),
            micIcon.centerYAnchor.constraint(equalTo: root.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: micIcon.trailingAnchor, constant: 6),
            statusLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: normalStack.leadingAnchor, constant: -8),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: markStack.leadingAnchor, constant: -8),

            normalStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HUDMetrics.horizontalPadding),
            normalStack.centerYAnchor.constraint(equalTo: root.centerYAnchor),

            markStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -HUDMetrics.horizontalPadding),
            markStack.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])

        // 麦克风图标隐藏时不该占位：把 statusLabel 的 leading 兜底到计时后面
        micLeading = statusLabel.leadingAnchor.constraint(equalTo: timeLabel.trailingAnchor, constant: 8)
        micLeading?.isActive = true
    }

    private var micLeading: NSLayoutConstraint?
    private var widthConstraint: NSLayoutConstraint?

    /// 标注态：把「标注/暂停/停止/丢弃」换成「箭头/方框/清空/完成」
    func setAnnotationMode(_ active: Bool) {
        normalStack.isHidden = active
        markStack.isHidden = !active
        resize(to: active ? markWidth : normalWidth)
    }

    /// 换按钮组会改总宽，保持中心不动，免得条子跑偏
    private func resize(to width: CGFloat) {
        guard abs(frame.width - width) > 0.5 else { return }
        let midX = frame.midX
        widthConstraint?.constant = width
        setContentSize(NSSize(width: width, height: HUDMetrics.height))
        setFrameOrigin(CGPoint(x: midX - width / 2, y: frame.origin.y))
    }

    /// 麦克风是否在录：开就显示小图标，关就不占位
    func setMicrophoneOn(_ on: Bool) {
        micIcon.isHidden = !on
        micLeading?.isActive = !on
    }

    /// 当前采集帧率：状态位一眼可辨，避免「设了 60 但实际还是 30」的错觉
    private var frameRate: Int = 30
    func setFrameRate(_ fps: Int) {
        frameRate = fps
        if statusLabel.stringValue == "录制中" || statusLabel.stringValue.hasSuffix("fps") {
            statusLabel.stringValue = "录制中 · \(fps) fps"
        }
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
        statusLabel.stringValue = paused ? "已暂停" : "录制中 · \(frameRate) fps"
        pauseButton.setSymbol(paused ? "play.fill" : "pause.fill")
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
}
