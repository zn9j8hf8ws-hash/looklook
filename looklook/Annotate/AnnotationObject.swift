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
    var style: AnnotationStyle

    init(id: UUID = UUID(),
         tool: AnnotationTool,
         rect: CGRect,
         points: [CGPoint] = [],
         text: String? = nil,
         style: AnnotationStyle) {
        self.id = id
        self.tool = tool
        self.rect = rect
        self.points = points
        self.text = text
        self.style = style
    }

    var isDegenerate: Bool {
        switch tool {
        case .pen:
            return points.count < 2
        case .arrow:
            return points.count < 2 || hypot(points[0].x - points[1].x, points[0].y - points[1].y) < 3
        case .text:
            return (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return rect.width < 2 || rect.height < 2
        }
    }

    func hitTest(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch tool {
        case .rect, .mosaic, .text:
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
