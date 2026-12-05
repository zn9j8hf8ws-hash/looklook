import AppKit

/// `--selftest-translate <text>`：不打界面，直接走一遍「选中文字 → 系统翻译」，
/// 只验证链路通不通、语言包在不在，输出语言对与译文字数（不打印译文原文）。
enum TranslateSelfTest {

    @MainActor static func run(text: String) -> Int32 {
        _ = NSApplication.shared
        var result: Result<OCRTranslationOutcome, Error>?
        Task { @MainActor in
            do {
                result = .success(try await OCRTranslator.translate(text))
            } catch {
                result = .failure(error)
            }
        }
        let deadline = Date().addingTimeInterval(20)
        while result == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        switch result {
        case .success(let outcome):
            print("translate: \(outcome.sourceLanguage) -> \(outcome.targetLanguage) chars=\(outcome.translated.count) -> ok")
            return 0
        case .failure(let error):
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            print("translate: FAIL \(message)")
            return 1
        case .none:
            print("translate: FAIL 超时（20s）")
            return 1
        }
    }
}
