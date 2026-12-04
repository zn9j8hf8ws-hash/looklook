import AVFoundation
import AppKit
import ScreenCaptureKit

/// `--selftest-record-hud <dir>`：把真实 HUD 摆进录制区域中央，
/// 用 windowNumber 排除后录 1.5s，抽一帧存 PNG，人工看画面里有没有控制条。
enum RecordHUDExclusionSelfTest {

    private final class State {
        var started = false
        var error: String?
        var result: RecordingSession.Result?
        var frameDone = false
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
        let excludeMode = ProcessInfo.processInfo.environment["LOOKLOOK_HUD_EXCLUDE"] != "0"
        let url = dir.appendingPathComponent(excludeMode ? "record-hud.mp4" : "record-hud-notexcluded.mp4")
        let frameURL = dir.appendingPathComponent(excludeMode ? "record-hud-frame.png" : "record-hud-frame-notexcluded.png")
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: frameURL)

        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }

        let state = State()
        var display: SCDisplay?
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            display = content?.displays.first
        }
        guard pump(until: { display != nil }, timeout: 8), let display,
              let screen = NSScreen.screens.first else {
            print("FAIL: 没有可用显示器")
            return 1
        }

        let region = CGRect(x: display.frame.minX, y: display.frame.minY, width: 480, height: 270)
        let session = RecordingSession(region: region, display: display, outputURL: url)
        session.scale = screen.backingScaleFactor

        // 把 HUD 摆在区域正中，正常使用时它会挡到画面
        let hud = RecordingHUD()
        hud.update(elapsed: 12, paused: false)
        hud.orderFrontRegardless()
        let geometry = ScreenGeometry(primaryHeight: screen.frame.height)
        let appKitRegion = geometry.appKitRect(fromQuartz: region)
        hud.setFrameOrigin(CGPoint(x: appKitRegion.midX - hud.frame.width / 2,
                                   y: appKitRegion.midY - hud.frame.height / 2))
        let windowID = CGWindowID(hud.windowNumber)

        let exclude = excludeMode
        Task.detached {
            do { try await session.start(excluding: exclude ? [windowID] : []) } catch { state.error = error.localizedDescription }
            state.started = true
        }
        guard pump(until: { state.started }, timeout: 15), state.error == nil else {
            print("FAIL: 启动失败 \(state.error ?? "超时")")
            hud.orderOut(nil)
            return 1
        }

        Thread.sleep(forTimeInterval: 1.5)
        session.finish { value in state.result = value }
        guard pump(until: { state.result != nil }, timeout: 15), let result = state.result else {
            print("FAIL: 封盘失败")
            hud.orderOut(nil)
            return 1
        }
        hud.orderOut(nil)

        // 抽 0.8s 那帧
        let asset = AVURLAsset(url: result.url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: 0.8, preferredTimescale: 600)
        Task.detached {
            if let cg = try? await generator.image(at: time).image,
               let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? data.write(to: frameURL)
            }
            state.frameDone = true
        }
        _ = pump(until: { state.frameDone }, timeout: 10)

        let ok = FileManager.default.fileExists(atPath: frameURL.path)
        print("## HUD 排除自检")
        print("- 视频：`\(result.url.path)`")
        print("- 抽帧：`\(frameURL.path)`")
        print("- 区域：\(Int(region.width))×\(Int(region.height)) pt，HUD 摆在区域正中并排除 windowID \(windowID)")
        print(ok ? "PASS（帧已导出，需人工确认画面里无控制条）" : "FAIL")
        return ok ? 0 : 1
    }
}
