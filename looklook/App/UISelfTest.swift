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

        // 两行同宽预览：验收要看的「两行悬浮条」整体效果（真实面板 view 离屏合成）
        do {
            // write() 会把 contentView 借给临时窗口，这里必须用新面板，别复用在上面渲染过的实例
            let top = CaptureToolbarPanel(actions: ToolbarAction.defaultActions, iconSize: iconSize)
            top.updateActiveAction(.arrow)
            let naturalStyle = StylePanel(tool: .arrow, style: AnnotationStyle.default(for: .arrow))
            let unified = max(top.frame.width, naturalStyle.nativeWidth)
            let style = StylePanel(tool: .arrow, style: AnnotationStyle.default(for: .arrow), width: unified)
            top.setBarWidth(unified)
            if writeTwoRow(toolbar: top, style: style,
                           to: directoryURL.appendingPathComponent("two-row.png")) {
                print("ui-selftest: two-row \(Int(unified))x\(Int(CaptureToolbarPanel.height * 2 + Theme.Metrics.barRowGap)) -> ok")
            } else {
                print("ui-selftest: two-row FAIL")
                failures += 1
            }
            if abs(top.frame.width - style.frame.width) > 0.5 {
                print("ui-selftest: two-row width mismatch \(top.frame.width) vs \(style.frame.width) FAIL")
                failures += 1
            }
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

        for tool in [AnnotationTool.rect, .arrow, .pen, .mosaic, .text, .number] {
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

    /// 在真实窗口里摆出两行悬浮条，再用系统截图抓这个窗口本身（验收用）。
    /// 面板 contentView 被临时搬进宿主窗口，所以这张图是真实窗口渲染，不是设计稿合成。
    static func runPreviewWindows(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let toolbar = CaptureToolbarPanel(actions: ToolbarAction.defaultActions, iconSize: 28)
        toolbar.updateActiveAction(.arrow)
        let naturalStyle = StylePanel(tool: .arrow, style: AnnotationStyle.default(for: .arrow))
        let unified = max(toolbar.frame.width, naturalStyle.nativeWidth)
        let style = StylePanel(tool: .arrow, style: AnnotationStyle.default(for: .arrow), width: unified)
        toolbar.setBarWidth(unified)

        let margin: CGFloat = 16
        let gap = Theme.Metrics.barRowGap
        let rowHeight = CaptureToolbarPanel.height
        let size = CGSize(width: unified + margin * 2, height: rowHeight * 2 + gap + margin * 2)

        guard let top = toolbar.contentView, let bottom = style.contentView else {
            print("preview-windows: FAIL (no content view)")
            return 1
        }
        let host = NSWindow(contentRect: CGRect(origin: CGPoint(x: 260, y: 320), size: size),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        host.isOpaque = true
        host.backgroundColor = NSColor(srgbRed: 0.90, green: 0.93, blue: 0.97, alpha: 1)
        host.hasShadow = true
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(srgbRed: 0.90, green: 0.93, blue: 0.97, alpha: 1).cgColor

        top.autoresizingMask = []
        bottom.autoresizingMask = []
        top.frame = CGRect(x: margin, y: margin + rowHeight + gap,
                           width: unified, height: rowHeight)
        bottom.frame = CGRect(x: margin, y: margin, width: unified, height: rowHeight)
        container.addSubview(top)
        container.addSubview(bottom)
        host.contentView = container
        host.orderFrontRegardless()
        host.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))

        let url = dir.appendingPathComponent("preview-two-row-window.png")
        try? FileManager.default.removeItem(at: url)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l\(host.windowNumber)", url.path]
        try? task.run()
        task.waitUntilExit()
        host.orderOut(nil)
        let ok = FileManager.default.fileExists(atPath: url.path)
        print(ok ? "preview-windows: preview-two-row-window.png -> ok" : "preview-windows: FAIL")
        return ok ? 0 : 1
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

    /// 上下两行合成一张：两块面板分别进真实窗口渲染，再拼到浅色底上，不抓桌面
    private static func writeTwoRow(toolbar: CaptureToolbarPanel, style: StylePanel, to url: URL) -> Bool {
        let dir = url.deletingLastPathComponent()
        let topURL = dir.appendingPathComponent("_two-row-top.png")
        let bottomURL = dir.appendingPathComponent("_two-row-bottom.png")
        guard let top = toolbar.contentView, let bottom = style.contentView,
              write(top, to: topURL), write(bottom, to: bottomURL),
              let topImage = NSImage(contentsOf: topURL),
              let bottomImage = NSImage(contentsOf: bottomURL) else { return false }
        defer {
            try? FileManager.default.removeItem(at: topURL)
            try? FileManager.default.removeItem(at: bottomURL)
        }

        let margin: CGFloat = 16
        let gap = Theme.Metrics.barRowGap
        let width = max(topImage.size.width, bottomImage.size.width) + margin * 2
        let height = topImage.size.height + gap + bottomImage.size.height + margin * 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(width), pixelsHigh: Int(height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(srgbRed: 0.90, green: 0.93, blue: 0.97, alpha: 1).setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: width, height: height)).fill()

        bottomImage.draw(in: CGRect(x: margin, y: margin,
                                    width: bottomImage.size.width, height: bottomImage.size.height))
        topImage.draw(in: CGRect(x: margin, y: margin + bottomImage.size.height + gap,
                                 width: topImage.size.width, height: topImage.size.height))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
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
