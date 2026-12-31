import AppKit
import KeyboardShortcuts

let arguments = CommandLine.arguments

// 装了哪一版：打印版本、可执行文件路径和构建时间，用于确认运行的是哪个副本
if arguments.contains("--version") {
    let info = Bundle.main.infoDictionary
    let short = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? arguments[0]
    let attributes = try? FileManager.default.attributesOfItem(atPath: exe)
    let built = (attributes?[.modificationDate] as? Date).map { date -> String in
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    } ?? "?"
    // 同一版本号会被多次构建复用，提交号才是"这一次到底是哪份代码"的判据
    let commit = info?["LLGitCommit"] as? String ?? ""
    let stamp = commit.isEmpty ? "" : " @\(commit)"
    print("looklook \(short) (\(build))\(stamp) | \(exe) | built \(built)")
    exit(0)
}

// 自检入口只在 Debug / SelfTest 构建里存在；正式包连这段代码都没有。
#if SELFTEST
if let index = arguments.firstIndex(of: "--selftest-capture") {
    let outputPath = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-selftest.png"
    exit(CaptureSelfTest.run(outputPath: outputPath))
}

if let index = arguments.firstIndex(of: "--selftest-translate") {
    let text = index + 1 < arguments.count ? arguments[index + 1] : "Hello world, this is looklook."
    exit(MainActor.assumeIsolated { TranslateSelfTest.run(text: text) })
}

if let index = arguments.firstIndex(of: "--selftest-annotate") {
    let outputDirectory = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-annotate"
    exit(AnnotationSelfTest.run(directory: outputDirectory))
}

if let index = arguments.firstIndex(of: "--selftest-record") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordSelfTest.run(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-record-hud") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordHUDExclusionSelfTest.run(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-record-audio") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordAudioSelfTest.run(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-record-click") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordClickSelfTest.run(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-capture-perf") {
    let frames = index + 1 < arguments.count ? (Int(arguments[index + 1]) ?? 60) : 60
    exit(MainActor.assumeIsolated { CapturePerfSelfTest.run(frames: frames) })
}

if let index = arguments.firstIndex(of: "--selftest-scroll-exit") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await ScrollExitSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-update") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await UpdateSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if arguments.contains("--selftest-update-e2e") {
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await UpdateSelfTest.runInstallFlow()
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-update-ui") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence/update-ui"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await UpdateSelfTest.runUIStates(directory: directory)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if arguments.contains("--selftest-update-auto") {
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await UpdateSelfTest.runAutoCheckCheck()
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-settings") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await SettingsSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-scroll-long") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await ScrollLongSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-scroll-seam") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await ScrollSeamSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-scroll-perf") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await ScrollPerfSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-scroll-viewport") {
    let path = arguments.count > index + 1 ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await ScrollViewportSelfTest.run(directory: path)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--selftest-scroll") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    let semaphore = DispatchSemaphore(value: 0)
    var code: Int32 = 1
    Task { @MainActor in
        code = await ScrollSelfTest.run(directory: directory)
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now()) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    exit(code)
}

if let index = arguments.firstIndex(of: "--gif-stream") {
    exit(GIFStreamSelfTest.run(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--ocr-soak") {
    exit(OCRSoakSelfTest.run(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--ocr-timeout-test") {
    exit(OCRSoakSelfTest.runTimeout(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--ocr-compare") {
    exit(OCRSoakSelfTest.runCompare(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--gif-export") {
    exit(GIFStreamSelfTest.runService(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--gif-stream-verify") {
    exit(GIFStreamSelfTest.verify(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--gif-baseline") {
    exit(GIFBaseline.run(Array(arguments[index...])))
}

if let index = arguments.firstIndex(of: "--selftest-gif") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(GIFSelfTest.run(directory: directory))
}

if arguments.contains("--selftest-view-coords") {
    exit(MainActor.assumeIsolated { ViewCoordsSelfTest.run() })
}

if let index = arguments.firstIndex(of: "--selftest-record-live-shot") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { RecordLiveShotSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-annotate-pad") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { AnnotatePadSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-record-annotate") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordAnnotationSelfTest.run(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-trim") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordTrimSelfTest.run(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-trim-ui") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(RecordTrimSelfTest.runUI(directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-record-trim") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { RecordTrimSelfTest.runController(directory: directory) })
}

if arguments.contains("--selftest-record-flow") {
    exit(RecordFlowSelfTest.run())
}

if let index = arguments.firstIndex(of: "--selftest-beautify") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-beautify"
    exit(MainActor.assumeIsolated { BeautifySelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-ui") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-ui"
    exit(MainActor.assumeIsolated { UISelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-glass") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-glass"
    exit(MainActor.assumeIsolated { UISelfTest.runGlassPreview(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-preview-windows") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "/tmp/looklook-ui"
    exit(MainActor.assumeIsolated { UISelfTest.runPreviewWindows(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-ocr") {
    let fixtures = index + 1 < arguments.count ? arguments[index + 1] : "Tests/Fixtures/ocr"
    let report = index + 2 < arguments.count ? arguments[index + 2] : "/tmp/looklook-ocr-results.md"
    exit(OCRSelfTest.run(fixtures: fixtures, reportPath: report))
}

if let index = arguments.firstIndex(of: "--selftest-ocr-ui") {
    let fixtures = index + 1 < arguments.count ? arguments[index + 1] : "Tests/Fixtures/ocr"
    let directory = index + 2 < arguments.count ? arguments[index + 2] : "build/evidence"
    exit(OCRSelfTest.runOverlay(fixtures: fixtures, directory: directory))
}

// 云翻译引擎连通性：火山（配了密钥才跑）、B站 Index 与 MyMemory 各翻两段，打印耗时与译文
if arguments.contains("--selftest-cloud-translate") {
    Task {
        var engines: [TranslationEngine] = [.index, .mymemory]
        if VolcTranslateClient().credentials() != nil { engines.insert(.volc, at: 0) }
        for engine in engines {
            let started = Date()
            do {
                let result = try await RemoteTranslation.translate(["Confirm the delivery date.",
                                                                     "Total amount includes tax."],
                                                                     source: Locale.Language(identifier: "en"),
                                                                     target: Locale.Language(identifier: "zh"),
                                                                     using: engine)
                print("SELFTEST translate \(engine.rawValue): \(String(format: "%.2f", Date().timeIntervalSince(started)))s \(result.lines)")
            } catch {
                print("SELFTEST translate \(engine.rawValue) FAILED: \(error.localizedDescription)")
            }
        }
        exit(0)
    }
    RunLoop.main.run()
}

if arguments.contains("--selftest-ocr-column") {
    exit(MainActor.assumeIsolated { OCRColumnSelfTest.run() })
}

if let index = arguments.firstIndex(of: "--selftest-toolbar-contrast") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { ToolbarContrastSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-toolbar-occlusion") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { ToolbarOcclusionSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-theme") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { ThemeSheetSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-pin") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { PinSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-longshot-exit") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence"
    exit(MainActor.assumeIsolated { LongShotExitSelfTest.run(directory: directory) })
}

if let index = arguments.firstIndex(of: "--selftest-table") {
    let fixtures = index + 1 < arguments.count ? arguments[index + 1] : "Tests/Fixtures/table"
    let directory = index + 2 < arguments.count ? arguments[index + 2] : "build/evidence"
    exit(TableSelfTest.run(fixtures: fixtures, directory: directory))
}

if let index = arguments.firstIndex(of: "--selftest-soak") {
    let directory = index + 1 < arguments.count ? arguments[index + 1] : "build/evidence/p9/soak"
    let minutes = index + 2 < arguments.count ? (Double(arguments[index + 2]) ?? 30) : 30
    let stages = index + 3 < arguments.count ? Set(arguments[index + 3].split(separator: ",").map(String.init)) : ["all"]
    exit(SoakSelfTest.run(directory: directory, minutes: minutes, stages: stages))
}

#endif

if arguments.contains("--print-shortcut") {
    MainActor.assumeIsolated {
        HotkeyCenter.migrateLegacyShortcutIfNeeded()
        let shortcut = KeyboardShortcuts.getShortcut(for: KeyboardShortcuts.Name.capture)
        print("shortcut: \(shortcut?.description ?? "none")")
    }
    exit(0)
}

// 单实例：菜单栏常驻程序被重复打开时，第二个直接退出、把第一个叫到前面。
// 否则两个实例会同时抢快捷键、各弹一层截图遮罩——叠在一起表现成“双击完成还在框选、背景发灰”。
MainActor.assumeIsolated {
    let current = ProcessInfo.processInfo.processIdentifier
    if let bundleID = Bundle.main.bundleIdentifier,
       let other = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .first(where: { $0.processIdentifier != current && !$0.isTerminated }) {
        if #available(macOS 14.0, *) {
            other.activate()
        } else {
            other.activate(options: [.activateIgnoringOtherApps])
        }
        exit(0)
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
