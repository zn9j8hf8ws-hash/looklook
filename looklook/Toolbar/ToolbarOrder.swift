import Foundation

/// 工具条的「顺序 + 显隐」：纯数据换算，方便单测。
///
/// 只允许默认工具条里的 10 个工具参与排序/隐藏；「更多」永远固定在最右，
/// 它下面挂着美化、文字识别、取色，藏了就没有入口。
enum ToolbarOrder {

    /// 出厂顺序（与 `CaptureToolbarPanel.inlineTools` 一致，有测试钉住）
    static let defaultInlineIDs: [String] = [
        "rect", "arrow", "pen", "text",
        "mosaic", "number",
        "scrollCapture", "record",
        "pin", "save"
    ]

    static var defaultInlineActions: [ToolbarAction] {
        defaultInlineIDs.compactMap(ToolbarAction.init(rawValue:))
    }

    /// 补齐缺失项、去重、丢掉未知 id。以后新增工具会自动排到末尾，老配置不会错位。
    static func normalizedOrder(_ stored: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in stored where defaultInlineIDs.contains(id) && !seen.contains(id) {
            result.append(id)
            seen.insert(id)
        }
        for id in defaultInlineIDs where !seen.contains(id) {
            result.append(id)
        }
        return result
    }

    /// 真正画到工具条上的顺序。全部隐藏时保底留第一个，避免剩一条空玻璃。
    static func visibleActions(order: [String], hidden: [String]) -> [ToolbarAction] {
        let normalized = normalizedOrder(order)
        let hiddenSet = Set(hidden)
        let visible = normalized.filter { !hiddenSet.contains($0) }
        let ids = visible.isEmpty ? Array(normalized.prefix(1)) : visible
        return ids.compactMap(ToolbarAction.init(rawValue:))
    }

    /// 列表拖拽：把 from 挪到 to（`to` 按「插入后目标下标」理解）
    static func move(order: [String], from: Int, to: Int) -> [String] {
        var ids = normalizedOrder(order)
        guard ids.indices.contains(from) else { return ids }
        let item = ids.remove(at: from)
        let target = min(max(0, to), ids.count)
        ids.insert(item, at: target)
        return ids
    }

    /// 设置变更后保证「至少有一个可见」的状态可以原样存下来；
    /// 隐藏全部时由 `visibleActions` 兜底，不强行改用户配置。
    static func isHidden(_ id: String, in hidden: [String]) -> Bool {
        hidden.contains(id)
    }
}
