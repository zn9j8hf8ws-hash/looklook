import AVFoundation
import AppKit
import ScreenCaptureKit

/// `--selftest-record-annotate <dir>`：录 5 秒，1 秒时在区域里塞「矩形 + 箭头」，
/// 抽「显示期内」「已淡出」两帧，用红色像素数量证明标注确实烧进了画面、并且会按时消失。
enum RecordAnnotationSelfTest {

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

    private final class Box<T> { var value: T? }

    private static func frameImage(url: URL, at seconds: Double) -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let box = Box<CGImage>()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            sem.signal()
        }
        let deadline = Date().addingTimeInterval(10)
        while box.value == nil && Date() < deadline, sem.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return box.value
    }

    /// 只在「显示期红、淡出后不红」的像素上计数：壁纸、图标里本来就有红色，
    /// 单纯数整帧红色会被背景打败（实测同一块屏右侧是红棕色壁纸，比标注还红）。
    private static func annotationPixels(_ visible: CGImage, _ expired: CGImage) -> Int {
        let width = visible.width, height = visible.height
        guard expired.width == width, expired.height == height else { return -1 }
        func bytes(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            return ok ? data : nil
        }
        guard let a = bytes(visible), let b = bytes(expired) else { return -1 }
        func red(_ data: [UInt8], _ index: Int) -> Bool {
            let r = Int(data[index]), g = Int(data[index + 1]), bl = Int(data[index + 2])
            return r > 150 && g < 110 && bl < 110 && r - g > 60
        }
        var count = 0
        for index in stride(from: 0, to: a.count, by: 4) where red(a, index) && !red(b, index) {
            count += 1
        }
        return count
    }

    /// 数「明显偏红」的像素，标注本身就是 systemRed，正常画面上很难有这么多
    private static func redPixels(_ image: CGImage) -> Int {
        let width = image.width, height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &data, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for index in stride(from: 0, to: data.count, by: 4) {
            let r = Int(data[index]), g = Int(data[index + 1]), b = Int(data[index + 2])
            if r > 150, g < 110, b < 110, r - g > 60 { count += 1 }
        }
        return count
    }

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("record-annotate.mp4")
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

        let region = CGRect(x: 240, y: 340, width: 480, height: 320)
        let session = RecordingSession(region: region, display: display, outputURL: url,
                                       audio: .silent,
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

        // 1 秒时塞两条标注（坐标是录制区域内部的点）
        Thread.sleep(forTimeInterval: 1.0)
        let rect = RecordingMark(kind: .rect,
                                 start: CGPoint(x: 60, y: 60),
                                 end: CGPoint(x: 300, y: 200),
                                 color: .systemRed, lineWidth: 4)
        let arrow = RecordingMark(kind: .arrow,
                                  start: CGPoint(x: 340, y: 240),
                                  end: CGPoint(x: 120, y: 120),
                                  color: .systemRed, lineWidth: 4)
        let now = session.currentRecordTime
        let appended = session.annotations.append(rect, at: now) && session.annotations.append(arrow, at: now)
        let injected = session.annotations.count

        Thread.sleep(forTimeInterval: 4.0)
        session.finish { value in state.result = value }
        guard pump(until: { state.result != nil }, timeout: 15), let result = state.result else {
            print("FAIL: 封盘失败")
            return 1
        }

        let visible = frameImage(url: result.url, at: now + 0.5)
        let expired = frameImage(url: result.url, at: min(result.duration - 0.1, now + 4.0))
        guard let visible, let expired else {
            print("FAIL: 抽帧失败")
            return 1
        }
        for (name, image) in [("record-annotate-frame.png", visible),
                              ("record-annotate-frame-expired.png", expired)] {
            if let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? data.write(to: dir.appendingPathComponent(name))
            }
        }

        let visibleRed = redPixels(visible)
        let expiredRed = redPixels(expired)
        let added = annotationPixels(visible, expired)

        let lines = [
            "# 录制期标注自检",
            "",
            "- 视频：`\(result.url.path)`",
            "- 标注注入时刻：\(String(format: "%.2f", now)) s（共 \(injected) 条，写入\(appended ? "成功" : "失败")）",
            "- 显示期帧（+0.5s）红色像素：\(visibleRed)",
            "- 已淡出帧（+4.0s）红色像素：\(expiredRed)",
            "- 只算「显示期红、淡出后不红」的像素：\(added)（背景里的红色不计）",
            "",
            "判定：「显示期红、淡出后不红」的像素要够多（标注 3 秒后淡出 0.5 秒）；背景红不算。",
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("record-annotate.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        // 标注是红色线段，几千个像素；背景里静止的红色在两帧里都会被减掉
        let passed = appended && added > 1500
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}
