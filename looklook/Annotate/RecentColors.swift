import Foundation

/// 最近用过的颜色：取色结果进这里，不覆盖固定色板（D-100 口径）。
/// 单独一条存储，最多 8 个，去重后置顶。
struct RecentColors {

    static let limit = 8

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "annotate.recentColors") {
        self.defaults = defaults
        self.key = key
    }

    /// 新的在前
    func colors() -> [RGBAColor] {
        let hexes = defaults.stringArray(forKey: key) ?? []
        return hexes.compactMap { RGBAColor(hex: $0) }
    }

    /// 记一个颜色，返回新的列表
    @discardableResult
    func remember(_ color: RGBAColor) -> [RGBAColor] {
        let hex = color.hexString
        var hexes = (defaults.stringArray(forKey: key) ?? []).filter { $0.uppercased() != hex }
        hexes.insert(hex, at: 0)
        if hexes.count > Self.limit { hexes.removeLast(hexes.count - Self.limit) }
        defaults.set(hexes, forKey: key)
        return hexes.compactMap { RGBAColor(hex: $0) }
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
