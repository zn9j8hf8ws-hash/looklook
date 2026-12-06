import Foundation

/// 截图工具条上的动作。顺序固定（基线 §3.2），不提供用户拖拽排序。
enum ToolbarAction: String, CaseIterable, Codable {
    case select
    case rect
    case arrow
    case pen
    case highlighter
    case mosaic
    case text
    case number
    case beautify
    case colorPick
    case eraser
    case scrollCapture
    case ocr
    case record
    case undo
    case redo
    case close
    case pin
    case save
    case copy

    /// 默认工具条（2026-12-06 用户定稿）：
    /// 矩形 箭头 画笔 文字 | 马赛克 编号 | 长截图 录屏 | 贴图 保存 |「更多」美化/文字识别/取色
    /// 撤销重做靠 ⌘Z/⇧⌘Z，关闭靠 Esc，复制靠双击选区——都不再占按钮。
    static let defaultActions: [ToolbarAction] = [
        .rect, .arrow, .pen, .text,
        .mosaic, .number,
        .scrollCapture, .record,
        .pin, .save,
        .beautify, .ocr, .colorPick
    ]

    /// 这一项后面要插一条竖分隔线（对齐实机：标注 | 扩展 | 历史 | 结果）
    var endsGroup: Bool {
        switch self {
        case .eraser, .record, .redo: return true
        default: return false
        }
    }

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .close: return "xmark"
        case .copy: return "doc.on.doc"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "textformat"
        case .number: return "number.circle"
        case .beautify: return "wand.and.stars"
        case .colorPick: return "eyedropper"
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
        case .select: return "选择"
        case .rect: return "矩形"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .highlighter: return "荧光笔"
        case .eraser: return "橡皮擦"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .close: return "关闭"
        case .copy: return "复制"
        case .mosaic: return "马赛克"
        case .text: return "文字"
        case .number: return "编号"
        case .beautify: return "美化"
        case .colorPick: return "取色"
        case .scrollCapture: return "长截图"
        case .ocr: return "文字识别"
        case .record: return "录屏"
        case .pin: return "贴图"
        case .save: return "保存"
        }
    }

    /// 是不是"笔"类工具：点了会改当前工具、需要高亮；长截图/录屏/保存这些是一次性动作，点完不留高亮
    var isToolLike: Bool {
        switch self {
        case .select, .rect, .arrow, .pen, .highlighter, .mosaic, .text, .number, .eraser:
            return true
        default:
            return false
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
        case .select, .rect, .arrow, .pen, .mosaic, .text, .number, .beautify, .colorPick, .ocr, .record, .scrollCapture,
             .undo, .redo, .close, .pin, .save, .copy:
            return true
        default: return false
        }
    }
}
