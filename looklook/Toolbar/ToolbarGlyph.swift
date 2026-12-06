import AppKit

/// 系统符号表里找不到合适语义的图标，自己画成 template 图，跟随 tint 变色。
///
/// 长截图：中间一页纸，左边虚线向下箭头、右边实线向上箭头——
/// 用户 2026-12-06 给的效果图就是这个语意（一页 + 上下两个方向），
/// SF 的 `arrow.up.and.down` 只像"调高度"，`arrow.down.doc` 又和"保存"太像。
enum ToolbarGlyph {

    static func scrollCapture(pointSize: CGFloat) -> NSImage {
        // 在 24×24 的网格上画，再整体缩放到实际点数，比例才好调
        let design: CGFloat = 24
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: false) { _ in
            let k = pointSize / design
            let line = 2.2 * k
            NSColor.black.setStroke()

            // 左边那页（占大半个图标，别做太窄，19pt 下会糊）
            let page = NSRect(x: 3.2 * k, y: 3.0 * k, width: 9.0 * k, height: 18.0 * k)
            let pagePath = NSBezierPath(roundedRect: page, xRadius: 2.4 * k, yRadius: 2.4 * k)
            pagePath.lineWidth = line
            pagePath.stroke()

            // 右边一个向下箭头：长截图就是往下滚，只留一个方向才看得清
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: 19.4 * k, y: 21 * k))
            tail.line(to: NSPoint(x: 19.4 * k, y: 7.6 * k))
            tail.lineWidth = line
            tail.lineCapStyle = .round
            tail.stroke()

            let head = NSBezierPath()
            head.move(to: NSPoint(x: 16.0 * k, y: 11.2 * k))
            head.line(to: NSPoint(x: 19.4 * k, y: 4.2 * k))
            head.line(to: NSPoint(x: 22.8 * k, y: 11.2 * k))
            head.lineWidth = line
            head.lineCapStyle = .round
            head.lineJoinStyle = .round
            head.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}
