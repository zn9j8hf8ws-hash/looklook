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
                print("  charBoxes: \(result.lines.map { $0.charBoxes.count })")
                let model = OCRSelectionModel(result: result)
                if !model.chars.isEmpty {
                    let reflowed = model.reflowedText(in: 0...(model.chars.count - 1))
                    print("  reflowed: \(reflowed.replacingOccurrences(of: "\n", with: " / "))")
                }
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

    /// 选字层渲染自检：把识别结果画到原图上，检查高亮是否正好压在文字上
    static func runOverlay(fixtures: String, directory: String) -> Int32 {
        let fixtureDir = URL(fileURLWithPath: fixtures, isDirectory: true)
        let outDir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        var failures = 0

        for name in ["zh", "mixed"] {
            let url = fixtureDir.appendingPathComponent("\(name).png")
            guard let nsImage = NSImage(contentsOf: url),
                  let image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let result = recognize(image: image) else {
                print("ocr-ui-selftest: \(name) FAIL (no fixture/result)")
                failures += 1
                continue
            }
            let model = OCRSelectionModel(result: result)
            let size = NSSize(width: image.width, height: image.height)

            // 全选：所有行都应被高亮
            let all = render(image: image, size: size, model: model, range: model.chars.indices.first.map { $0...$0 } == nil ? nil : (0...(model.chars.count - 1)))
            write(all, to: outDir.appendingPathComponent("ocr-overlay-\(name)-all.png"))

            // 部分选：第一行中间两个字，验证按字符边界压字
            if model.chars.count >= 4 {
                let partial = render(image: image, size: size, model: model, range: 1...2)
                write(partial, to: outDir.appendingPathComponent("ocr-overlay-\(name)-partial.png"))
            }
            print("ocr-ui-selftest: \(name) rendered chars=\(model.chars.count)")
        }

        // 文字结果面板与状态 HUD 的离屏证据（P4 视觉迁移验收用，不改任何交互）
        if let nsImage = NSImage(contentsOf: fixtureDir.appendingPathComponent("zh.png")),
           let image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let result = recognize(image: image) {
            let model = OCRSelectionModel(result: result)
            let panel = OCRTextPanel()
            panel.configure(result: result, text: model.text)
            if let content = panel.contentView {
                content.layoutSubtreeIfNeeded()
                if let png = bitmap(of: content) {
                    try? png.write(to: outDir.appendingPathComponent("ocr-text-panel.png"))
                    print("ocr-ui-selftest: ocr-text-panel \(Int(content.frame.width))x\(Int(content.frame.height)) -> ok")
                }
            }
            let hud = OCRStatusHUD()
            hud.show("识别中…", near: .zero)
            if let content = hud.contentView, let png = bitmap(of: content) {
                try? png.write(to: outDir.appendingPathComponent("ocr-status-hud.png"))
                print("ocr-ui-selftest: ocr-status-hud \(Int(content.frame.width))x\(Int(content.frame.height)) -> ok")
            }
            hud.orderOut(nil)
            let chip = OCRListChip()
            if let content = chip.contentView {
                content.layoutSubtreeIfNeeded()
                if let png = bitmap(of: content) {
                    try? png.write(to: outDir.appendingPathComponent("ocr-list-chip.png"))
                    print("ocr-ui-selftest: ocr-list-chip \(Int(content.frame.width))x\(Int(content.frame.height)) -> ok")
                }
            }
            chip.orderOut(nil)

            // 命中规则：OCR 模式下文字行接、空白让；普通模式下一律不接（2026-12-05 ⌥ 切换模式）
            if let line = model.lineBoxes.first {
                let host = NSView(frame: NSRect(origin: .zero, size: NSSize(width: image.width, height: image.height)))
                let overlay = OCROverlayView(frame: host.bounds, model: model)
                overlay.isTextLayerActive = { true }        // OCR 文字选择模式
                host.addSubview(overlay)
                let inside = CGPoint(x: line.midX * CGFloat(image.width), y: line.midY * CGFloat(image.height))
                let lineAccepts = overlay.hitTest(inside) != nil
                let blankYields = overlay.hitTest(CGPoint(x: 2, y: 2)) == nil
                overlay.isTextLayerActive = { false }       // 普通截图模式
                let normalYields = overlay.hitTest(inside) == nil
                print("ocr-ui-selftest: hit-test line=\(lineAccepts ? "pass" : "FAIL") blank=\(blankYields ? "pass" : "FAIL") normal=\(normalYields ? "pass" : "FAIL")")
            }

            // 翻译浮层：离屏出图，验证排版不塌、按钮在位
            let translation = OCRTranslationPanel()
            translation.update(source: "Connecting a billion calls, apps, and devices.",
                              outcome: OCRTranslationOutcome(sourceLanguage: "英语",
                                                             targetLanguage: "简体中文",
                                                             translated: "连接十亿次通话、应用与设备。"))
            if let content = translation.contentView {
                content.layoutSubtreeIfNeeded()
                if let png = bitmap(of: content) {
                    try? png.write(to: outDir.appendingPathComponent("ocr-translation-panel.png"))
                    print("ocr-ui-selftest: ocr-translation-panel \(Int(content.frame.width))x\(Int(content.frame.height)) -> ok")
                }
            }
        } else {
            print("ocr-ui-selftest: 面板证据 FAIL（fixture 缺失）")
            failures += 1
        }

        print(failures == 0 ? "ocr-ui-selftest: PASS" : "ocr-ui-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    private static func render(image: CGImage, size: NSSize, model: OCRSelectionModel,
                               range: ClosedRange<Int>?) -> NSImage? {
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.contents = image
        container.layer?.contentsGravity = .resize
        let overlay = OCROverlayView(frame: NSRect(origin: .zero, size: size), model: model)
        if let range { overlay.select(range: range) }
        container.addSubview(overlay)

        guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return nil }
        container.cacheDisplay(in: container.bounds, to: rep)
        let output = NSImage(size: size)
        output.addRepresentation(rep)
        return output
    }

    private static func bitmap(of view: NSView) -> Data? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func write(_ image: NSImage?, to url: URL) {
        guard let image,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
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
