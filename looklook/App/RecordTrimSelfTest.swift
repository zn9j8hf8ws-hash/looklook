import AVFoundation
import AVKit
import AppKit
import ScreenCaptureKit

/// `--selftest-trim <dir>`：录 3 秒 → 裁 0.5~2.0 秒导出，
/// 验证成片时长、轨道数、文件可播。
enum RecordTrimSelfTest {

    private final class State {
        var display: SCDisplay?
        var started = false
        var error: String?
        var recorded: RecordingSession.Result?
        var exported: URL?
    }

    private static func pump(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }


    /// `--selftest-trim-ui <dir>`：开裁剪窗口、截图、走一遍「设为起点/终点 → 保存裁剪」
    static func runUI(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sample = dir.appendingPathComponent("record-trim-source.mp4")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            print("FAIL: 缺少样本 \(sample.path)，先跑 --selftest-trim")
            return 1
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("looklook-trimui-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: temp)
        try? FileManager.default.copyItem(at: sample, to: temp)

        let duration = CMTimeGetSeconds(AVURLAsset(url: temp).duration)
        var savedURL: URL?
        var savedRange: (TimeInterval, TimeInterval)?
        var failure: String?

        let window = TrimWindow(url: temp, duration: duration)
        window.onSave = { start, end in
            savedRange = (start, end)
            guard let range = VideoTrimmer.clampedRange(start: start, end: end, duration: duration) else {
                failure = "区间非法"
                return
            }
            let out = dir.appendingPathComponent("record-trim-ui.mp4")
            try? FileManager.default.removeItem(at: out)
            VideoTrimmer.export(source: temp, range: range, to: out) { result in
                switch result {
                case let .success(url): savedURL = url
                case let .failure(error): failure = error.localizedDescription
                }
            }
        }
        window.onDiscard = { print("onDiscard 被调用（自检不应触发）") }
        window.onKeepOriginal = { print("onKeepOriginal 被调用（自检不应触发）") }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))

        // 截图窗口
        let shot = dir.appendingPathComponent("record-trim-window.png")
        try? FileManager.default.removeItem(at: shot)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l\(window.windowNumber)", shot.path]
        try? task.run()
        task.waitUntilExit()
        let shotExists = FileManager.default.fileExists(atPath: shot.path)

        // 拖到 0.5s 设为起点，再到 2.0s 设为终点，保存
        window.player_forTest.seek(to: CMTime(seconds: 0.5, preferredTimescale: 600),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.markStart()
        window.player_forTest.seek(to: CMTime(seconds: 2.0, preferredTimescale: 600),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.markEnd()
        window.save()

        let deadline = Date().addingTimeInterval(40)
        while savedURL == nil && failure == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        window.teardown()
        try? FileManager.default.removeItem(at: temp)

        let outDuration = savedURL.map { CMTimeGetSeconds(AVURLAsset(url: $0).duration) } ?? 0
        let lines = [
            "# 裁剪窗口自检",
            "",
            "- 截图：`\(shot.path)` 存在=\(shotExists)",
            "- 标记的区间：\(savedRange.map { String(format: "%.2f – %.2f s", $0.0, $0.1) } ?? "无")",
            "- 成片：\(savedURL?.lastPathComponent ?? "无")，时长 \(String(format: "%.2f", outDuration)) s",
            "- 失败：\(failure ?? "无")",
            "",
            "判定：窗口能截图、起点 0.5 / 终点 2.0 生效、成片约 1.5 s。",
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record-trim-ui.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
        let passed = shotExists && savedURL != nil && abs(outDuration - 1.5) < 0.35
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }


    /// `--selftest-record-trim <dir>`：真实链路——录 3 秒 → 弹裁剪窗口 → 截图 → 裁 0.6~2.2 → 落盘
    ///
    /// 注意：裁剪窗口的回调是在主队列 block 里跑的，不能在那里面再套 RunLoop 等待
    /// AVPlayer 加载（主队列不会被嵌套 run loop 抽干），所以驱动逻辑放在外层。
    @MainActor static func runController(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: movies.path)) ?? [])

        var window: TrimWindow?
        var resultURL: URL?
        var note: String?

        let region = CGRect(x: 320, y: 420, width: 400, height: 260)
        RecordingController.shared.beginForTrimSelfTest(region: region, seconds: 3.0) { opened in
            window = opened
        }

        let openDeadline = Date().addingTimeInterval(60)
        while window == nil && Date() < openDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        guard let trim = window else {
            print("FAIL: 裁剪窗口没有出现")
            return 1
        }

        // 等预览加载出画面再截图
        trim.player_forTest.seek(to: CMTime(seconds: 0.05, preferredTimescale: 600),
                                 toleranceBefore: .zero, toleranceAfter: .zero)
        let loadDeadline = Date().addingTimeInterval(6)
        while (trim.player_forTest.currentItem?.status.rawValue ?? 0) == 0 && Date() < loadDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let status = trim.player_forTest.currentItem?.status.rawValue ?? -1
        trim.player_forTest.play()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        trim.player_forTest.pause()

        let shot = dir.appendingPathComponent("record-trim-flow-window.png")
        try? FileManager.default.removeItem(at: shot)
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l\(trim.windowNumber)", shot.path]
        try? capture.run()
        capture.waitUntilExit()

        trim.player_forTest.seek(to: CMTime(seconds: 0.6, preferredTimescale: 600),
                                 toleranceBefore: .zero, toleranceAfter: .zero)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        trim.markStart()
        trim.player_forTest.seek(to: CMTime(seconds: 2.2, preferredTimescale: 600),
                                 toleranceBefore: .zero, toleranceAfter: .zero)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        trim.markEnd()
        trim.save()

        let deadline = Date().addingTimeInterval(90)
        while resultURL == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let now = Set((try? FileManager.default.contentsOfDirectory(atPath: movies.path)) ?? [])
            if let new = now.subtracting(before).sorted().last(where: { $0.hasPrefix("looklook_") && $0.hasSuffix(".mp4") }) {
                let url = movies.appendingPathComponent(new)
                RunLoop.main.run(until: Date().addingTimeInterval(1.0))
                resultURL = url
            }
        }
        if resultURL == nil { note = "没有生成成片（超时）" }

        let duration = resultURL.map { CMTimeGetSeconds(AVURLAsset(url: $0).duration) } ?? 0
        var framePath: String?
        if let resultURL {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: resultURL))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let cg = try? generator.copyCGImage(at: CMTime(seconds: 0.8, preferredTimescale: 600), actualTime: nil) {
                let frame = dir.appendingPathComponent("record-trim-flow-frame.png")
                if let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                    try? data.write(to: frame)
                    framePath = frame.path
                }
            }
        }
        if resultURL != nil, abs(duration - 1.6) >= 0.4 { note = "时长不符，期望 1.6 s" }
        if status != 1 { note = (note.map { $0 + "；" } ?? "") + "预览状态=\(status)" }

        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        let tempLeft = leftovers.filter { $0.hasPrefix("looklook-record-") }

        let lines = [
            "# 录制→裁剪 全链路自检",
            "",
            "- 裁剪窗口截图：\(shot.path)",
            "- 播放器状态：\(status)（1=可播）",
            "- 成片：\(resultURL?.lastPathComponent ?? "无")",
            "- 时长：\(String(format: "%.2f", duration)) s（期望 ≈1.60）",
            "- 成片抽帧：\(framePath ?? "无")",
            "- 临时文件残留：\(tempLeft.isEmpty ? "无" : tempLeft.joined(separator: ", "))",
            "- 问题：\(note ?? "无")",
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record-trim-flow.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
        if let resultURL { try? FileManager.default.removeItem(at: resultURL) }
        let passed = resultURL != nil && note == nil && tempLeft.isEmpty
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("looklook-trim-\(UUID().uuidString).mp4")
        let output = dir.appendingPathComponent("record-trim.mp4")
        try? FileManager.default.removeItem(at: output)

        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }

        let state = State()
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            state.display = content?.displays.first
        }
        guard pump(until: { state.display != nil }, timeout: 8), let display = state.display,
              let screen = NSScreen.screens.first else {
            print("FAIL: 没有可用显示器")
            return 1
        }

        let region = CGRect(x: 300, y: 400, width: 360, height: 240)
        let session = RecordingSession(region: region, display: display, outputURL: temp,
                                       audio: .init(system: true, microphone: false),
                                       options: .init(showCursor: false, clickHighlight: false))
        session.scale = screen.backingScaleFactor

        Task.detached {
            do { try await session.start(excluding: []) } catch { state.error = error.localizedDescription }
            state.started = true
        }
        guard pump(until: { state.started }, timeout: 15), state.error == nil else {
            print("FAIL: 启动失败 \(state.error ?? "超时")")
            return 1
        }
        Thread.sleep(forTimeInterval: 3.0)
        session.finish { value in state.recorded = value }
        guard pump(until: { state.recorded != nil }, timeout: 15), let recorded = state.recorded else {
            print("FAIL: 录制失败")
            return 1
        }

        let sourceAsset = AVURLAsset(url: recorded.url)
        let sourceAudio = ((try? sourceAsset.tracks(withMediaType: .audio)) ?? []).count

        guard let range = VideoTrimmer.clampedRange(start: 0.5, end: 2.0, duration: recorded.duration) else {
            print("FAIL: 区间非法")
            return 1
        }
        var exportError: String?
        VideoTrimmer.export(source: recorded.url, range: range, to: output) { result in
            switch result {
            case let .success(url): state.exported = url
            case let .failure(error): exportError = error.localizedDescription
            }
        }
        guard pump(until: { state.exported != nil || exportError != nil }, timeout: 60) else {
            print("FAIL: 导出超时")
            return 1
        }
        if let exportError {
            print("FAIL: \(exportError)")
            return 1
        }
        guard let exported = state.exported else {
            print("FAIL: 没有输出文件")
            return 1
        }

        let probe = Self.probe(exported)
        let size = (try? FileManager.default.attributesOfItem(atPath: exported.path)[.size] as? Int) ?? 0
        let durationOK = abs(probe.duration - 1.5) < 0.35
        let tracksOK = probe.videoTracks == 1 && probe.audioTracks == sourceAudio
        let sizeOK = size > 1_000
        // 帧数：按帧率折算到 ±25%（另加 3 帧余量），比"文件大于 10KB"结实得多
        let fps = probe.nominalFrameRate > 1 ? probe.nominalFrameRate : 30
        let expectedFrames = probe.duration * fps
        let framesOK = probe.decodedFrames > 0
            && abs(Double(probe.decodedFrames) - expectedFrames) <= expectedFrames * 0.25 + 3
        let geometryOK = probe.naturalSize.width > 1 && probe.naturalSize.height > 1

        let lines = [
            "# 录后裁剪自检",
            "",
            "- 原片：\(String(format: "%.2f", recorded.duration)) s，音频轨 \(sourceAudio) 条",
            "- 裁剪区间：0.50 – 2.00 s",
            "- 成片：`\(exported.path)`",
            "- 可解码：\(probe.decodable)（实际读出 \(probe.decodedFrames) 帧）",
            "- 成片时长：\(String(format: "%.2f", probe.duration)) s（期望 ≈1.50）",
            "- 轨道：video \(probe.videoTracks)，audio \(probe.audioTracks)",
            "- 画面：\(Int(probe.naturalSize.width))×\(Int(probe.naturalSize.height))，\(String(format: "%.1f", probe.nominalFrameRate)) fps",
            "- 帧数：\(probe.decodedFrames)（按帧率折算期望 ≈\(Int(expectedFrames))，容差 ±25%+3）",
            "- 首帧纯色：\(probe.firstFrameIsBlank)（仅记录，不判定——录制区域本身就是纯色时属正常）",
            "- 文件大小：\(size / 1024) KB（仅作兜底，不再是唯一判据）",
            "",
            "判定：可解码、视频轨 1 条、时长 1.50 s ±0.35、帧数与帧率相符、画面尺寸非零。",
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record-trim.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        // 原片留作裁剪窗口自检的素材
        let source = dir.appendingPathComponent("record-trim-source.mp4")
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.copyItem(at: recorded.url, to: source)
        try? FileManager.default.removeItem(at: recorded.url)
        let passed = durationOK && tracksOK && probe.decodable && framesOK && geometryOK && sizeOK
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }

    /// 成片体检：文件大小会骗人（静态画面 1.5 s 只有几 KB），能不能解码、有几帧、多长才是实质
    struct VideoProbe {
        var decodable = false
        var duration: Double = 0
        var videoTracks = 0
        var audioTracks = 0
        var naturalSize = CGSize.zero
        var nominalFrameRate = 0.0
        var decodedFrames = 0
        var firstFrameIsBlank = true
    }

    static func probe(_ url: URL) -> VideoProbe {
        var result = VideoProbe()
        let asset = AVURLAsset(url: url)
        result.duration = CMTimeGetSeconds(asset.duration)
        let videos = (try? asset.tracks(withMediaType: .video)) ?? []
        result.videoTracks = videos.count
        result.audioTracks = ((try? asset.tracks(withMediaType: .audio)) ?? []).count
        guard let track = videos.first else { return result }
        result.naturalSize = track.naturalSize
        result.nominalFrameRate = Double(track.nominalFrameRate)
        guard let reader = try? AVAssetReader(asset: asset) else { return result }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return result }
        reader.add(output)
        reader.startReading()
        var seenFirst = false
        while let sample = output.copyNextSampleBuffer() {
            result.decodedFrames += 1
            if !seenFirst, let buffer = CMSampleBufferGetImageBuffer(sample) {
                seenFirst = true
                result.firstFrameIsBlank = Self.isBlank(buffer)
            }
        }
        result.decodable = reader.status == .completed && result.decodedFrames > 0
        return result
    }

    /// 抽样算灰度方差，小于 4 灰度级视为纯色
    private static func isBlank(_ buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return true }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0, sumSquares = 0.0, count = 0.0
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let value = Double(pixels[y * rowBytes + x * 4])
                sum += value; sumSquares += value * value; count += 1
                x += 16
            }
            y += 16
        }
        guard count > 0 else { return true }
        let mean = sum / count
        return sumSquares / count - mean * mean < 16
    }
}
