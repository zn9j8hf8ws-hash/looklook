import AVFoundation
import AppKit
import ScreenCaptureKit

/// `--selftest-record <dir>`：无交互录主屏 2s → 暂停 1s → 继续 1.5s，
/// 验证文件能播、时长被暂停压掉、帧数正常，并写一份报告。
///
/// 注意：自检跑在 main.swift 顶层，所有「等待」都要用 RunLoop 抽水，
/// 不能拿信号量阻塞主线程——`finish` 的完成回调是派发到主队列的。
enum RecordSelfTest {

    private final class State {
        var display: SCDisplay?
        var started = false
        var startError: String?
        var result: RecordingSession.Result?
        var assetDuration: Double = 0
        var tracks = 0
        var assetDone = false
    }

    private static func pump(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("record-selftest.mp4")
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
            print("FAIL: 没有可用显示器或拿不到 SCShareableContent")
            return 1
        }

        // 显示器右上角 480×270 点小区域，避免整屏 4K 编码过慢
        let region = CGRect(x: display.frame.maxX - 480, y: display.frame.minY + 40, width: 480, height: 270)
        let session = RecordingSession(region: region, display: display, outputURL: url)
        session.scale = screen.backingScaleFactor

        Task.detached {
            do { try await session.start(excluding: []) } catch { state.startError = error.localizedDescription }
            state.started = true
        }
        guard pump(until: { state.started }, timeout: 15) else {
            print("FAIL: 启动超时")
            return 1
        }
        if let startError = state.startError {
            print("FAIL: 启动失败 \(startError)")
            return 1
        }

        let wallStart = Date()
        Thread.sleep(forTimeInterval: 2.0)
        session.pause()
        Thread.sleep(forTimeInterval: 1.0)
        session.resume()
        Thread.sleep(forTimeInterval: 1.5)

        session.finish { value in
            state.result = value
        }
        guard pump(until: { state.result != nil }, timeout: 15) else {
            print("FAIL: 封盘超时")
            return 1
        }
        let wall = Date().timeIntervalSince(wallStart)

        guard let result = state.result else {
            print("FAIL: 写盘失败")
            return 1
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: result.url.path)[.size] as? Int) ?? 0

        // 用 AVAsset 复核时长，确认暂停区间真的没写进时间轴
        let asset = AVURLAsset(url: result.url)
        Task.detached {
            state.assetDuration = (try? await asset.load(.duration).seconds) ?? 0
            state.tracks = ((try? await asset.loadTracks(withMediaType: .video)) ?? []).count
            state.assetDone = true
        }
        _ = pump(until: { state.assetDone }, timeout: 10)

        let lines = [
            "# 录屏自检",
            "",
            "- 输出文件：`\(result.url.path)`",
            "- 文件大小：\(size / 1024) KB",
            "- 区域：\(Int(region.width))×\(Int(region.height)) pt → \(Int(result.pixelSize.width))×\(Int(result.pixelSize.height)) px",
            "- 墙钟耗时：\(String(format: "%.2f", wall)) s（含 1.00 s 暂停）",
            "- 采集时长：\(String(format: "%.2f", result.duration)) s",
            "- AVAsset 时长：\(String(format: "%.2f", state.assetDuration)) s",
            "- 视频轨：\(state.tracks) 条，帧数：\(result.frames)",
            "- 暂停次数：\(result.pauseCount)",
            "",
            "判定：暂停期间无帧写入，采集时长应明显小于墙钟耗时且接近 3.5 s。",
        ]
        let report = dir.appendingPathComponent("record-selftest.md")
        try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)

        print(lines.joined(separator: "\n"))
        let passed = state.tracks == 1 && result.frames > 30
            && abs(result.duration - 3.5) < 0.6 && abs(state.assetDuration - result.duration) < 0.3
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}
