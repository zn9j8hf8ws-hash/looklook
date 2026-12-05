import CoreGraphics

/// 截图编辑界面的两种互斥交互模式。
/// 用户 2026-12-05：OCR 不再是「默认接管、按住 ⌥ 让位」，改成「按一下 ⌥ 切换」。
enum OCRInteractionMode {
    /// 普通截图模式：OCR 只做后台识别，不接鼠标；框选/移框/缩放/标注全部照旧
    case normal
    /// OCR 文字选择模式：只有文字行接鼠标，空白处什么都不做（不能移框）
    case text
}

/// ⌥ 点按识别：按下只记账、松开才切一次。
/// 单独拎出来是为了能单测——「按下和释放各算一次」正是这套交互最容易犯的错。
struct OptionTapDetector {
    private var wasDown = false
    private var pending = false

    /// 返回 true 表示这次事件构成一次完整的「按一下 ⌥」
    mutating func optionChanged(isDown: Bool) -> Bool {
        defer { wasDown = isDown }
        if isDown, !wasDown {
            pending = true
            return false
        }
        if !isDown, wasDown, pending {
            pending = false
            return true
        }
        return false
    }

    /// 按了别的键或点了鼠标：这次 ⌥ 属于组合操作，不再切换
    mutating func cancelPending() {
        pending = false
    }
}

/// 什么时候允许用 ⌥ 切换模式——唯一判定，视图和会话都问它，避免各判各的。
enum OCRModeSwitch {
    static func canToggle(toolIsSelect: Bool, isIdle: Bool, hasSelection: Bool) -> Bool {
        // 标注工具激活时 ⌥ 不切；拖动/缩放中 ⌥ 不切；没有选区没得选
        toolIsSelect && isIdle && hasSelection
    }
}

/// 文字层什么时候接管鼠标——整块 OCR 交互只有这一条规则。
///
/// 用户 2026-12-05：普通模式下文字层一律不接鼠标；OCR 模式下只接文字行，空白交给上层（本模式下上层也不动框）。
/// 判定放在这里而不是散在视图里，是为了能单测：命中与光标两处都用同一份答案。
enum OCRHitPolicy {

    /// 行的纵向容差（归一化）：字框本身常常偏紧，点在线边半个字高内也算这一行
    static let verticalPadding: CGFloat = 0.006

    static func acceptsMouse(lineBoxes: [CGRect],
                             normalizedPoint point: CGPoint,
                             textLayerActive: Bool) -> Bool {
        guard textLayerActive else { return false }
        return lineBoxes.contains { box in
            box.insetBy(dx: -verticalPadding, dy: -verticalPadding).contains(point)
        }
    }
}
