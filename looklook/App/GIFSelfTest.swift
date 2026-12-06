import AVFoundation
import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// `--selftest-gif <dir>`：真录 2 秒 → 抽帧写 GIF → 用 ImageIO 读回来核帧数、尺寸、循环属性。
enum GIFSelfTest {

    private static func pump(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }

    static func run(directory: String) -> Int32 {
        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var display: SCDisplay?
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            display = content?.displays.first
        }
        guard pump(until: { display != nil }, timeout: 8), let display,
              let screen = NSScreen.screens.first else {
            print("FAIL: 没有可用显示器")
            return 1
        }

        let video = dir.appendingPathComponent("record-gif-source.mp4")
        let gif = dir.appendingPathComponent("record-gif.gif")
        try? FileManager.default.removeItem(at: video)
        try? FileManager.default.removeItem(at: gif)

        let region = CGRect(x: 260, y: 360, width: 480, height: 320)
        let session = RecordingSession(region: region, display: display, outputURL: video,
                                       audio: .silent, options: .init(showCursor: false, clickHighlight: false))
        session.scale = screen.backingScaleFactor

        var started = false
        var finished: RecordingSession.Result?
        var startError: String?
        Task.detached {
            do { try await session.start(excluding: []) } catch { startError = error.localizedDescription }
            started = true
        }
        guard pump(until: { started }, timeout: 15), startError == nil else {
            print("FAIL: 启动失败 \(startError ?? "超时")")
            return 1
        }
        pump(until: { false }, timeout: 2.0)
        session.finish { result in finished = result }
        guard pump(until: { finished != nil }, timeout: 15), let result = finished else {
            print("FAIL: 封盘失败")
            return 1
        }

        let options = GIFExporter.Options(fps: 8, maxWidth: 360, loopCount: 0)
        var frameCount = -1
        var exportError: String?
        var done = false
        Task {
            do {
                frameCount = try await GIFExporter.export(source: result.url, start: 0.2, end: result.duration - 0.1,
                                                          to: gif, options: options)
            } catch {
                exportError = error.localizedDescription
            }
            done = true
        }
        guard pump(until: { done }, timeout: 30) else {
            print("FAIL: 导出超时")
            return 1
        }
        guard exportError == nil else {
            print("FAIL: 导出失败 \(exportError ?? "")")
            return 1
        }

        // 读回来核：帧数、宽、高、循环次数
        guard let source = CGImageSourceCreateWithURL(gif as CFURL, nil) else {
            print("FAIL: 读不回 GIF")
            return 1
        }
        let readCount = CGImageSourceGetCount(source)
        var width = 0, height = 0, loop = -1
        var delays: [Double] = []
        if let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
           let gifProperties = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            loop = gifProperties[kCGImagePropertyGIFLoopCount] as? Int ?? -1
        }
        for index in 0..<readCount {
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            if index == 0 { width = frame.width; height = frame.height }
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
               let gifProperties = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any],
               let delay = gifProperties[kCGImagePropertyGIFDelayTime] as? Double {
                delays.append(delay)
            }
        }

        let expectedFrames = Int(((result.duration - 0.1) - 0.2) * options.fps)
        let sizeKB = (try? FileManager.default.attributesOfItem(atPath: gif.path)[.size] as? Int) ?? 0
        let lines = [
            "# GIF 导出自检",
            "",
            "- 源视频：`\(result.url.path)`（\(String(format: "%.2f", result.duration)) s）",
            "- GIF：`\(gif.path)`（\(sizeKB ?? 0) bytes）",
            "- 写入帧数：\(frameCount)，读回帧数：\(readCount)（理论 \(expectedFrames)）",
            "- 首帧尺寸：\(width)×\(height)（上限宽 360）",
            "- 循环次数：\(loop)（0 = 无限循环）",
            "- 帧延迟：\(delays.prefix(3).map { String(format: "%.3f", $0) }.joined(separator: " / "))…"
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record-gif.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        try? FileManager.default.removeItem(at: result.url)
        let passed = readCount >= max(4, expectedFrames - 2) && readCount == frameCount
            && width <= 360 && width > 0 && loop == 0
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}

/// `--gif-baseline <src.mp4> <out.gif> <start> <duration> [fps] [width] [budgetMB]`
///
/// 只跑**现有** GIFExporter，不碰屏幕捕获：给 P1 决策量旧路径的时长上限、峰值内存和体积。
/// 输出一行 `baseline:` 前缀的机器可读结果，便于反复跑做成曲线。
enum GIFBaseline {

    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 6 else {
            print("用法：--gif-baseline <src.mp4> <out.gif> <start> <duration> [fps] [width] [budgetMB]")
            return 2
        }
        let source = URL(fileURLWithPath: arguments[1])
        let output = URL(fileURLWithPath: arguments[2])
        let start = Double(arguments[3]) ?? 0
        let duration = Double(arguments[4]) ?? 0
        let fps = arguments.count > 5 ? (Double(arguments[5]) ?? 10) : 10
        let width = arguments.count > 6 ? (Double(arguments[6]) ?? 720) : 720
        let budget = arguments.count > 7 ? (Int(arguments[7]) ?? 512) : 512

        guard FileManager.default.fileExists(atPath: source.path) else {
            print("FAIL: 源文件不存在 \(source.path)")
            return 1
        }
        try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        var options = GIFExporter.Options()
        options.fps = fps
        options.maxWidth = width
        options.frameByteBudget = budget * 1024 * 1024

        let baseline = footprint()
        var peak = baseline
        let sampler = DispatchSource.makeTimerSource(queue: .global())
        sampler.schedule(deadline: .now(), repeating: .milliseconds(50))
        sampler.setEventHandler { peak = max(peak, footprint()) }
        sampler.resume()

        let began = Date()
        var frames = -1
        var failure: String?
        var done = false
        Task {
            do {
                frames = try await GIFExporter.export(source: source, start: start, end: start + duration,
                                                      to: output, options: options)
            } catch {
                failure = error.localizedDescription
            }
            done = true
        }
        while !done && Date().timeIntervalSince(began) < 900 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        sampler.cancel()
        let elapsed = Date().timeIntervalSince(began)
        peak = max(peak, footprint())

        let bytes = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int).flatMap { $0 } ?? 0
        let peakMB = Double(peak) / 1024 / 1024
        let baseMB = Double(baseline) / 1024 / 1024
        let line = "baseline: src=\(source.lastPathComponent) dur=\(duration)s fps=\(fps) w=\(Int(width)) "
            + "budget=\(budget)MB frames=\(frames) bytes=\(failure == nil ? bytes : 0) "
            + "peakMB=\(String(format: "%.1f", peakMB)) baseMB=\(String(format: "%.1f", baseMB)) "
            + "elapsed=\(String(format: "%.1f", elapsed))s "
            + (failure == nil ? "result=ok" : "result=fail error=\(failure!)")
        print(line)
        return failure == nil ? 0 : 1
    }
}
