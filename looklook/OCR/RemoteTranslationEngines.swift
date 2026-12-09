import Foundation

/// 翻译引擎选择：默认「自动」按 火山 → B站 Index → MyMemory 的顺序试，都不行退回系统本地翻译。
/// 存在 UserDefaults 而不是 settings.json：这是「用哪家接口」的运行时选择，没有版本迁移负担。
enum TranslationEngine: String, CaseIterable {
    case auto, volc, index, mymemory, system

    var title: String {
        switch self {
        case .auto: return "自动（火山 → B站 → MyMemory → 本地）"
        case .volc: return "火山引擎机器翻译（需密钥）"
        case .index: return "B站 Index-Translate（免费免密钥）"
        case .mymemory: return "MyMemory（免费免密钥）"
        case .system: return "系统本地翻译"
        }
    }

    private static let key = "translate.engine"

    static var selected: TranslationEngine {
        get { TranslationEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// 实际要按顺序尝试的云引擎；返回空表示直接走系统本地
    func chain() -> [TranslationEngine] {
        switch self {
        case .auto:
            var result: [TranslationEngine] = []
            if VolcTranslateClient.shared.isConfigured { result.append(.volc) }
            result.append(.index)
            result.append(.mymemory)
            return result
        case .volc, .index, .mymemory:
            return [self]
        case .system:
            return []
        }
    }
}

/// 云翻译引擎的取用口：统一成「一批段落 → 一批译文」，与系统本地翻译同签名
enum RemoteTranslation {

    static func translate(_ paragraphs: [String],
                          source: Locale.Language,
                          target: Locale.Language,
                          using engine: TranslationEngine) async throws -> (source: String, lines: [String]) {
        switch engine {
        case .volc:
            return try await VolcTranslateClient.shared.translate(paragraphs, to: OCRTranslator.volcCode(target))
        case .index:
            return try await IndexTranslateClient.shared.translate(paragraphs,
                                                                   source: OCRTranslator.volcCode(source),
                                                                   target: OCRTranslator.volcCode(target))
        case .mymemory:
            return try await MyMemoryClient.shared.translate(paragraphs,
                                                             source: OCRTranslator.volcCode(source),
                                                             target: OCRTranslator.volcCode(target))
        case .auto, .system:
            throw VolcTranslateClient.Failure(message: "这个引擎不走云翻译")
        }
    }
}

// MARK: - B站 Index-Translate

/// B站开源的翻译模型，官方提供免费公网 API，OpenAI 兼容、不要 Key。
/// 浏览器直接 POST 会被 OPTIONS 预检打成 412，原生应用没有预检，可以直接调。
final class IndexTranslateClient {

    static let shared = IndexTranslateClient()

    private let endpoint = URL(string: "https://index-translate.bilibili.com/v1/chat/completions")!
    /// 35B 是官方文档里给的默认档；要更快可以换 Index-Translate-9B
    private let model = "Index-Translate-35B-A3B"

    func translate(_ paragraphs: [String],
                   source: String,
                   target: String) async throws -> (source: String, lines: [String]) {
        guard !paragraphs.isEmpty else { throw VolcTranslateClient.Failure(message: "没有要翻的内容") }
        let numbered = paragraphs.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let prompt = """
        把下面每一行翻译成\(Self.languageName(target))。原文语言是\(Self.languageName(source))。
        要求：逐行对应翻译，条目编号和行数必须与原文完全一致，不要合并、拆分或省略任何一行；只输出翻译结果，不要解释。
        原文：
        \(numbered)
        """
        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": prompt]],
            "temperature": 0,
            "stream": false,
            "chat_template_kwargs": ["enable_thinking": false]
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw VolcTranslateClient.Failure(message: "B站翻译返回异常：\(text.prefix(120))")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw VolcTranslateClient.Failure(message: "B站翻译没有返回内容")
        }
        let lines = Self.stripNumbering(content)
        guard lines.count == paragraphs.count else {
            throw VolcTranslateClient.Failure(message: "B站翻译行数对不上（\(lines.count)/\(paragraphs.count)）")
        }
        return (source, lines)
    }

    /// 模型偶尔会带回编号或空行，这里按编号切、清掉残留
    private static func stripNumbering(_ text: String) -> [String] {
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let range = line.range(of: "^\\d+[.、)]\\s*", options: .regularExpression) {
                lines.append(String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces))
            } else {
                lines.append(line)
            }
        }
        return lines
    }

    private static func languageName(_ code: String) -> String {
        switch code {
        case "zh": return "简体中文"
        case "en": return "英语"
        case "ja": return "日语"
        case "ko": return "韩语"
        case "fr": return "法语"
        case "de": return "德语"
        case "es": return "西班牙语"
        case "ru": return "俄语"
        default: return code
        }
    }
}

// MARK: - MyMemory

/// MyMemory 公共接口：免注册、GET 一次一段，单段最多 500 字节，匿名每天 5000 字符
final class MyMemoryClient {

    static let shared = MyMemoryClient()

    func translate(_ paragraphs: [String],
                   source: String,
                   target: String) async throws -> (source: String, lines: [String]) {
        var lines: [String] = []
        for paragraph in paragraphs {
            lines.append(try await translateOne(paragraph, source: source, target: target))
        }
        return (source, lines)
    }

    private func translateOne(_ text: String, source: String, target: String) async throws -> String {
        var result: [String] = []
        for chunk in Self.chunks(of: text) {
            result.append(try await request(chunk, source: source, target: target))
        }
        return result.joined(separator: " ")
    }

    private func request(_ text: String, source: String, target: String) async throws -> String {
        let pair = "\(Self.code(source))|\(Self.code(target))"
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")!
        components.queryItems = [URLQueryItem(name: "q", value: text),
                                 URLQueryItem(name: "langpair", value: pair),
                                 URLQueryItem(name: "mt", value: "1")]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 10

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw VolcTranslateClient.Failure(message: "MyMemory 返回 HTTP 异常")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw VolcTranslateClient.Failure(message: "MyMemory 返回内容无法解析")
        }
        if let status = json["responseStatus"] as? Int, status != 200 {
            let message = (json["responseDetails"] as? String) ?? "未知错误"
            throw VolcTranslateClient.Failure(message: "MyMemory 报错：\(message)")
        }
        guard let body = json["responseData"] as? [String: Any],
              let translated = body["translatedText"] as? String,
              !translated.isEmpty else {
            throw VolcTranslateClient.Failure(message: "MyMemory 没有返回译文")
        }
        return translated
    }

    /// 接口限制单次 500 字节，按句号附近切，避免把词切断
    private static func chunks(of text: String) -> [String] {
        guard text.utf8.count > 460 else { return [text] }
        var result: [String] = []
        var current = ""
        for piece in text.split(separator: " ") {
            let next = current.isEmpty ? String(piece) : current + " " + piece
            if next.utf8.count > 460 {
                if !current.isEmpty { result.append(current) }
                current = String(piece)
                while current.utf8.count > 460 {
                    let head = String(current.prefix(150))
                    result.append(head)
                    current = String(current.dropFirst(150))
                }
            } else {
                current = next
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// MyMemory 要 RFC3066 形态的中文码
    private static func code(_ code: String) -> String {
        switch code {
        case "zh": return "zh-CN"
        default: return code
        }
    }
}
