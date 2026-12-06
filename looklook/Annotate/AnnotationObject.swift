import CoreGraphics
import Foundation

/// 一个标注对象。坐标统一为「画布坐标」：原点在选区左上角，y 向下，单位为点。
struct AnnotationObject: Identifiable, Codable, Equatable {

    let id: UUID
    let tool: AnnotationTool
    var rect: CGRect
    /// 画笔轨迹；箭头用首尾两点。
    var points: [CGPoint]
    var text: String?
    /// 步骤编号的值（1 起连号）；只有 number 工具用
    var numberValue: Int?
    var style: AnnotationStyle
    /// 绕 rect 中心的旋转角（弧度，顺时针为正，画布坐标）
    var rotation: CGFloat = 0
    /// 文字宽度模式：.autoWidth 跟着文字长；.fixedWidth(w) 固定宽度并换行
    var layoutMode: TextLayoutMode = .autoWidth

    init(id: UUID = UUID(),
         tool: AnnotationTool,
         rect: CGRect,
         points: [CGPoint] = [],
         text: String? = nil,
         numberValue: Int? = nil,
         style: AnnotationStyle,
         rotation: CGFloat = 0,
         layoutMode: TextLayoutMode = .autoWidth) {
        self.id = id
        self.tool = tool
        self.rect = rect
        self.points = points
        self.text = text
        self.numberValue = numberValue
        self.style = style
        self.rotation = rotation
        self.layoutMode = layoutMode
    }

    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// 把画布坐标点反向旋转到对象的本地坐标（用于命中测试与缩放）
    func unrotated(_ point: CGPoint) -> CGPoint {
        guard rotation != 0 else { return point }
        let c = center
        let dx = point.x - c.x
        let dy = point.y - c.y
        let cosA = cos(-rotation)
        let sinA = sin(-rotation)
        return CGPoint(x: c.x + dx * cosA - dy * sinA,
                       y: c.y + dx * sinA + dy * cosA)
    }

    var isDegenerate: Bool {
        switch tool {
        case .pen:
            return points.count < 2
        case .arrow:
            return points.count < 2 || hypot(points[0].x - points[1].x, points[0].y - points[1].y) < 3
        case .text:
            return (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .number:
            return numberValue == nil
        default:
            return rect.width < 2 || rect.height < 2
        }
    }

    func hitTest(_ rawPoint: CGPoint, tolerance: CGFloat) -> Bool {
        let point = unrotated(rawPoint)
        switch tool {
        case .rect, .mosaic, .text, .number:
            if style.filled && tool == .rect { return rect.contains(point) }
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .arrow:
            guard points.count >= 2 else { return false }
            return GeometryMath.distance(from: point, toSegment: points[0], points[1]) <= max(style.lineWidth, 6) + tolerance
        case .pen:
            guard points.count >= 2 else { return false }
            for index in 1..<points.count {
                if GeometryMath.distance(from: point, toSegment: points[index - 1], points[index]) <= max(style.lineWidth, 6) + tolerance {
                    return true
                }
            }
            return false
        case .select:
            return false
        }
    }

    /// 拖拽对象时的边界；画笔与箭头用点集计算。
    static func bounds(tool: AnnotationTool, points: [CGPoint], rect: CGRect) -> CGRect {
        switch tool {
        case .pen, .arrow:
            guard let first = points.first else { return rect }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for point in points {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
            }
            return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        default:
            return rect
        }
    }
}

enum GeometryMath {

    static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0.0001 else {
            return hypot(point.x - a.x, point.y - a.y)
        }
        var t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared
        t = max(0, min(1, t))
        let projected = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(point.x - projected.x, point.y - projected.y)
    }
}
