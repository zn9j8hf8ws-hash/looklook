import AppKit

/// `--selftest-record-live-shot <dir>`：按真实录制路径起一次录制，在录到一半时整屏截图，
/// 看用户在屏幕上到底能看到什么（HUD、范围边框、标注画布）。
enum RecordLiveShotSelfTest {

    @MainActor static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // 用真实选区：屏幕中间偏上一块，跟用户框选出来的差不多
        guard let screen = NSScreen.main else { print("FAIL: 没有屏幕"); return 1 }
        let full = screen.frame
        let region = CGRect(x: full.midX - 400, y: full.midY - 240, width: 800, height: 480)

        var finished = false
        var shotTaken = false

        RecordingController.shared.beginForSelfTest(region: region, seconds: 6) { url in
            print("live-shot: finished url=\(url?.path ?? "nil")")
            finished = true
        }

        // 1.4 秒后整屏截图（此时已在录制中，HUD 应该可见）
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            let shot = dir.appendingPathComponent("record-live-screen.png")
            try? FileManager.default.removeItem(at: shot)
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-o", shot.path]
            try? task.run()
            task.waitUntilExit()
            shotTaken = FileManager.default.fileExists(atPath: shot.path)
            print("live-shot: screen=\(shotTaken) path=\(shot.path)")
        }

        // 2.6 秒时进标注态、画一条箭头，再整屏截一张，证明屏幕上真的能画
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            RecordingController.shared.toggleAnnotationModeForSelfTest()
            guard let pad = RecordingController.shared.annotationPadForSelfTest,
                  let view = pad.contentView as? AnnotationPadView else { return }
            // 传进来的是视图坐标（y 向下），转成窗口坐标（y 向上）再合成事件
            func send(_ type: NSEvent.EventType, _ viewPoint: CGPoint) {
                let point = CGPoint(x: viewPoint.x, y: view.bounds.height - viewPoint.y)
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: pad.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                case .leftMouseUp: view.mouseUp(with: event)
                default: break
                }
            }
            let size = view.bounds.size
            send(.leftMouseDown, CGPoint(x: size.width * 0.2, y: size.height * 0.25))
            send(.leftMouseDragged, CGPoint(x: size.width * 0.5, y: size.height * 0.5))
            send(.leftMouseUp, CGPoint(x: size.width * 0.72, y: size.height * 0.66))

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let shot = dir.appendingPathComponent("record-live-annotate.png")
                try? FileManager.default.removeItem(at: shot)
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-x", "-o", shot.path]
                try? task.run()
                task.waitUntilExit()
                print("live-shot: annotateScreen=\(FileManager.default.fileExists(atPath: shot.path)) marks=\(view.markCount)")
            }
        }

        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline, !finished {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        print(shotTaken && finished ? "PASS" : "FAIL")
        return shotTaken && finished ? 0 : 1
    }
}
