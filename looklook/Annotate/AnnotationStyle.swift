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
    case solid      // 实心三角
    case hollow     // 空心三角
    case thin       // 细线 V
    case dot        // 圆点端点
    case bar        // 垂直短横（T 形）
    case double     // 两端三角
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

    /// 粗细档位（用户 2026-12-04 指定）：1 / 5 / 10 / 15 / 20 / 30 / 40 / 50
    static let lineWidthSteps: [Double] = [1, 5, 10, 15, 20, 30, 40, 50]

    /// 滚轮在档位间前后跳；当前值不在档位上时，先吸附到相邻档
    static func steppedWidth(from width: Double, up: Bool) -> Double {
        let steps = lineWidthSteps
        if up {
            return steps.first(where: { $0 > width + 0.01 }) ?? steps[steps.count - 1]
        }
        return steps.last(where: { $0 < width - 0.01 }) ?? steps[0]
    }

    /// 圆点直径按档位序号线性映射，50 最粗＝最大圆点
    static func dotDiameter(for width: Double, min: CGFloat = 5, max: CGFloat = 22) -> CGFloat {
        let steps = lineWidthSteps
        let index = steps.firstIndex(where: { $0 >= width - 0.01 }) ?? steps.count - 1
        let ratio = CGFloat(index) / CGFloat(steps.count - 1)
        return min + (max - min) * ratio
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
