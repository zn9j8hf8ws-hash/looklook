import CoreGraphics
import Foundation

/// looklook 内部只有两套全局坐标，业务代码不得凭直觉混用：
///
/// - `quartz`：ScreenCaptureKit / CGWindow 使用的全局坐标。原点在主显示器左上角，y 向下，单位点。
/// - `appKit`：NSScreen / NSWindow 使用的全局坐标。原点在主显示器左下角，y 向上，单位点。
///
/// 两者之间只允许通过本文件的函数转换。
struct ScreenGeometry: Equatable {

    /// 主显示器（origin 为 0,0 的那块屏）的高度，单位点。
    let primaryHeight: CGFloat

    init(primaryHeight: CGFloat) {
        self.primaryHeight = primaryHeight
    }

    func quartzRect(fromAppKit rect: CGRect) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    func appKitRect(fromQuartz rect: CGRect) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    func quartzPoint(fromAppKit point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    func appKitPoint(fromQuartz point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }
}

// MARK: - 显示器几何

struct DisplayGeometry: Equatable {
    let displayID: UInt32
    /// 全局点坐标（quartz），即 SCDisplay.frame。
    let quartzFrame: CGRect
    /// 该显示器的物理像素尺寸。
    let pixelSize: CGSize

    var scale: CGFloat {
        guard quartzFrame.width > 0 else { return 1 }
        return pixelSize.width / quartzFrame.width
    }

    init(displayID: UInt32, quartzFrame: CGRect, pixelSize: CGSize) {
        self.displayID = displayID
        self.quartzFrame = quartzFrame
        self.pixelSize = pixelSize
    }
}

// MARK: - 选区

enum SelectionMath {

    /// 把任意两个对角点整理成宽高为正的矩形。
    static func normalized(from anchor: CGPoint, to current: CGPoint) -> CGRect {
        CGRect(x: min(anchor.x, current.x),
               y: min(anchor.y, current.y),
               width: abs(current.x - anchor.x),
               height: abs(current.y - anchor.y))
    }

    static func normalized(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: rect.minY, width: abs(rect.width), height: abs(rect.height))
    }

    /// 收缩到给定边界内；完全在外时返回 nil，避免出现 0×0 或负尺寸选区。
    static func clamped(_ rect: CGRect, to bounds: CGRect) -> CGRect? {
        let r = normalized(rect).intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        return r
    }

    static func nudged(_ rect: CGRect, dx: CGFloat, dy: CGFloat, bounds: CGRect) -> CGRect {
        var r = rect.offsetBy(dx: dx, dy: dy)
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        return r
    }

    /// 命中八个锚点中的哪一个（handle 边长的一半为 tolerance）。
    enum Anchor: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    static func anchor(at point: CGPoint, in rect: CGRect, tolerance: CGFloat) -> Anchor? {
        let hasLeft = abs(point.x - rect.minX) <= tolerance
        let hasRight = abs(point.x - rect.maxX) <= tolerance
        let hasTop = abs(point.y - rect.minY) <= tolerance
        let hasBottom = abs(point.y - rect.maxY) <= tolerance
        let inX = point.x >= rect.minX - tolerance && point.x <= rect.maxX + tolerance
        let inY = point.y >= rect.minY - tolerance && point.y <= rect.maxY + tolerance
        guard inX, inY else { return nil }

        switch (hasTop, hasBottom, hasLeft, hasRight) {
        case (true, _, true, _): return .topLeft
        case (true, _, _, true): return .topRight
        case (_, true, true, _): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .top
        case (_, true, _, _): return .bottom
        case (_, _, true, _): return .left
        case (_, _, _, true): return .right
        default: return nil
        }
    }

    /// 拖动锚点后的新矩形（保持最小 1pt）。
    static func resized(_ rect: CGRect, anchor: Anchor, to point: CGPoint, bounds: CGRect) -> CGRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        let p = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                        y: min(max(point.y, bounds.minY), bounds.maxY))

        switch anchor {
        case .topLeft: minX = p.x; minY = p.y
        case .top: minY = p.y
        case .topRight: maxX = p.x; minY = p.y
        case .right: maxX = p.x
        case .bottomRight: maxX = p.x; maxY = p.y
        case .bottom: maxY = p.y
        case .bottomLeft: minX = p.x; maxY = p.y
        case .left: minX = p.x
        }

        if maxX - minX < 1 { maxX = minX + 1 }
        if maxY - minY < 1 { maxY = minY + 1 }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// MARK: - 多显示器合成计划

struct CompositeTile: Equatable {
    let displayID: UInt32
    /// 该显示器图像内部、以像素为单位的源矩形。
    let source: CGRect
    /// 目标画布内、以像素为单位的落点。
    let destination: CGRect
}

struct CompositePlan: Equatable {
    let pixelSize: CGSize
    let tiles: [CompositeTile]
}

enum CompositePlanner {

    /// 按选区与各显示器的交集切块。不同缩放比混排时，以覆盖面积最大的显示器缩放比为基准，
    /// 其余显示器按该比例缩放贴入，边缘按像素取整以避免拼缝。
    static func plan(selection rawSelection: CGRect, displays: [DisplayGeometry]) -> CompositePlan? {
        let selection = SelectionMath.normalized(rawSelection)
        guard selection.width >= 1, selection.height >= 1 else { return nil }

        let hits = displays.compactMap { display -> (DisplayGeometry, CGRect)? in
            let inter = selection.intersection(display.quartzFrame)
            guard !inter.isNull, inter.width > 0.5, inter.height > 0.5 else { return nil }
            return (display, inter)
        }
        guard let reference = hits.max(by: { area($0.1) < area($1.1) })?.0 else { return nil }

        let refScale = reference.scale
        let canvas = CGSize(width: max(1, (selection.width * refScale).rounded()),
                            height: max(1, (selection.height * refScale).rounded()))

        let tiles: [CompositeTile] = hits.compactMap { display, inter in
            let x0 = ((inter.minX - selection.minX) * refScale).rounded()
            let x1 = ((inter.maxX - selection.minX) * refScale).rounded()
            let y0 = ((inter.minY - selection.minY) * refScale).rounded()
            let y1 = ((inter.maxY - selection.minY) * refScale).rounded()
            let width = min(max(0, x1 - x0), canvas.width - x0)
            let height = min(max(0, y1 - y0), canvas.height - y0)
            guard width >= 1, height >= 1 else { return nil }

            let scale = display.scale
            let source = CGRect(x: (inter.minX - display.quartzFrame.minX) * scale,
                                y: (inter.minY - display.quartzFrame.minY) * scale,
                                width: inter.width * scale,
                                height: inter.height * scale)
            return CompositeTile(displayID: display.displayID,
                                 source: source.integral,
                                 destination: CGRect(x: x0, y: y0, width: width, height: height))
        }

        guard !tiles.isEmpty else { return nil }
        return CompositePlan(pixelSize: canvas, tiles: tiles)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.width * rect.height
    }
}
