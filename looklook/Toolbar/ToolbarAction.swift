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

    /// 默认工具条，顺序与 Snipaste 实机一致（2026-12-04 照片）：
    /// 矩形 → 箭头 → 画笔 → 荧光笔 → 马赛克 → 文字 → 橡皮 | 长截图/录屏 | 撤销 重做 | 关闭 贴图 保存 复制
    /// OCR 不设按钮：框选完就在选区内默认可选字（用户 2026-12-05 明确要求去掉图标）
    static let defaultActions: [ToolbarAction] = [
        .rect, .arrow, .pen, .mosaic, .text, .number, .colorPick,
        .scrollCapture, .record,
        .undo, .redo,
        .close, .pin, .save, .copy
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
        case .select: return "选择与移动"
        case .rect: return "矩形"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .highlighter: return "荧光笔"
        case .eraser: return "橡皮擦"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .close: return "关闭截图"
        case .copy: return "复制到剪贴板"
        case .mosaic: return "马赛克"
        case .text: return "文字"
        case .number: return "步骤编号"
        case .beautify: return "美化"
        case .colorPick: return "取色"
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
        case .select, .rect, .arrow, .pen, .mosaic, .text, .number, .beautify, .colorPick, .ocr, .record, .scrollCapture,
             .undo, .redo, .close, .pin, .save, .copy:
            return true
        default: return false
        }
    }
}
