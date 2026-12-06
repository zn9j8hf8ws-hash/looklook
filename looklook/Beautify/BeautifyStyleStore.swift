import Foundation

/// 美化参数的记忆：只记"上次调成什么样"，不记截图本身。
/// 存 UserDefaults 而不是 settings.json：这是工作区里的临时手感，不属于程序配置，
/// 也不该跟着配置版本迁移走一遍 schema 升级。
enum BeautifyStyleStore {

    private static let key = "beautify.style.v1"

    private struct Snapshot: Codable {
        var background: String
        var start: RGBAColor
        var end: RGBAColor
        var padding: Double
        var corner: Double
        var shadow: Double
        var aspect: String
    }

    static func load(defaults: UserDefaults = .standard) -> BeautifyStyle {
        guard let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return BeautifyStyle()
        }
        var style = BeautifyStyle()
        switch snapshot.background {
        case "transparent": style.background = .transparent
        case "solid": style.background = .solid(snapshot.start)
        case "gradient": style.background = .gradient(snapshot.start, snapshot.end)
        default: break
        }
        style.padding = clamp(snapshot.padding, BeautifyStyle.paddingRange)
        style.cornerRadius = clamp(snapshot.corner, BeautifyStyle.cornerRange)
        style.shadow = clamp(snapshot.shadow, BeautifyStyle.shadowRange)
        style.aspect = BeautifyStyle.Aspect(rawValue: snapshot.aspect) ?? .original
        return style
    }

    static func save(_ style: BeautifyStyle, defaults: UserDefaults = .standard) {
        let snapshot: Snapshot
        switch style.background {
        case .transparent:
            snapshot = Snapshot(background: "transparent", start: .init(red: 0, green: 0, blue: 0),
                                end: .init(red: 0, green: 0, blue: 0),
                                padding: style.padding, corner: style.cornerRadius,
                                shadow: style.shadow, aspect: style.aspect.rawValue)
        case .solid(let color):
            snapshot = Snapshot(background: "solid", start: color, end: color,
                                padding: style.padding, corner: style.cornerRadius,
                                shadow: style.shadow, aspect: style.aspect.rawValue)
        case .gradient(let start, let end):
            snapshot = Snapshot(background: "gradient", start: start, end: end,
                                padding: style.padding, corner: style.cornerRadius,
                                shadow: style.shadow, aspect: style.aspect.rawValue)
        }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    /// 上次存的值可能是老版本的范围，读回来按当前范围夹一次
    private static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
