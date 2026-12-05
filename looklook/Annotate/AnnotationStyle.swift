import CoreGraphics
import Foundation

enum AnnotationTool: String, Codable, CaseIterable {
    case select
    case rect
    case arrow
    case pen
    case mosaic
    case text

    var toolbarAction: ToolbarAction? {
        switch self {
        case .select: return .select
        case .rect: return .rect
        case .arrow: return .arrow
        case .pen: return .pen
        case .mosaic: return .mosaic
        case .text: return .text
        }
    }
}

enum ArrowHead: String, Codable, CaseIterable {
    case solid      // 常规箭头（实心三角）
    case hollow     // 空心箭头
    case line       // 直线（无箭头）
}

enum MosaicMode: String, Codable, CaseIterable {
    case pixelate, blur, solid
}

enum TextAlignmentOption: String, Codable, CaseIterable {
    case left, center, right
}

/// 颜色用 hex 存储，避免 NSColor 的 Codable 兼容问题。
struct RGBAColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let red = RGBAColor(red: 1, green: 0.23, blue: 0.19, alpha: 1)

    var hexString: String {
        String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

enum ShapeKind: String, Codable, CaseIterable {
    case rect
    case ellipse
}

struct AnnotationStyle: Codable, Equatable {
    /// 粗细范围：1pt 到 50pt，连续无级（用户 2026-12-04：最细像发丝，最粗像粗笔刷）
    static let maxLineWidth: Double = 50
    static let minLineWidth: Double = 1

    /// 一档滚轮对应的粗细倍率：小号更细、中号正常、大号加速（用户 2026-12-05：按 PS 手感，不能跳变）
    static func widthGain(for width: Double) -> Double {
        switch width {
        case ..<10: return 1.12
        case ..<30: return 1.20
        default: return 1.30
        }
    }

    /// 滚轮一档：等比步进，越粗走得越快，但任何一档都不会从最小跳到最大
    static func adjustedWidth(from width: Double, step: Double) -> Double {
        guard step != 0 else { return width }
        let raw = width * pow(widthGain(for: width), step)
        let rounded = (raw * 10).rounded() / 10
        return min(maxLineWidth, max(minLineWidth, rounded))
    }

    /// 字号一档：小字半磅、中段一磅、大字两磅
    static func adjustedFontSize(from size: Double, step: Double) -> Double {
        guard step != 0 else { return size }
        let delta: Double = size < 14 ? 0.5 : (size < 40 ? 1 : 2)
        return min(160, max(8, size + delta * step))
    }

    /// 圆点直径按面积感知映射（开方）：1pt 与 5pt 的差别肉眼看得见，40 与 50 不至于挤满方块
    static func dotDiameter(for width: Double, smallest: CGFloat = 5, largest: CGFloat = 22) -> CGFloat {
        let ratio = (width - minLineWidth) / (maxLineWidth - minLineWidth)
        let eased = sqrt(Swift.max(0, Swift.min(1, ratio)))
        return smallest + (largest - smallest) * CGFloat(eased)
    }

    var color: RGBAColor = .red
    var lineWidth: Double = 3

    var filled: Bool = false
    var cornerRadius: Double = 0
    /// 矩形工具的两种形状：矩形 / 圆形（椭圆）
    var shape: ShapeKind = .rect

    var arrowHead: ArrowHead = .solid

    var smoothing: Double = 0.5

    var mosaicMode: MosaicMode = .pixelate
    var mosaicStrength: Double = 0.5
    var mosaicBrushSize: Double = 24

    var fontSize: Double = 16
    /// nil = 系统默认字体
    var fontName: String?
    var bold: Bool = false
    var italic: Bool = false
    var monospaced: Bool = false
    var alignment: TextAlignmentOption = .left
    var textBackground: RGBAColor?

    /// 每种工具独立记忆一套默认样式（基线 §4.4）。
    static func `default`(for tool: AnnotationTool) -> AnnotationStyle {
        var style = AnnotationStyle()
        switch tool {
        case .select:
            break
        case .rect:
            style.lineWidth = 5
        case .arrow:
            style.lineWidth = 5
            style.arrowHead = .solid
        case .pen:
            style.lineWidth = 5
        case .mosaic:
            style.lineWidth = 1
            style.mosaicMode = .pixelate
            style.mosaicStrength = 0.5
        case .text:
            style.lineWidth = 1
            style.fontSize = 16
        }
        return style
    }
}
