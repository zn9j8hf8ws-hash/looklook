import AppKit
import CoreGraphics

/// 美化工作区的参数模型。预览与导出都只看这一份。
struct BeautifyStyle: Equatable {

    enum Background: Equatable {
        case transparent
        case solid(RGBAColor)
        /// 两色线性渐变，左上 → 右下
        case gradient(RGBAColor, RGBAColor)
    }

    enum Aspect: String, CaseIterable {
        case original
        case square        // 1:1
        case portrait      // 4:5
        case story         // 9:16
        case wide          // 16:9

        var value: CGFloat? {
            switch self {
            case .original: return nil
            case .square: return 1
            case .portrait: return 4.0 / 5
            case .story: return 9.0 / 16
            case .wide: return 16.0 / 9
            }
        }

        var title: String {
            switch self {
            case .original: return "原始比例"
            case .square: return "1:1"
            case .portrait: return "4:5"
            case .story: return "9:16"
            case .wide: return "16:9"
            }
        }
    }

    var background: Background = .gradient(RGBAColor(red: 0.36, green: 0.42, blue: 0.95),
                                           RGBAColor(red: 0.86, green: 0.36, blue: 0.62))
    /// 留白：相对截图短边的比例
    var padding: Double = 0.06
    /// 圆角：相对截图短边的比例（0...0.2）
    var cornerRadius: Double = 0.02
    /// 阴影：相对截图短边的比例（0 表示不画）
    var shadow: Double = 0.03
    var aspect: Aspect = .original

    static let paddingRange: ClosedRange<Double> = 0...0.2
    static let cornerRange: ClosedRange<Double> = 0...0.12
    static let shadowRange: ClosedRange<Double> = 0...0.08

    /// 工作区里可点的背景预设
    static let presets: [(String, Background)] = [
        ("靛蓝", .gradient(RGBAColor(red: 0.36, green: 0.42, blue: 0.95),
                          RGBAColor(red: 0.86, green: 0.36, blue: 0.62))),
        ("晚霞", .gradient(RGBAColor(red: 1.00, green: 0.58, blue: 0.00),
                          RGBAColor(red: 0.95, green: 0.20, blue: 0.32))),
        ("薄荷", .gradient(RGBAColor(red: 0.16, green: 0.78, blue: 0.66),
                          RGBAColor(red: 0.10, green: 0.42, blue: 0.85))),
        ("石墨", .solid(RGBAColor(red: 0.12, green: 0.13, blue: 0.16))),
        ("纸白", .solid(RGBAColor(red: 0.96, green: 0.96, blue: 0.97))),
        ("透明", .transparent)
    ]
}
