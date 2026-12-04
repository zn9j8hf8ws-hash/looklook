import AppKit

/// `--selftest-annotate-pad <dir>`：验证「标注浮层」本身能不能收到鼠标、画出线、并且真的显示在屏幕上。
///
/// 用合成的鼠标事件直接喂浮层视图，再截它自己的窗口——不需要真的用手拖。
enum AnnotatePadSelfTest {

    @MainActor static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let region = CGRect(x: 300, y: 300, width: 420, height: 300)
        let pad = AnnotationPadWindow(region: region)
        pad.orderFrontRegardless()
        pad.isDrawing = true
        pad.tool = .arrow
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        guard let view = pad.contentView as? AnnotationPadView else {
            print("FAIL: 浮层视图类型不对")
            return 1
        }

        func send(_ type: NSEvent.EventType, at point: CGPoint) {
            guard let event = NSEvent.mouseEvent(with: type, location: point,
                                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: pad.windowNumber, context: nil,
                                                 eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: break
            }
        }

        // 视图是 flipped，坐标就是画布坐标（左上原点）
        send(.leftMouseDown, at: CGPoint(x: 40, y: 40))
        send(.leftMouseDragged, at: CGPoint(x: 180, y: 120))
        send(.leftMouseDragged, at: CGPoint(x: 320, y: 220))
        send(.leftMouseUp, at: CGPoint(x: 320, y: 220))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let marks = view.markCount
        print("pad-selftest: marks=\(marks)")

        // 截浮层窗口自己（透明窗口也能截到画的内容）
        let shot = dir.appendingPathComponent("annotate-pad.png")
        try? FileManager.default.removeItem(at: shot)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l\(pad.windowNumber)", shot.path]
        try? task.run()
        task.waitUntilExit()
        let shotOK = FileManager.default.fileExists(atPath: shot.path)

        // 再量一下截图里有没有红色像素
        var redPixels = -1
        if let image = NSImage(contentsOf: shot),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let width = cg.width, height = cg.height
            var data = [UInt8](repeating: 0, count: width * height * 4)
            if let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
                var count = 0
                for index in stride(from: 0, to: data.count, by: 4) {
                    let r = Int(data[index]), g = Int(data[index + 1]), b = Int(data[index + 2])
                    if r > 150, g < 110, b < 110 { count += 1 }
                }
                redPixels = count
            }
        }

        pad.orderOut(nil)
        print("pad-selftest: screenshot=\(shotOK) redPixels=\(redPixels) path=\(shot.path)")
        let passed = marks == 1 && shotOK && redPixels > 100
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}
