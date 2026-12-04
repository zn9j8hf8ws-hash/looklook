import Foundation

/// 截图工具条上的动作。顺序固定（基线 §3.2），不提供用户拖拽排序。
enum ToolbarAction: String, CaseIterable, Codable {
    case select
    case rect
    case arrow
    case pen
    case mosaic
    case text
    case scrollCapture
    case ocr
    case record
    case pin
    case save

    /// 默认工具条（不含可配置的选择工具）。
    static let defaultActions: [ToolbarAction] = [
        .rect, .arrow, .pen, .mosaic, .text, .scrollCapture, .ocr, .record, .pin, .save
    ]

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "textformat"
        case .scrollCapture: return "arrow.up.and.down"
        case .ocr: return "text.viewfinder"
        case .record: return "record.circle"
        case .pin: return "pin"
        case .save: return "square.and.arrow.down"
        }
    }

    /// 只用于 VoiceOver / 菜单，不在界面显示文字。
    var accessibilityLabel: String {
        switch self {
        case .select: return "选择与移动"
        case .rect: return "矩形"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .mosaic: return "马赛克"
        case .text: return "文字"
        case .scrollCapture: return "滚动长截图"
        case .ocr: return "文字识别"
        case .record: return "录屏"
        case .pin: return "贴图"
        case .save: return "保存"
        }
    }

    /// 该动作是否在工具条上开二级样式面板。
    var opensStylePanel: Bool {
        switch self {
        case .rect, .arrow, .pen, .mosaic, .text: return true
        default: return false
        }
    }

    /// 是否已在本阶段实现。未实现的按钮置灰，不做假动作。
    var isImplementedInCurrentStage: Bool {
        switch self {
        case .select, .rect, .arrow, .pen, .mosaic, .text, .save: return true
        default: return false
        }
    }
}
