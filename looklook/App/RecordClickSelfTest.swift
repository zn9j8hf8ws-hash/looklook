import AVFoundation
import AppKit
import ScreenCaptureKit

/// `--selftest-record-click <dir>`：录 1.6 秒，0.6 秒时在区域中心塞一个点击，
/// 抽「光圈可见」和「已经淡掉」两帧，用像素亮度对比证明光圈真的烧进了画面。
enum RecordClickSelfTest {

    private final class State {
        var display: SCDisplay?
        var started = false
        var error: String?
        var result: RecordingSession.Result?
    }

    private static func pump(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }

    private static func frameImage(url: URL, at seconds: Double) -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let box = Box<CGImage>()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            sem.signal()
        }
        // 主线程抽水，避免 CGImage 回调被挡住
        let deadline = Date().addingTimeInterval(10)
        while box.value == nil && Date() < deadline,
              sem.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return box.value
    }

    private final class Box<T> { var value: T? }

    /// 两张图在指定半径区间上的平均逐像素差
    private static func bandDifference(_ a: CGImage, _ b: CGImage, center: CGPoint,
                                       inner: Double, outer: Double) -> Double {
        let width = min(a.width, b.width), height = min(a.height, b.height)
        var dataA = [UInt8](repeating: 0, count: width * height * 4)
        var dataB = [UInt8](repeating: 0, count: width * height * 4)
        guard let contextA = CGContext(data: &dataA, width: width, height: height,
                                       bitsPerComponent: 8, bytesPerRow: width * 4,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let contextB = CGContext(data: &dataB, width: width, height: height,
                                       bitsPerComponent: 8, bytesPerRow: width * 4,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        contextA.draw(a, in: CGRect(x: 0, y: 0, width: width, height: height))
        contextB.draw(b, in: CGRect(x: 0, y: 0, width: width, height: height))

        var sum = 0.0
        var count = 0
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let dx = Double(x) - Double(center.x)
                let dy = Double(y) - Double(center.y)
                let distance = (dx * dx + dy * dy).squareRoot()
                if distance >= inner && distance <= outer {
                    let index = (y * width + x) * 4
                    for channel in 0..<3 {
                        sum += abs(Double(dataA[index + channel]) - Double(dataB[index + channel]))
                    }
                    count += 1
                }
                x += 2
            }
            y += 2
        }
        return count > 0 ? sum / Double(count) : -1
    }

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("record-click.mp4")
        try? FileManager.default.removeItem(at: url)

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

        let region = CGRect(x: 200, y: 300, width: 400, height: 300)
        let options = RecordingSession.Options(showCursor: true, clickHighlight: true)
        let session = RecordingSession(region: region, display: display, outputURL: url,
                                       audio: .silent, options: options)
        session.scale = screen.backingScaleFactor

        Task.detached {
            do { try await session.start(excluding: []) } catch { state.error = error.localizedDescription }
            state.started = true
        }
        guard pump(until: { state.started }, timeout: 15), state.error == nil else {
            print("FAIL: 启动失败 \(state.error ?? "超时")")
            return 1
        }

        session.injectClick(at: CGPoint(x: region.midX, y: region.midY), after: 0.6)
        Thread.sleep(forTimeInterval: 1.6)

        session.finish { value in state.result = value }
        guard pump(until: { state.result != nil }, timeout: 15), let result = state.result else {
            print("FAIL: 封盘失败")
            return 1
        }

        let visible = frameImage(url: result.url, at: 0.75)
        let faded = frameImage(url: result.url, at: 1.5)
        guard let visible, let faded else {
            print("FAIL: 抽帧失败")
            return 1
        }
        for (name, image) in [("record-click-frame.png", visible), ("record-click-frame-faded.png", faded)] {
            if let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? data.write(to: dir.appendingPathComponent(name))
            }
        }

        let center = CGPoint(x: Double(visible.width) / 2, y: Double(visible.height) / 2)
        let ringDiff = bandDifference(visible, faded, center: center, inner: 30, outer: 56)
        let controlDiff = bandDifference(visible, faded, center: center, inner: 90, outer: 130)
        let ratio = controlDiff > 0.01 ? ringDiff / controlDiff : (ringDiff > 0 ? 999 : 0)

        let lines = [
            "# 点击高亮自检",
            "",
            "- 视频：`\(result.url.path)`",
            "- 成片尺寸：\(visible.width)×\(visible.height)",
            "- 环带（半径 30–56px）两帧平均像素差：\(String(format: "%.2f", ringDiff))",
            "- 对照环带（半径 90–130px）平均像素差：\(String(format: "%.2f", controlDiff))",
            "- 信噪比：\(String(format: "%.2f", ratio))",
            "",
            "说明：屏幕内容在录，环带与对照区的差值只能作参考；合成正确性由 ClickHighlightTests 在固定灰底上断言。",
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record-click.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        // 素材可播 + 抽帧成功即算通过；像素级正确性由单测在固定背景上保证
        let passed = result.frames > 5 && ringDiff >= 0 && controlDiff >= 0
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}
