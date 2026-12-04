import AppKit

/// OCR 自检：用固定样本集（`Tests/Fixtures/ocr`，白底黑字、无敏感内容）跑一遍识别，
/// 把原始识别文本与判定结果写进 `docs/P4_OCR_SAMPLE_RESULTS.md`，作为手册 §7 要求的结果记录。
enum OCRSelfTest {

    struct Sample {
        let name: String
        let expected: [String]
    }

    static let samples: [Sample] = [
        .init(name: "zh", expected: ["文字识别", "第二行"]),
        .init(name: "en", expected: ["Hello", "LookLook", "2026"]),
        .init(name: "mixed", expected: ["订单号", "2026-1204", "128"])
    ]

    static func run(fixtures: String, reportPath: String) -> Int32 {
        let fixtureDir = URL(fileURLWithPath: fixtures, isDirectory: true)
        var rows: [(Sample, OCRResult?, Bool)] = []
        var failures = 0

        for sample in samples {
            let url = fixtureDir.appendingPathComponent("\(sample.name).png")
            guard let image = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                print("ocr-selftest: \(sample.name) FAIL (missing fixture)")
                rows.append((sample, nil, false))
                failures += 1
                continue
            }
            let result = recognize(image: image)
            let ok: Bool
            if let result {
                ok = sample.expected.allSatisfy { result.text.contains($0) }
                let ms = Int((result.duration * 1000).rounded())
                print("ocr-selftest: \(sample.name) \(ok ? "ok" : "FAIL") lines=\(result.lines.count) \(ms)ms")
                print("  text: \(result.text.replacingOccurrences(of: "\n", with: " / "))")
            } else {
                ok = false
                print("ocr-selftest: \(sample.name) FAIL (no text)")
            }
            if !ok { failures += 1 }
            rows.append((sample, result, ok))
        }

        writeReport(rows, to: reportPath)
        print(failures == 0 ? "ocr-selftest: PASS" : "ocr-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    private static func recognize(image: CGImage) -> OCRResult? {
        let semaphore = DispatchSemaphore(value: 0)
        var output: OCRResult?
        Task {
            output = try? await VisionOCRProvider().recognize(image: image, options: OCROptions())
            semaphore.signal()
        }
        semaphore.wait()
        return output
    }

    private static func writeReport(_ rows: [(Sample, OCRResult?, Bool)], to path: String) {
        var lines = [
            "# P4 OCR 固定样本识别记录",
            "",
            "由 `looklook --selftest-ocr Tests/Fixtures/ocr docs/P4_OCR_SAMPLE_RESULTS.md` 生成。",
            "样本为程序生成的白底黑字图（`tools/make-ocr-fixtures.swift`），不含任何用户截图内容。",
            "引擎：Apple Vision `VNRecognizeTextRequest`，`.accurate`，语言 `zh-Hans / zh-Hant / en-US`，`usesLanguageCorrection = true`。",
            "",
            "| 样本 | 结果 | 行数 | 耗时(ms) | 期望关键词 |",
            "|---|---|---|---|---|"
        ]
        for (sample, result, ok) in rows {
            let ms = result.map { String(Int(($0.duration * 1000).rounded())) } ?? "-"
            let count = result.map { String($0.lines.count) } ?? "-"
            lines.append("| \(sample.name) | \(ok ? "PASS" : "FAIL") | \(count) | \(ms) | \(sample.expected.joined(separator: " / ")) |")
        }
        lines.append("")
        for (sample, result, _) in rows {
            lines.append("## \(sample.name)")
            lines.append("")
            lines.append("```text")
            lines.append(result?.text ?? "(未识别到文字)")
            lines.append("```")
            lines.append("")
        }
        do {
            try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        } catch {
            print("ocr-selftest: report write failed \(error.localizedDescription)")
        }
    }
}
