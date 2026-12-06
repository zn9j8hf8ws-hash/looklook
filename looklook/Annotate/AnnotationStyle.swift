import CoreGraphics
import Foundation

enum AnnotationTool: String, Codable, CaseIterable {
    case select
    case rect
    case arrow
    case pen
    case mosaic
    case text
    case number

    var toolbarAction: ToolbarAction? {
        switch self {
        case .select: return .select
        case .rect: return .rect
        case .arrow: return .arrow
        case .pen: return .pen
        case .mosaic: return .mosaic
        case .text: return .text
        case .number: return .number
        }
    }
}

enum ArrowHead: String, Codable, CaseIterable {
    case solid      // 常规箭头（实心三角）
    case hollow     // 空心箭头
    case line       // 直线（无箭头）
}

/// 画笔外观。只控制「怎么画」，不碰颜色和粗细（用户要求三者独立）
enum PenStyle: String, Codable, CaseIterable {
    case standard
    case highlighter
    case dashed
    case glow

    var title: String {
        switch self {
        case .standard: return "标准画笔"
        case .highlighter: return "荧光笔"
        case .dashed: return "虚线画笔"
        case .glow: return "柔光画笔"
        }
    }
}

/// 箭头杆型：箭头头部的填充方式仍由 `ArrowHead` 决定
enum ShaftStyle: String, Codable, CaseIterable {
    case solid
    case dashed
    case double
}

/// 设置页暴露的四个箭头预设：一个预设 = 一种头部 + 一种杆型
enum ArrowPreset: String, Codable, CaseIterable {
    case standardRounded
    case solidRounded
    case dashedRounded
    case doubleRounded

    var title: String {
        switch self {
        case .standardRounded: return "标准圆角"
        case .solidRounded: return "实心圆角"
        case .dashedRounded: return "虚线圆角"
        case .doubleRounded: return "双线圆角"
        }
    }

    var head: ArrowHead {
        switch self {
        case .standardRounded: return .hollow
        default: return .solid
        }
    }

    var shaft: ShaftStyle {
        switch self {
        case .standardRounded, .solidRounded: return .solid
        case .dashedRounded: return .dashed
        case .doubleRounded: return .double
        }
    }

    /// 从配置里的字符串恢复，非法值回落到「实心圆角」（现状外观）
    static func from(_ raw: String) -> ArrowPreset {
        ArrowPreset(rawValue: raw) ?? .solidRounded
    }

    /// 由对象当前样式反推预设（编辑已有对象时面板要显示正确的那一项）
    static func matching(head: ArrowHead, shaft: ShaftStyle) -> ArrowPreset? {
        allCases.first { $0.head == head && $0.shaft == shaft }
    }
}

/// 屏幕预览与导出共用的数值口径。
///
/// 两个渲染器（`AnnotationPreviewDrawer` 屏幕 / `AnnotationRenderer` 导出）坐标和缩放不同，
/// 但「多粗、多透、虚线多长、双线间距多少」必须来自同一处，否则设置页看到的效果和导出的不一样。
/// 这里的输入输出都是**点**，导出侧再乘 scale。
enum AnnotationRenderSpec {

    /// 荧光笔：半透明 + 加宽，画在字上不挡字
    static func penOpacity(_ style: PenStyle) -> Double {
        switch style {
        case .standard: return 1
        case .highlighter: return 0.38
        case .dashed: return 1
        case .glow: return 1
        }
    }

    /// 实际落笔宽度相对设置粗细的倍率
    static func penWidthScale(_ style: PenStyle) -> Double {
        switch style {
        case .standard, .dashed: return 1
        case .highlighter: return 2.4
        case .glow: return 1
        }
    }

    /// 柔光：先画一层更宽更淡的底，再画实心芯，得到柔和边缘
    static func glowUnderlay(width: Double) -> (width: Double, alpha: Double) {
        (width * 2.1, 0.30)
    }

    /// 虚线：长划 + 短空，长度随粗细等比，细线不会退化成点
    static func dashPattern(width: Double) -> [CGFloat] {
        [CGFloat(max(2, width * 2.4)), CGFloat(max(2, width * 1.8))]
    }

    /// 双线箭头：两条平行细线，返回（垂直偏移, 单线宽度）
    static func doubleShaft(width: Double) -> (offset: Double, lineWidth: Double) {
        (offset: width * 0.55, lineWidth: max(1, width * 0.5))
    }

    /// 箭头头部长度（点）。屏幕和导出都用这一个值，导出时乘 scale
    static func headLength(lineWidth: Double) -> Double {
        max(14, lineWidth * 6)
    }

    static func headWidth(lineWidth: Double) -> Double {
        headLength(lineWidth: lineWidth) * 0.62
    }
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

    /// 画笔外观（标准 / 荧光 / 虚线 / 柔光）。只影响笔触，不改颜色和粗细
    var penStyle: PenStyle = .standard
    /// 箭头杆型（实线 / 虚线 / 双线）；头部样式仍看 `arrowHead`
    var shaftStyle: ShaftStyle = .solid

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
    /// 步骤编号：形状与边长（点）
    var numberShape: NumberShape = .circle
    var numberSize: Double = NumberBadge.defaultSize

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
        case .number:
            style.numberShape = .circle
            style.numberSize = NumberBadge.defaultSize
            style.lineWidth = 2
            style.color = RGBAColor(red: 0.15, green: 0.47, blue: 0.95)
        }
        return style
    }
}
