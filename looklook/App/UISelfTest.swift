import AppKit

/// 界面快照自检：把工具条与二级条离屏渲染成 PNG，用于和 Snipaste 实机照片逐项对照。
enum UISelfTest {

    static func run(directory: String) -> Int32 {
        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var failures = 0

        // 默认按真实设置的 28 渲染；改前/改后对比时用 LOOKLOOK_TOOLBAR_ICON 对齐同一尺寸
        let iconSize = CGFloat(ProcessInfo.processInfo.environment["LOOKLOOK_TOOLBAR_ICON"].flatMap(Double.init) ?? 28)
        let toolbar = CaptureToolbarPanel(actions: ToolbarAction.defaultActions, iconSize: iconSize)
        toolbar.updateActiveAction(.pen)
        if let view = toolbar.contentView, write(view, to: directoryURL.appendingPathComponent("toolbar.png")) {
            print("ui-selftest: toolbar \(Int(view.frame.width))x\(Int(view.frame.height)) -> ok")
        } else {
            print("ui-selftest: toolbar FAIL")
            failures += 1
        }

        let regionFrame = RegionFrameView(frame: CGRect(x: 0, y: 0, width: 400, height: 260))
        if write(regionFrame, to: directoryURL.appendingPathComponent("region-frame.png")) {
            print("ui-selftest: region-frame 400x260 -> ok")
        } else {
            print("ui-selftest: region-frame FAIL")
            failures += 1
        }

        let hud = RecordingHUD()
        if captureWindow(hud, to: directoryURL.appendingPathComponent("hud-normal.png")) {
            print("ui-selftest: hud-normal -> ok")
        } else {
            print("ui-selftest: hud-normal FAIL")
            failures += 1
        }
        hud.orderOut(nil)
        let annotateHUD = RecordingHUD()
        annotateHUD.setAnnotationMode(true)
        if captureWindow(annotateHUD, to: directoryURL.appendingPathComponent("hud-annotate.png")) {
            print("ui-selftest: hud-annotate -> ok")
        } else {
            print("ui-selftest: hud-annotate FAIL")
            failures += 1
        }
        annotateHUD.orderOut(nil)

        for tool in [AnnotationTool.rect, .arrow, .pen, .mosaic, .text] {
            let panel = StylePanel(tool: tool, style: AnnotationStyle.default(for: tool))
            guard let view = panel.contentView else { failures += 1; continue }
            let name = "style-\(tool.rawValue).png"
            if write(view, to: directoryURL.appendingPathComponent(name)) {
                print("ui-selftest: \(name) \(Int(view.frame.width))x\(Int(view.frame.height)) -> ok")
            } else {
                print("ui-selftest: \(name) FAIL")
                failures += 1
            }
        }

        let grid = MoreColorsGridView()
        grid.setSelected(StylePanel.allSwatches[3])
        grid.layoutSubtreeIfNeeded()
        if write(grid, to: directoryURL.appendingPathComponent("style-more-colors.png")) {
            print("ui-selftest: style-more-colors \(Int(grid.fittingSize.width))x\(Int(grid.fittingSize.height)) -> ok")
        } else {
            print("ui-selftest: style-more-colors FAIL")
            failures += 1
        }

        print(failures == 0 ? "ui-selftest: PASS" : "ui-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    /// 真窗口截图：HUD 自带 layer 与圆角，离屏渲染会翻转/丢背景，直接抓窗口最可靠
    private static func captureWindow(_ window: NSWindow, to url: URL) -> Bool {
        window.orderFrontRegardless()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        try? FileManager.default.removeItem(at: url)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l\(window.windowNumber)", url.path]
        try? task.run()
        task.waitUntilExit()
        window.orderOut(nil)
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func write(_ view: NSView, to url: URL) -> Bool {
        let host = NSWindow(contentRect: view.bounds, styleMask: [.borderless],
                            backing: .buffered, defer: false)
        host.isOpaque = false
        host.backgroundColor = .clear
        host.contentView = view
        host.orderFront(nil)
        host.displayIfNeeded()
        view.layoutSubtreeIfNeeded()
        defer { host.orderOut(nil) }
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.translateBy(x: 0, y: CGFloat(height))
        context.cgContext.scaleBy(x: 1, y: -1)
        if let layer = view.layer {
            layer.render(in: context.cgContext)
        } else {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }
}
