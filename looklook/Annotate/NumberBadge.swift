import CoreGraphics
import Foundation

/// 步骤编号徽章的三种形状（用户 2026-12-06 定的 P5 范围）
enum NumberShape: String, Codable, CaseIterable {
    case circle
    case roundedRect
    case hollowCircle
}

/// 编号徽章的几何与配色，预览和导出共用这一份，避免两套画法对不上。
enum NumberBadge {

    static let defaultSize: Double = 28
    static let sizeRange: ClosedRange<Double> = 16...96
    /// 圆角方形用的圆角比例（相对边长）
    static let cornerRatio: Double = 0.22

    /// 以点击点为中心、边长 = 编号尺寸的方框，夹在画布内
    static func rect(center: CGPoint, size: Double, canvas: CGSize) -> CGRect {
        let side = CGFloat(min(max(size, sizeRange.lowerBound), sizeRange.upperBound))
        var origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)
        origin.x = min(max(origin.x, 0), max(0, canvas.width - side))
        origin.y = min(max(origin.y, 0), max(0, canvas.height - side))
        return CGRect(origin: origin, size: CGSize(width: side, height: side))
    }

    /// 数字字号：边长的一半略多，两位数也不至于顶出边框
    static func fontSize(for rect: CGRect) -> CGFloat {
        rect.height * 0.5
    }

    /// 数字颜色：按底色亮度自动黑白，保证任何自定义底色都读得清
    static func textColor(on background: RGBAColor) -> RGBAColor {
        let luminance = 0.2126 * background.red + 0.7152 * background.green + 0.0722 * background.blue
        return luminance > 0.6 ? RGBAColor(red: 0.07, green: 0.07, blue: 0.08) : RGBAColor(red: 1, green: 1, blue: 1)
    }

    /// 下一个编号：现有最大号 + 1；没有编号就从 1 开始
    static func nextValue(in objects: [AnnotationObject]) -> Int {
        let maxValue = objects.filter { $0.tool == .number }.compactMap(\.numberValue).max() ?? 0
        return maxValue + 1
    }

    /// 删除后的重排值：按现有顺序从 1 起连号
    static func renumbered(_ objects: [AnnotationObject]) -> [(UUID, Int)] {
        objects.filter { $0.tool == .number }.enumerated().map { ($0.element.id, $0.offset + 1) }
    }
}
