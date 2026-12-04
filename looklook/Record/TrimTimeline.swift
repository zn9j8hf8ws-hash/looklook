import AppKit

/// 裁剪窗口的时间轴：一条轨道上有三样东西——起止两个把手、一个播放头。
///
/// 用系统的 NSSlider 只能表达"播到哪"，表达不了"要哪一段"，用户得靠两个数字标签脑补区间。
/// 这里把区间直接画出来，拖动把手就是改区间，拖播放头就是预览。
final class TrimTimeline: NSControl {

    var onSeek: ((CGFloat) -> Void)?
    var onChange: ((CGFloat, CGFloat) -> Void)?

    /// 归一化到 0…1
    private(set) var startFraction: CGFloat = 0
    private(set) var endFraction: CGFloat = 1
    private(set) var playheadFraction: CGFloat = 0

    private enum DragTarget { case start, end, playhead }
    private var dragTarget: DragTarget?

    private let trackHeight: CGFloat = 4
    private let handleRadius: CGFloat = 5.5
    private let sideInset: CGFloat = 10

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 22)
    }

    func setRange(start: CGFloat, end: CGFloat) {
        startFraction = min(max(0, start), 1)
        endFraction = min(max(startFraction, end), 1)
        needsDisplay = true
    }

    func setPlayhead(_ fraction: CGFloat) {
        playheadFraction = min(max(0, fraction), 1)
        needsDisplay = true
    }

    private var usableWidth: CGFloat { max(1, bounds.width - sideInset * 2) }

    private func x(for fraction: CGFloat) -> CGFloat {
        sideInset + fraction * usableWidth
    }

    private func fraction(forX x: CGFloat) -> CGFloat {
        min(max(0, (x - sideInset) / usableWidth), 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let midY = bounds.midY
        let trackRect = NSRect(x: sideInset, y: midY - trackHeight / 2,
                               width: usableWidth, height: trackHeight)
        Theme.Palette.separator.setFill()
        NSBezierPath(roundedRect: trackRect, xRadius: trackHeight / 2, yRadius: trackHeight / 2).fill()

        let rangeRect = NSRect(x: x(for: startFraction), y: trackRect.minY,
                               width: x(for: endFraction) - x(for: startFraction),
                               height: trackHeight)
        Theme.Palette.accent.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: rangeRect, xRadius: trackHeight / 2, yRadius: trackHeight / 2).fill()

        // 播放头：细线 + 顶部小圆点
        let playX = x(for: playheadFraction)
        Theme.Palette.accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: playX - 1, y: midY - 7, width: 2, height: 14),
                     xRadius: 1, yRadius: 1).fill()
        NSBezierPath(ovalIn: NSRect(x: playX - 3, y: midY + 6, width: 6, height: 6)).fill()

        // 两个把手：白芯 + 强调色环
        for fraction in [startFraction, endFraction] {
            let center = CGPoint(x: x(for: fraction), y: midY)
            let outer = NSRect(x: center.x - handleRadius, y: center.y - handleRadius,
                               width: handleRadius * 2, height: handleRadius * 2)
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(ovalIn: outer).fill()
            Theme.Palette.accent.setStroke()
            let ring = NSBezierPath(ovalIn: outer.insetBy(dx: 0.5, dy: 0.5))
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let distance: (DragTarget, CGFloat) -> CGFloat = { target, x in
            let targetX: CGFloat
            switch target {
            case .start: targetX = self.x(for: self.startFraction)
            case .end: targetX = self.x(for: self.endFraction)
            case .playhead: targetX = self.x(for: self.playheadFraction)
            }
            return abs(x - targetX)
        }
        let x = point.x
        let candidates: [DragTarget] = [.start, .end, .playhead]
        let nearest = candidates.min { distance($0, x) < distance($1, x) } ?? .playhead
        // 点在轨道中间且离三个都不近，就当跳播放头
        dragTarget = distance(nearest, x) <= 10 ? nearest : .playhead
        apply(point: point)
    }

    override func mouseDragged(with event: NSEvent) {
        apply(point: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        dragTarget = nil
    }

    private func apply(point: CGPoint) {
        let value = fraction(forX: point.x)
        switch dragTarget {
        case .start:
            startFraction = min(value, endFraction - 0.005)
        case .end:
            endFraction = max(value, startFraction + 0.005)
        case .playhead, .none:
            break
        }
        if dragTarget != .start && dragTarget != .end {
            playheadFraction = value
            onSeek?(value)
        }
        onChange?(startFraction, endFraction)
        needsDisplay = true
    }
}
