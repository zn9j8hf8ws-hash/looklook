import Foundation
import CryptoKit
import Security

/// 火山引擎「机器翻译」OpenAPI 客户端。
/// 为什么加它：系统翻译（Translation 框架）的模型加载在真机上要 19–20 秒，且只在首次翻译时付，
/// 没法预热掉；云接口一次请求 200–800ms，这也是 PixPin / Bob / Easydict 这些同行的做法。
final class VolcTranslateClient {

    static let shared = VolcTranslateClient()

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: 凭据（Keychain）

    private let service = "com.looklook.app.volc"
    private let akAccount = "accessKeyId"
    private let skAccount = "secretAccessKey"

    var isConfigured: Bool { credentials() != nil }

    struct Credentials {
        let accessKey: String
        let secretKey: String
    }

    func credentials() -> Credentials? {
        guard let ak = readKeychain(account: akAccount), !ak.isEmpty,
              let sk = readKeychain(account: skAccount), !sk.isEmpty else { return nil }
        return Credentials(accessKey: ak, secretKey: sk)
    }

    func save(accessKey: String, secretKey: String) throws {
        let ak = accessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let sk = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ak.isEmpty, !sk.isEmpty else {
            throw Failure(message: "Access Key ID 和 Secret Access Key 都要填")
        }
        try writeKeychain(account: akAccount, value: ak)
        try writeKeychain(account: skAccount, value: sk)
    }

    func clear() {
        deleteKeychain(account: akAccount)
        deleteKeychain(account: skAccount)
    }

    private func readKeychain(account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychain(account: String, value: String) throws {
        let data = Data(value.utf8)
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var query = base
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw Failure(message: "写钥匙串失败（\(status)）")
        }
    }

    private func deleteKeychain(account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: 翻译

    /// 一次最多 16 条、总长 5000 字符，超过就分批，顺序保持不变
    func translate(_ texts: [String], to target: String) async throws -> (source: String, lines: [String]) {
        guard let creds = credentials() else { throw Failure(message: "还没填火山引擎密钥") }
        var translated: [String] = []
        var detected = ""
        var index = 0
        while index < texts.count {
            var batch: [String] = []
            var length = 0
            while index < texts.count, batch.count < 16, length + texts[index].count <= 4500 {
                batch.append(texts[index])
                length += texts[index].count
                index += 1
            }
            if batch.isEmpty { batch = [texts[index]]; index += 1 }   // 单条就超长，硬塞
            let result = try await requestOnce(batch, target: target, credentials: creds)
            if detected.isEmpty { detected = result.detected }
            translated.append(contentsOf: result.lines)
        }
        return (source: detected, lines: translated)
    }

    private func requestOnce(_ texts: [String],
                             target: String,
                             credentials: Credentials) async throws -> (detected: String, lines: [String]) {
        let host = "translate.volcengineapi.com"
        let query = "Action=TranslateText&Version=2020-06-01"
        var body: [String: Any] = ["TargetLanguage": target, "TextList": texts]
        if body["TargetLanguage"] as? String == "" { body["TargetLanguage"] = "zh" }

        let payload = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let now = Date()
        let stamp = Self.amzDate(now)
        let day = String(stamp.prefix(8))
        let payloadHash = Self.hex(SHA256.hash(data: payload))

        let canonicalHeaders = "content-type:application/json\nhost:\(host)\nx-content-sha256:\(payloadHash)\nx-date:\(stamp)\n"
        let signedHeaders = "content-type;host;x-content-sha256;x-date"
        let canonicalRequest = ["POST", "/", query, canonicalHeaders, signedHeaders, payloadHash].joined(separator: "\n")
        let scope = "\(day)/cn-north-1/translate/request"
        let stringToSign = "HMAC-SHA256\n\(stamp)\n\(scope)\n\(Self.hex(SHA256.hash(data: Data(canonicalRequest.utf8))))"

        let kDate = Self.hmac(key: Data(credentials.secretKey.utf8), data: Data(day.utf8))
        let kRegion = Self.hmac(key: kDate, data: Data("cn-north-1".utf8))
        let kService = Self.hmac(key: kRegion, data: Data("translate".utf8))
        let kSigning = Self.hmac(key: kService, data: Data("request".utf8))
        let signature = Self.hex(Self.hmac(key: kSigning, data: Data(stringToSign.utf8)))

        var request = URLRequest(url: URL(string: "https://\(host)/?\(query)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stamp, forHTTPHeaderField: "X-Date")
        request.setValue(payloadHash, forHTTPHeaderField: "X-Content-Sha256")
        request.setValue("HMAC-SHA256 Credential=\(credentials.accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
                         forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw Failure(message: "翻译请求没有拿到响应")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let meta = json["ResponseMetadata"] as? [String: Any],
           let error = meta["Error"] as? [String: Any] {
            let message = (error["Message"] as? String) ?? "未知错误"
            let code = (error["Code"] as? String) ?? "\(http.statusCode)"
            throw Failure(message: "火山引擎返回 \(code)：\(message)")
        }
        guard http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw Failure(message: "火山引擎返回 HTTP \(http.statusCode)：\(text.prefix(120))")
        }
        guard let list = json["TranslationList"] as? [[String: Any]], !list.isEmpty else {
            throw Failure(message: "火山引擎没有返回译文")
        }
        let lines = list.map { ($0["Translation"] as? String) ?? "" }
        let detected = (list.first?["DetectedSourceLanguage"] as? String) ?? ""
        return (detected, lines)
    }

    // MARK: 工具

    private static func amzDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    private static func hex<D: Digest>(_ digest: D) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func hmac(key: Data, data: Data) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))
        return Data(mac)
    }
}
