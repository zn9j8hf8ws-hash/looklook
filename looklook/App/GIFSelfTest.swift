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
