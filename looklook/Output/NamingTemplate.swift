import Foundation

/// 文件命名模板。默认 `{date}_{time}_{index}`。
enum NamingTemplate {

    static let defaultTemplate = "{date}_{time}_{index}"

    /// 设置页展示用；改模板时这里和 `render` 必须同步
    static let availableTokens = ["{date}", "{time}", "{index}", "{app}", "{title}"]

    static func render(template: String,
                       date: Date,
                       index: Int?,
                       appName: String?,
                       windowTitle: String?,
                       timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd"
        let datePart = formatter.string(from: date)
        formatter.dateFormat = "HHmmss"
        let timePart = formatter.string(from: date)

        var text = template.isEmpty ? defaultTemplate : template
        text = text.replacingOccurrences(of: "{date}", with: datePart)
        text = text.replacingOccurrences(of: "{time}", with: timePart)
        text = text.replacingOccurrences(of: "{index}", with: index.map(String.init) ?? "1")
        text = text.replacingOccurrences(of: "{app}", with: sanitize(appName ?? "app"))
        text = text.replacingOccurrences(of: "{title}", with: sanitize(windowTitle ?? "untitled"))
        text = sanitize(text)
        return text.isEmpty ? "\(datePart)_\(timePart)" : text
    }

    /// 去掉文件名非法字符与路径分隔符，避免模板把文件写出目标目录。
    static func sanitize(_ raw: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: illegal).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(180))
    }
}
