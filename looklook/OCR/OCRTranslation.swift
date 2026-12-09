import AppKit
import NaturalLanguage
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// 翻译结果：原文语言、目标语言、译文。界面只消费这三样，不传整张图、不传选区。
struct OCRTranslationOutcome {
    let sourceLanguage: String
    let targetLanguage: String
    let translated: String
}

enum OCRTranslationError: LocalizedError {
    case empty
    case sameLanguage
    case needsMacOS15
    case unsupportedPair(String)
    case languagePackMissing(String)
    case timedOut
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "没有可翻译的文字，先选中要翻译的内容"
        case .sameLanguage:
            return "原文已经是目标语言，不需要翻译"
        case .needsMacOS15:
            return "翻译需要 macOS 15 或更高版本，当前系统用不了系统翻译"
        case .unsupportedPair(let pair):
            return "系统翻译不支持 \(pair) 这组语言"
        case .languagePackMissing(let pair):
            return "还没有 \(pair) 的语言包。到「系统设置 › 通用 › 语言与地区 › 翻译语言」下载；下完还提示缺包就重启电脑。"
        case .timedOut:
            return "翻译超时：系统翻译服务可能卡住了，重启电脑后再试"
        case .failed(let message):
            return "翻译失败：\(message)"
        }
    }
}

/// 系统翻译：只把**选中的字符串**发出去，不涉及截图与图片，也不接任何在线 API。
///
/// 取舍（D-104）：macOS 15 起可用；15 的 SDK 没有 `TranslationSession(installedSource:)`
/// （那个初始化器要 26），所以走 SwiftUI 的 `translationTask` 拿会话，宿主是一个 1×1 的透明窗口。
/// 语言包缺失时先用 `LanguageAvailability` 判出来并给出下载路径，不让系统在看不见的窗口里弹下载框。
enum OCRTranslator {

    /// 目标语言：跟随系统首选语言；系统首选是英文就翻成英文，不自作主张
    static func preferredTarget() -> Locale.Language {
        let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
        let language = Locale.Language(identifier: preferred)
        let code = language.languageCode?.identifier ?? "en"
        // 只保留语言 + 书写系统：带地区会把「简体中文(加拿大)」这种非语言包标识带进请求
        if let script = language.script?.identifier {
            return Locale.Language(identifier: "\(code)-\(script)")
        }
        return Locale.Language(identifier: code)
    }

    /// 源语言：先用 NaturalLanguage 判，判不出来按英文处理（截图里外语绝大多数是英文）
    static func detectSource(_ text: String) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        return Locale.Language(identifier: dominant.rawValue)
    }

    static func displayName(_ language: Locale.Language) -> String {
        // 只按语言码取名：maximalIdentifier 会被系统补上地区，读出来是「简体中文(中国大陆)」这种
        guard let code = language.languageCode?.identifier else { return language.maximalIdentifier }
        let base = Locale.current.localizedString(forLanguageCode: code) ?? code
        if language.script?.identifier == "Hant" { return base + "（繁體）" }
        return base
    }

    /// 多段一次送翻：源语言只判一次，会话只开一次，返回与入参一一对应的译文。
    ///
    /// 逐段调用 `translate` 会每段开一个新会话（引擎冷启动几秒），实测多段能等到 20 秒；
    /// 合成一次会话里连续翻，只在开头付一次成本。
    static func translate(paragraphs: [String]) async throws -> (source: String, target: String, translated: [String]) {
        let trimmed = paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let joined = trimmed.filter { !$0.isEmpty }.joined(separator: "\n")
        guard !joined.isEmpty else { throw OCRTranslationError.empty }

        let target = preferredTarget()
        let source = detectSource(joined) ?? Locale.Language(identifier: "en")
        if source.languageCode?.identifier == target.languageCode?.identifier {
            throw OCRTranslationError.sameLanguage
        }
        guard #available(macOS 15.0, *) else { throw OCRTranslationError.needsMacOS15 }
        let pair = "\(displayName(source)) → \(displayName(target))"
        let translated = try await SystemTranslationHost.shared.translateAll(trimmed,
                                                                             source: source,
                                                                             target: target,
                                                                             pair: pair)
        guard translated.count == trimmed.count else {
            throw OCRTranslationError.failed("返回段数与请求不一致")
        }
        return (displayName(source), displayName(target), translated)
    }

    static func translate(_ text: String) async throws -> OCRTranslationOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OCRTranslationError.empty }

        let target = preferredTarget()
        let source = detectSource(trimmed) ?? Locale.Language(identifier: "en")

        if source.languageCode?.identifier == target.languageCode?.identifier {
            throw OCRTranslationError.sameLanguage
        }

        guard #available(macOS 15.0, *) else { throw OCRTranslationError.needsMacOS15 }
        let pair = "\(displayName(source)) → \(displayName(target))"
        guard let translated = try await SystemTranslationHost.shared.translate(trimmed,
                                                                               source: source,
                                                                               target: target,
                                                                               pair: pair) else {
            throw OCRTranslationError.failed("没有返回结果")
        }
        return OCRTranslationOutcome(sourceLanguage: displayName(source),
                                     targetLanguage: displayName(target),
                                     translated: translated)
    }
}

/// 用 SwiftUI 的 `translationTask` 驱动系统翻译会话。
///
/// 会话一旦拿到就**留着**：之前每次翻译都新建窗口重拿会话，等于每次都付翻译引擎冷启动
/// （真机几秒到十几秒，面板上就是「正在翻译…」卡很久）。现在第一次拿到后缓存起来，
/// 后面的请求直接在这个会话上翻；宿主窗口保持 1×1 不可见、不接鼠标，用完不关。
@available(macOS 15.0, *)
@MainActor
final class SystemTranslationHost {

    static let shared = SystemTranslationHost()

    private var window: NSWindow?
    private var pending: CheckedContinuation<[String], Error>?
    #if canImport(Translation)
    private var session: TranslationSession?
    #endif
    /// 会话对应的语言对；语言对变了就不能复用
    private var sessionKey: String?

    func translate(_ text: String,
                   source: Locale.Language,
                   target: Locale.Language,
                   pair: String) async throws -> String? {
        try await translateAll([text], source: source, target: target, pair: pair).first
    }

    /// 预热：进 OCR 模式时先建好会话，右键翻译时就只剩翻译本身。
    /// 故意用一小段文字走完整流程——只拿会话不翻译的话，SwiftUI 的 task 一结束会话就废了。
    func warmUp(source: Locale.Language, target: Locale.Language) {
        guard #available(macOS 15.0, *), sessionKey == nil else { return }
        Task { @MainActor in
            _ = try? await translateAll(["Interface"], source: source, target: target,
                                        pair: "预热")
        }
    }

    /// 一次会话翻多段；会话可复用，只在第一次付冷启动成本
    func translateAll(_ texts: [String],
                      source: Locale.Language,
                      target: Locale.Language,
                      pair: String) async throws -> [String] {
        #if canImport(Translation)
        let key = source.maximalIdentifier + "→" + target.maximalIdentifier

        if session != nil, sessionKey != key {
            // 语言对变了：旧会话作废，重新建
            self.session = nil
            sessionKey = nil
        }

        if let session, sessionKey == key {
            var output: [String] = []
            output.reserveCapacity(texts.count)
            do {
                for text in texts { output.append(try await session.translate(text).targetText) }
                return output
            } catch {
                // 缓存的会话可能已经失效（系统回收、语言包更新）：清掉，走一次重建
                self.session = nil
                sessionKey = nil
            }
        }

        let availability = LanguageAvailability()
        var status = await availability.status(from: source, to: target)
        // 语言包刚下载完、或翻译服务刚重启时，第一问常拿不到最新状态；等一拍再问一次，避免误报缺包
        if status == .supported {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            status = await availability.status(from: source, to: target)
        }
        switch status {
        case .installed:
            break
        case .supported:
            throw OCRTranslationError.languagePackMissing(pair)
        case .unsupported:
            throw OCRTranslationError.unsupportedPair(pair)
        @unknown default:
            throw OCRTranslationError.unsupportedPair(pair)
        }

        // 60 秒兜底：冷启动最坏要十几秒，重建会话时留足；界面不能一直转
        let watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            self?.abortPending()
        }
        defer { watchdog.cancel() }

        let output = try await runSession(texts: texts, source: source, target: target)
        sessionKey = key
        return output
        #else
        throw OCRTranslationError.needsMacOS15
        #endif
    }

    /// 超时收尾：把挂着的续体以超时错误唤醒，别留着窗口和任务
    func abortPending() {
        guard let pending = self.pending else { return }
        self.pending = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        #if canImport(Translation)
        session = nil
        #endif
        sessionKey = nil
        pending.resume(throwing: OCRTranslationError.timedOut)
    }

    private func runSession(texts: [String], source: Locale.Language, target: Locale.Language) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            self.pending = continuation
            let configuration = TranslationSession.Configuration(source: source, target: target)
            var host = TranslationHostView(texts: texts, configuration: configuration)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                                  styleMask: [.borderless],
                                  backing: .buffered,
                                  defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.alphaValue = 0.01
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary]

            var resumed = false
            // 拿到会话就先存下来：窗口留着不关，会话才能被下一次请求复用
            host.onSession = { [weak self] acquired in
                self?.session = acquired
            }
            host.onFinish = { [weak self] result in
                guard !resumed else { return }
                resumed = true
                self?.pending = nil
                self?.window = window
                continuation.resume(with: result)
            }
            // onFinish 必须在建 hosting view 之前挂上：SwiftUI 拿到的是值拷贝
            window.contentView = NSHostingView(rootView: host)
            self.window = window
            window.orderFrontRegardless()
        }
    }
}

/// 一像素的 SwiftUI 视图：只为了拿到 `TranslationSession`，拿到就 translate，完事回调。
@available(macOS 15.0, *)
private struct TranslationHostView: View {

    let texts: [String]
    let configuration: TranslationSession.Configuration
    var onSession: ((TranslationSession) -> Void)? = nil
    var onFinish: ((Result<[String], Error>) -> Void)? = nil

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(configuration) { session in
                onSession?(session)
                do {
                    var output: [String] = []
                    output.reserveCapacity(texts.count)
                    for text in texts {
                        let response = try await session.translate(text)
                        output.append(response.targetText)
                    }
                    onFinish?(.success(output))
                } catch {
                    onFinish?(.failure(OCRTranslationError.failed(error.localizedDescription)))
                }
            }
    }
}
