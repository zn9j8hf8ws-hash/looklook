import AppKit

/// 接缝纠错：把某条接缝放大到 1:1，用方向键在该接缝处丢掉/还回若干行。
///
/// 长截图最典型的错法是偏移多算一点，接缝处重复了一小段内容。这里可以实时把重复的行掐掉，
/// 不用整张重截。丢行只改条带的取值范围，不复制像素，所以按一下就能看到结果。
///
/// 说明：这个功能只能「减」不能「补」——多出来的行能删，缺失的行没像素可造，只能重截。
@MainActor
final class LongShotSeamEditor: NSPanel {

    private let canvas: ScrollCanvas
    private let onFinish: (CGImage?) -> Void

    private let header = NSTextField(labelWithString: "")
    private let loupe = LoupeView()
    private var seams: [(index: Int, y: Int)] = []
    private var selected = 0
    private var panX = 0

    private static let contentWidth: CGFloat = 780
    private static let contentHeight: CGFloat = 520
    private static let loupeRows = 360

    init(canvas: ScrollCanvas, onFinish: @escaping (CGImage?) -> Void) {
        self.canvas = canvas
        self.onFinish = onFinish
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: Self.contentHeight),
                   styleMask: [.titled, .closable],
                   backing: .buffered, defer: false)
        title = "调整接缝"
        level = .normal
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces]

        let root = NSView(frame: NSRect(x: 0, y: 0, width: Self.contentWidth, height: Self.contentHeight))
        contentView = root

        header.font = .systemFont(ofSize: 11)
        header.textColor = .secondaryLabelColor
        header.frame = NSRect(x: 16, y: Self.contentHeight - 30, width: Self.contentWidth - 32, height: 18)
        header.autoresizingMask = [.width, .minYMargin]
        root.addSubview(header)

        let loupeHeight = Self.contentHeight - 80
        loupe.frame = NSRect(x: 12, y: 52, width: Self.contentWidth - 24, height: loupeHeight)
        loupe.autoresizingMask = [.width, .height]
        loupe.onPan = { [weak self] delta in self?.pan(by: delta) }
        root.addSubview(loupe)

        let finish = NSButton(title: "完成", target: self, action: #selector(finishTapped))
        finish.bezelStyle = .rounded
        finish.frame = NSRect(x: Self.contentWidth - 190, y: 12, width: 84, height: 28)
        finish.autoresizingMask = [.minXMargin, .maxYMargin]
        finish.keyEquivalent = "\r"
        root.addSubview(finish)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.frame = NSRect(x: Self.contentWidth - 100, y: 12, width: 84, height: 28)
        cancel.autoresizingMask = [.minXMargin, .maxYMargin]
        cancel.keyEquivalent = "\u{1b}"
        root.addSubview(cancel)

        seams = canvas.seamPositions
        refresh()
    }

    // MARK: - 状态

    private func refresh() {
        guard !seams.isEmpty else {
            header.stringValue = "没有接缝可调（只有一屏）"
            loupe.image = nil
            return
        }
        selected = min(max(0, selected), seams.count - 1)
        let seam = seams[selected]
        let dropped = canvas.droppedRows(at: seam.index)
        header.stringValue = "接缝 \(selected + 1)/\(seams.count) · 第 \(seam.y) 行 · 已丢 \(dropped) px "
            + "· ↑↓ 微调 1px（⇧ 10px） · Tab 换接缝 · ←→ 平移 · ⏎ 完成"
        let band = canvas.band(around: seam.y, rows: Self.loupeRows,
                              width: Int(Self.contentWidth - 24), panX: panX)
        loupe.image = band
        loupe.seamOffset = seam.y - max(0, seam.y - Self.loupeRows / 2)
    }

    private func maxPanX() -> Int {
        guard let image = canvas.image else { return 0 }
        return max(0, image.width - Int(Self.contentWidth - 24))
    }

    private func pan(by delta: Int) {
        panX = min(max(0, panX + delta), maxPanX())
        refresh()
    }

    // MARK: - 键盘

    override var canBecomeKey: Bool { true }

    /// 外部（Esc 监听）调用：等同点「取消」
    func escapeCancel() { cancelTapped() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            escapeCancel()
            return
        }
        guard !seams.isEmpty else { return super.keyDown(with: event) }
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 126: adjust(drop: -step)          // ↑ 还回内容（把下边往上挪的反向）
        case 125: adjust(drop: step)           // ↓ 丢掉内容
        case 48: select(offset: event.modifierFlags.contains(.shift) ? -1 : 1)   // Tab
        case 123: pan(by: -40)                 // ←
        case 124: pan(by: 40)                  // →
        default: super.keyDown(with: event)
        }
    }

    private func adjust(drop delta: Int) {
        let seam = seams[selected]
        guard canvas.adjustSeam(seam.index, drop: delta) else { NSSound.beep(); return }
        seams = canvas.seamPositions
        refresh()
    }

    private func select(offset: Int) {
        guard !seams.isEmpty else { return }
        selected = (selected + offset + seams.count) % seams.count
        refresh()
    }

    // MARK: - 按钮

    @objc private func finishTapped() { close(with: canvas.image) }

    @objc private func cancelTapped() { close(with: nil) }

    private func close(with image: CGImage?) {
        onFinish(image)
        orderOut(nil)
    }

    // MARK: - 放大视图

    private final class LoupeView: NSView {

        var image: CGImage?
        /// 接缝在这一条横带里的行位置（从带子顶部算）
        var seamOffset: Int = 0
        /// 触控板横向滑动：给外面做平移
        var onPan: ((Int) -> Void)?

        override var isOpaque: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.black.setFill()
            bounds.fill()
            guard let image else { return }
            let size = CGSize(width: image.width, height: image.height)
            // 1:1 画在中间；图比视图窄就居中，宽就贴左（外面负责平移）
            let originX = max(0, (bounds.width - size.width) / 2)
            let originY = bounds.height - size.height
            NSGraphicsContext.current?.cgContext.draw(image, in: CGRect(x: originX, y: max(0, originY),
                                                                       width: size.width, height: size.height))
            // 接缝线：红虚线，标出「下面这段是从这里接上的」
            let seamY = bounds.height - CGFloat(seamOffset)
            guard seamY >= 0, seamY <= bounds.height else { return }
            let line = NSBezierPath()
            line.move(to: CGPoint(x: 0, y: seamY))
            line.line(to: CGPoint(x: bounds.width, y: seamY))
            line.setLineDash([6, 4], count: 2, phase: 0)
            line.lineWidth = 1
            NSColor.systemRed.withAlphaComponent(0.9).setStroke()
            line.stroke()
        }

        override func scrollWheel(with event: NSEvent) {
            // 横向滚（含触控板左右滑）：平移一下看别处
            let delta = event.scrollingDeltaX != 0 ? event.scrollingDeltaX : event.scrollingDeltaY
            guard abs(delta) > 0.1 else { return }
            onPan?(Int(delta.rounded()))
        }
    }
}
