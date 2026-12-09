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
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        guard let best = hypotheses.max(by: { $0.value < $1.value }) else { return nil }
        // 置信度低时按英文处理：截图里绝大多数是英文，判成罗马尼亚语这种冷门语言会让翻译直接失败
        // （日志里抓到过：整页文本被判成 Romanian，于是“ Romania → Chinese 不支持”，预热全废）
        if best.value < 0.5 { return Locale.Language(identifier: "en") }
        return Locale.Language(identifier: best.key.rawValue)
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
    static func translate(paragraphs: [String],
                          source explicitSource: Locale.Language? = nil) async throws -> (source: String, target: String, translated: [String]) {
        let trimmed = paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let joined = trimmed.filter { !$0.isEmpty }.joined(separator: "\n")
        guard !joined.isEmpty else { throw OCRTranslationError.empty }

        let target = preferredTarget()
        // 调用方（截图会话）传进来的语言来自整页文本的检测，比只拿选中的一小段去判稳得多
        let source = explicitSource ?? detectSource(joined) ?? Locale.Language(identifier: "en")
        if source.languageCode?.identifier == target.languageCode?.identifier {
            throw OCRTranslationError.sameLanguage
        }
        // 云接口优先：系统本地翻译首次要等 19 秒加载模型，云接口一次请求几百毫秒。
        // 按用户选的引擎顺序逐个试，全都不行才退回本地——本地不再承担主路径
        for engine in TranslationEngine.selected.chain() {
            do {
                let cloud = try await RemoteTranslation.translate(trimmed, source: source, target: target, using: engine)
                guard cloud.lines.count == trimmed.count else {
                    throw VolcTranslateClient.Failure(message: "返回段数与请求不一致")
                }
                let detected = volcSource(cloud.source) ?? source
                return (displayName(detected), displayName(target), cloud.lines)
            } catch {
                Log.ocr.info("translate \(engine.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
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

    /// 系统语言 → 火山引擎语言码（只列常用，其它退回语言主码）
    static func volcCode(_ language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? "en"
        switch code {
        case "zh": return "zh"
        case "pt": return "pt"
        default: return code
        }
    }

    static func volcSource(_ code: String) -> Locale.Language? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Locale.Language(identifier: trimmed)
    }

    static func translate(_ text: String) async throws -> OCRTranslationOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OCRTranslationError.empty }

        let target = preferredTarget()
        let source = detectSource(trimmed) ?? Locale.Language(identifier: "en")

        if source.languageCode?.identifier == target.languageCode?.identifier {
            throw OCRTranslationError.sameLanguage
        }

        for engine in TranslationEngine.selected.chain() {
            do {
                let cloud = try await RemoteTranslation.translate([trimmed], source: source, target: target, using: engine)
                guard let first = cloud.lines.first else {
                    throw VolcTranslateClient.Failure(message: "没有返回结果")
                }
                let detected = volcSource(cloud.source) ?? source
                return OCRTranslationOutcome(sourceLanguage: displayName(detected),
                                             targetLanguage: displayName(target),
                                             translated: first)
            } catch {
                Log.ocr.info("translate \(engine.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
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
/// 关键事实：会话只在 `translationTask` 的闭包活着的时候有效。闭包一返回，会话就废，
/// 下一次调用又得重新冷启动（真机 15 秒）。所以这里不是“请求-翻译-结束”，而是
/// 让闭包**一直挂着**，用 `AsyncStream` 排队喂请求——会话只建一次，之后每个请求都是热的。
@available(macOS 15.0, *)
@MainActor
final class SystemTranslationHost {

    static let shared = SystemTranslationHost()

    /// 保证一个续体只被 resume 一次：翻译回来和超时兜底是两条路，先到先算
    final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private let continuation: CheckedContinuation<[String], Error>

        init(_ continuation: CheckedContinuation<[String], Error>) {
            self.continuation = continuation
        }

        func finish(_ result: Result<[String], Error>) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            continuation.resume(with: result)
        }
    }

    /// 一条翻译请求；`resume` 在宿主视图的闭包里被调用
    struct Job {
        let texts: [String]
        let resume: (Result<[String], Error>) -> Void
    }

    private var window: NSWindow?
    private var jobs: AsyncStream<Job>.Continuation?
    private var key: String?

    func translate(_ text: String,
                   source: Locale.Language,
                   target: Locale.Language,
                   pair: String) async throws -> String? {
        try await translateAll([text], source: source, target: target, pair: pair).first
    }

    /// 预热：铺文字层时先把会话建起来并翻一小段，右键时就只剩翻译本身
    func warmUp(source: Locale.Language, target: Locale.Language) {
        guard key == nil else { return }
        Task { @MainActor in
            let started = Date()
            do {
                _ = try await translateAll(["Interface"], source: source, target: target, pair: "预热")
                Log.ocr.info("translate warmup done \(Date().timeIntervalSince(started), privacy: .public)s")
            } catch {
                Log.ocr.info("translate warmup failed \(String(describing: error), privacy: .public)")
            }
        }
    }

    func translateAll(_ texts: [String],
                      source: Locale.Language,
                      target: Locale.Language,
                      pair: String) async throws -> [String] {
        #if canImport(Translation)
        let wanted = source.maximalIdentifier + "→" + target.maximalIdentifier
        if key != wanted {
            stop()
            try await ensureAvailable(source: source, target: target, pair: pair)
            start(source: source, target: target, key: wanted)
        }
        guard let jobs else { throw OCRTranslationError.failed("翻译会话没有建起来") }

        let started = Date()
        let result: [String]
        do {
            result = try await withCheckedThrowingContinuation { continuation in
            // 请求和超时两条路都会回来，续体只能 resume 一次，否则运行时会直接崩
            let once = ResumeOnce(continuation)
            jobs.yield(Job(texts: texts, resume: { once.finish($0) }))
            // 单个请求的兜底：60 秒没有回音就当卡死，把界面放下来
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    once.finish(.failure(OCRTranslationError.timedOut))
                }
            }
        } catch {
            // 翻译失败时回查一次语言包：报 “supported” 就当缺包，给用户可执行的提示
            #if canImport(Translation)
            let status = await LanguageAvailability().status(from: source, to: target)
            // 只有“真缺包”才关掉会话；语言检测抖动导致的失败不该把热会话一起扔掉，
            // 扔掉下次又得重新冷启动（日志：一次 Romanian 失败后紧接着重建会话）
            if status == .supported { stop(); throw OCRTranslationError.languagePackMissing(pair) }
            #endif
            throw error
        }
        Log.ocr.info("translate \(wanted, privacy: .public) \(texts.count, privacy: .public)段 took \(Date().timeIntervalSince(started), privacy: .public)s")
        return result
        #else
        throw OCRTranslationError.needsMacOS15
        #endif
    }

    /// 关窗、断流、清会话；语言对变了或出错重建时调用
    func stop() {
        jobs?.finish()
        jobs = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        key = nil
    }

    private func ensureAvailable(source: Locale.Language, target: Locale.Language, pair: String) async throws {
        #if canImport(Translation)
        let availability = LanguageAvailability()
        var status = await availability.status(from: source, to: target)
        // 语言包刚下完、或服务刚重启时第一问不准；等一拍再问一次
        if status == .supported {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            status = await availability.status(from: source, to: target)
        }
        Log.ocr.info("translate availability \(String(describing: status), privacy: .public) for \(pair, privacy: .public)")
        switch status {
        case .installed:
            return
        case .supported:
            // 系统有时把“已装好的语言包”报成 supported（日志里抓到过：报 supported，可翻译本身照样成功）。
            // 这里不再硬拦成“缺包”，交给翻译本身去判；真缺包会在 translate 失败，届时再报缺包提示。
            return
        case .unsupported:
            throw OCRTranslationError.unsupportedPair(pair)
        @unknown default:
            return
        }
        #endif
    }

    private func start(source: Locale.Language, target: Locale.Language, key: String) {
        var continuation: AsyncStream<Job>.Continuation!
        let stream = AsyncStream<Job> { continuation = $0 }
        self.jobs = continuation

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]

        var host = TranslationHostView(stream: stream,
                                       configuration: TranslationSession.Configuration(source: source,
                                                                                       target: target))
        host.onSession = { Log.ocr.info("translate session ready") }
        window.contentView = NSHostingView(rootView: host)
        window.orderFrontRegardless()
        self.window = window
        self.key = key
    }
}

/// 一像素的 SwiftUI 视图：拿到 `TranslationSession` 后**不退出**，从流里一条条接活。
/// 闭包一直挂着，会话才一直有效——这是躲开每次冷启动的关键。
@available(macOS 15.0, *)
private struct TranslationHostView: View {

    let stream: AsyncStream<SystemTranslationHost.Job>
    let configuration: TranslationSession.Configuration
    var onSession: (() -> Void)? = nil

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(configuration) { session in
                onSession?()
                for await job in stream {
                    do {
                        var output: [String] = []
                        output.reserveCapacity(job.texts.count)
                        for text in job.texts {
                            output.append(try await session.translate(text).targetText)
                        }
                        job.resume(.success(output))
                    } catch {
                        job.resume(.failure(OCRTranslationError.failed(error.localizedDescription)))
                    }
                }
            }
    }
}
