import AppKit

/// 录制范围的边框：从倒计时开始一直显示到录制结束。
///
/// 用户抱怨过「开始录制时不知道在录哪一块」——HUD 只说明状态，不标范围。
/// 这个窗口只画边框与四角，不吃鼠标事件；它的 windowNumber 同样交给
/// `SCContentFilter(excludingWindows:)` 排除，所以不会出现在成片里。
final class RecordingRegionFrame: NSWindow {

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
        contentView = RegionFrameView(frame: CGRect(origin: .zero, size: appKit.size))
    }
}

final class RegionFrameView: NSView {

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let stroke: CGFloat = 2
        let inset = bounds.insetBy(dx: stroke / 2, dy: stroke / 2)

        // 外层深色打底，浅色背景上也看得清
        NSColor.black.withAlphaComponent(0.45).setStroke()
        let backing = NSBezierPath(rect: inset)
        backing.lineWidth = stroke + 1
        backing.stroke()

        NSColor.systemRed.setStroke()
        let border = NSBezierPath(rect: inset)
        border.lineWidth = stroke
        border.stroke()

        // 四角短角标，比整圈虚线更不抢画面
        let tick: CGFloat = 14
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.minX + tick, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.minY + tick)),
            (CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.maxX - tick, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY + tick)),
            (CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.minX + tick, y: bounds.maxY), CGPoint(x: bounds.minX, y: bounds.maxY - tick)),
            (CGPoint(x: bounds.maxX, y: bounds.maxY), CGPoint(x: bounds.maxX - tick, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY - tick))
        ]
        let marks = NSBezierPath()
        for (corner, horizontal, vertical) in corners {
            marks.move(to: horizontal)
            marks.line(to: corner)
            marks.line(to: vertical)
        }
        // 先黑后白：浅色背景上角标也看得见
        marks.lineWidth = 5
        NSColor.black.withAlphaComponent(0.45).setStroke()
        marks.stroke()
        marks.lineWidth = 3
        NSColor.white.setStroke()
        marks.stroke()
    }
}
