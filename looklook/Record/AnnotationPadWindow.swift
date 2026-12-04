import AppKit

/// 录制期的标注画布：正好盖住录制区域，只有在标注态才吃鼠标。
///
/// 它自己也把已画的标注显示在屏幕上（停留后淡出），和成片里的效果保持一致；
/// 窗口本身被录制过滤器排除，所以成片里的标注来自 `RecordingAnnotationStore` 的逐帧合成。
final class AnnotationPadWindow: NSWindow {

    var onCommit: ((RecordingMark) -> Void)?
    var tool: RecordingMark.Kind = .arrow {
        didSet { (contentView as? AnnotationPadView)?.tool = tool }
    }

    /// 进/出标注态：进去才接收鼠标，否则完全穿透，用户继续操作被录的 App
    var isDrawing: Bool = false {
        didSet {
            ignoresMouseEvents = !isDrawing
            (contentView as? AnnotationPadView)?.isIdle = !isDrawing
        }
    }

    init(region: CGRect) {
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? region.maxY)
        let appKit = geometry.appKitRect(fromQuartz: region)
        super.init(contentRect: appKit,
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false

        let view = AnnotationPadView(frame: CGRect(origin: .zero, size: appKit.size))
        view.scale = 1
        view.onCommit = { [weak self] mark in
            self?.onCommit?(mark)
            self?.contentView?.needsDisplay = true
        }
        contentView = view
    }

    /// 清屏并开始新的计时
    func resetMarks() {
        (contentView as? AnnotationPadView)?.marks.removeAll()
        contentView?.needsDisplay = true
    }
}

/// 画布本体：y 向下（和标注坐标一致），鼠标画、按时淡出
final class AnnotationPadView: NSView {

    var onCommit: ((RecordingMark) -> Void)?
    var tool: RecordingMark.Kind = .arrow { didSet { needsDisplay = true } }
    var isIdle = true { didSet { window?.invalidateCursorRects(for: self) } }
    var scale: CGFloat = 1

    fileprivate struct Displayed {
        var mark: RecordingMark
        var at: Date
    }

    fileprivate var marks: [Displayed] = []

    /// 只读的标记数量，供自检与诊断使用。
    var markCount: Int { marks.count }
    private var drafting: RecordingMark?
    private var anchor: CGPoint?
    private var fadeTimer: Timer?
    private let hold: TimeInterval = 3.0
    private let fade: TimeInterval = 0.5

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isIdle ? .arrow : .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        for item in marks {
            let alpha = self.alpha(for: item)
            guard alpha > 0 else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            drawMark(item.mark, scale: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let drafting { drawMark(drafting, scale: 1) }
    }

    private func drawMark(_ mark: RecordingMark, scale: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // 视图是 flipped（y 向下），CGContext 仍是 y 向上：翻一次再画
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        mark.draw(in: context, scale: scale)
        context.restoreGState()
    }

    private func alpha(for item: Displayed) -> CGFloat {
        let age = Date().timeIntervalSince(item.at)
        if age <= hold { return 1 }
        return max(0, min(1, 1 - (age - hold) / fade))
    }

    override func mouseDown(with event: NSEvent) {
        guard !isIdle else { return }
        let point = convert(event.locationInWindow, from: nil)
        anchor = point
        drafting = RecordingMark(kind: tool, start: point, end: point,
                                 color: .systemRed, lineWidth: 4)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isIdle, let anchor, var draft = drafting else { return }
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.shift) {
            draft.kind = .rect
        }
        draft.start = anchor
        draft.end = point
        drafting = draft
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard !isIdle else { return }
        defer {
            drafting = nil
            anchor = nil
            needsDisplay = true
        }
        guard var mark = drafting else { return }
        mark.end = convert(event.locationInWindow, from: nil)
        let distance = hypot(mark.end.x - mark.start.x, mark.end.y - mark.start.y)
        guard distance > 6 else { return }          // 点一下不算标注
        marks.append(Displayed(mark: mark, at: Date()))
        onCommit?(mark)
        startFadeTimer()
    }

    /// 只在有标注时跑定时器，画完 3.5 秒后自然清空
    private func startFadeTimer() {
        guard fadeTimer == nil else { return }
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.marks.removeAll { Date().timeIntervalSince($0.at) > self.hold + self.fade + 0.1 }
            self.needsDisplay = true
            if self.marks.isEmpty {
                timer.invalidate()
                self.fadeTimer = nil
            }
        }
    }
}
