import AppKit
import QuartzCore

/// `--selftest-capture-perf [帧数]`：量化「拖动重选」的每帧重绘耗时。
///
/// 做法：抓一张真实屏幕 → 建会话 → 合成一次鼠标按下 + N 次拖动，
/// 每次拖动后强制 `displayIfNeeded()`，统计单帧平均/最差耗时。
enum CapturePerfSelfTest {

    @MainActor static func run(frames: Int = 60) -> Int32 {
        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }

        var captured: CaptureResult?
        let sem = DispatchSemaphore(value: 0)
        Task { @MainActor in
            captured = try? await ScreenCapturer.captureAllDisplays(includeCursor: false)
            sem.signal()
        }
        while sem.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard let result = captured, let display = result.displays.first else {
            print("FAIL: 没有抓到画面")
            return 1
        }

        let session = CaptureSession(result: result, settings: SettingsStore.shared.settings)
        session.start()
        guard let window = (NSApp.windows.first { $0 is SelectionOverlayWindow && $0.isVisible }
            ?? NSApp.windows.first { $0 is SelectionOverlayWindow }) else {
            print("FAIL: 覆盖层窗口没出现")
            return 1
        }
        window.contentView?.display()

        let start = display.quartzFrame.origin
        session.handleMouseDown(at: CGPoint(x: start.x + 200, y: start.y + 200), clickCount: 1)

        var drawTimes: [Double] = []
        var eventTimes: [Double] = []
        for index in 0..<frames {
            let point = CGPoint(x: start.x + 240 + CGFloat(index) * 8,
                                y: start.y + 260 + CGFloat(index) * 6)

            // 1) 处理器耗时（选区几何计算 + 文档更新）
            let eventStart = CACurrentMediaTime()
            session.handleMouseDragged(to: point)
            eventTimes.append((CACurrentMediaTime() - eventStart) * 1000)

            // 2) 让脏区真正画出来（displayIfNeeded 尊重脏区，display() 会整屏重画）
            let view = window.contentView as? SelectionOverlayView
            view?.displayIfNeeded()
            drawTimes.append(SelectionOverlayView.lastDrawMs)
        }
        session.handleMouseUp(at: CGPoint(x: start.x + 900, y: start.y + 700))
        let selection = session.selection ?? .zero

        let average = eventTimes.reduce(0, +) / Double(max(eventTimes.count, 1))
        let worst = eventTimes.max() ?? 0
        let p95 = eventTimes.sorted()[min(eventTimes.count - 1, Int(Double(eventTimes.count) * 0.95))]
        let drawAverage = drawTimes.reduce(0, +) / Double(max(drawTimes.count, 1))
        let drawWorst = drawTimes.max() ?? 0
        print(String(format: "capture-perf: frames=%d event avg=%.2fms p95=%.2fms worst=%.2fms | draw avg=%.2fms worst=%.2fms draws=%d | selection=%.0fx%.0f",
                     frames, average, p95, worst, drawAverage, drawWorst,
                     SelectionOverlayView.drawCount, selection.width, selection.height))
        session.finish()
        // 30ms 一帧 = 30fps 手感；超过就说明拖动会明显发黏
        return average < 30 ? 0 : 1
    }
}
