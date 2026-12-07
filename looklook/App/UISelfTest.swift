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

        // 自定义顺序 + 隐藏：证明设置页改的东西真的画到了条上，不是只存在 JSON 里
        do {
            let order = ["save", "pin", "record", "scrollCapture", "number",
                         "mosaic", "text", "pen", "arrow", "rect"]
            let visible = ToolbarOrder.visibleActions(order: order, hidden: ["mosaic"])
            let custom = CaptureToolbarPanel(actions: visible, iconSize: iconSize, includeSelector: false)
            if let view = custom.contentView,
               write(view, to: directoryURL.appendingPathComponent("toolbar-custom.png")) {
                print("ui-selftest: toolbar-custom \(visible.count) tools -> ok")
            } else {
                print("ui-selftest: toolbar-custom FAIL")
                failures += 1
            }
            if visible.contains(.mosaic) {
                print("ui-selftest: toolbar-custom 没有过滤隐藏项 FAIL")
                failures += 1
            }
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
        // 以前这里是「翻 CTM + layer.render」：位图图层（图标）会被上下镜像，
        // 文字不会，于是自检图里所有箭头都反着——照图验收等于看错图。
        // cacheDisplay 走 AppKit 自己的绘制路径，方向和屏幕上一致。
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }

    /// 玻璃预览：画一张“彩色网页”，把真实工具条摆在上面，按生产逻辑裁图模糊铺底。
    static func runGlassPreview(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let pageSize = NSSize(width: 960, height: 340)
        guard let page = makePageImage(size: pageSize),
              let pageCG = page.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 1 }

        let root = NSView(frame: NSRect(origin: .zero, size: pageSize))
        root.wantsLayer = true
        root.layer?.contents = pageCG
        root.layer?.contentsGravity = .resize

        func attach(_ content: NSView, at origin: NSPoint) {
            content.removeFromSuperview()
            content.setFrameOrigin(origin)
            root.addSubview(content)
            // 整条一起裁：玻璃视图这时可能还没布局，按容器 frame 裁更稳
            let scale = CGFloat(pageCG.width) / pageSize.width
            let rect = CGRect(x: origin.x * scale,
                              y: (pageSize.height - origin.y - content.frame.height) * scale,
                              width: content.frame.width * scale,
                              height: content.frame.height * scale)
            let backdrop = ToolbarBackdrop.blurred(image: pageCG, rectInImage: rect, radius: 16 * scale)
            let glasses = content.subviews.compactMap { $0 as? ToolbarGlassView }
            print("glass-preview: rect=\(rect) backdrop=\(backdrop?.size ?? .zero) glasses=\(glasses.count)")
            if let backdrop, let tiff = backdrop.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("backdrop-\(Int(rect.minY)).png"))
            }
            glasses.forEach { $0.applyBackdrop(backdrop) }
        }

        let toolbar = CaptureToolbarPanel(actions: ToolbarAction.defaultActions, iconSize: 28)
        let toolbarWidth = toolbar.contentView?.frame.width ?? 0
        if let container = toolbar.contentView { attach(container, at: NSPoint(x: 40, y: 190)) }

        // 二级条要和第一行同中线居中、间距取生产值 StylePanelLayout.gap，别自己编一个 16
        let style = StylePanel(tool: .rect, style: AnnotationStyle())
        if let container = style.contentView {
            let width = container.frame.width
            let height = container.frame.height
            let x = 40 + (toolbarWidth - width) / 2
            let y = 190 - StylePanelLayout.gap - height
            attach(container, at: NSPoint(x: x, y: y))
        }

        let host = NSWindow(contentRect: root.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        host.isOpaque = false
        host.backgroundColor = .clear
        host.contentView = root
        host.orderFront(nil)
        host.displayIfNeeded()
        root.layoutSubtreeIfNeeded()

        // 固定两套外观各出一张：系统色随时会跟着日出日落变，验收图不能跟着变
        host.appearance = NSAppearance(named: .aqua)
        root.appearance = NSAppearance(named: .aqua)
        root.needsDisplay = true
        let ok = write(root, to: dir.appendingPathComponent("glass-over-page.png"))

        host.appearance = NSAppearance(named: .darkAqua)
        root.appearance = NSAppearance(named: .darkAqua)
        root.needsDisplay = true
        _ = write(root, to: dir.appendingPathComponent("glass-over-page-dark.png"))

        // 离屏 cacheDisplay 拿不到图层里的位图底，用它验收会把「玻璃」看成一块灰。
        // 这里再抓一张窗口服务器的真实合成结果，只有当这张图说得上话。
        host.displayIfNeeded()
        let windowNumber = host.windowNumber
        if windowNumber > 0,
           let shot = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(windowNumber),
                                              [.boundsIgnoreFraming, .bestResolution]) {
            let rep = NSBitmapImageRep(cgImage: shot)
            if let png = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("glass-over-page-screen.png"))
                print("glass-preview: screen shot \(shot.width)x\(shot.height)")
            }
        } else {
            print("glass-preview: screen shot unavailable")
        }
        host.orderOut(nil)
        print("glass-preview: \(ok ? "ok" : "FAIL")")
        return ok ? 0 : 1
    }

    /// 模拟网页：左半彩色大图、右半白纸 + 深色文字条；
    /// LOOKLOOK_GLASS_PAGE=dark 时换成"半屏纯黑 + 半屏白字页"，专门验深底套件
    private static func makePageImage(size: NSSize) -> NSImage? {
        if ProcessInfo.processInfo.environment["LOOKLOOK_GLASS_PAGE"] == "dark" {
            return NSImage(size: size, flipped: false) { rect in
                NSColor(srgbRed: 0.04, green: 0.04, blue: 0.05, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: rect.width * 0.62, height: rect.height).fill()
                NSColor.white.setFill()
                NSRect(x: rect.width * 0.62, y: 0, width: rect.width * 0.38, height: rect.height).fill()
                for i in 0..<9 {
                    let bar = NSRect(x: rect.width * 0.62 + 24,
                                     y: 24 + CGFloat(i) * 30,
                                     width: i % 3 == 2 ? 150 : 240, height: 10)
                    NSColor.black.withAlphaComponent(0.45).setFill()
                    bar.fill()
                }
                return true
            }
        }
        return NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            if let gradient = NSGradient(colors: [.systemPink, .systemTeal, .systemYellow]) {
                gradient.draw(in: NSRect(x: 0, y: 0, width: 380, height: rect.height), angle: -35)
            }
            for i in 0..<9 {
                let bar = NSRect(x: 420, y: 24 + CGFloat(i) * 30,
                                 width: i % 3 == 2 ? 300 : 480, height: 10)
                NSColor.black.withAlphaComponent(i % 3 == 0 ? 0.55 : 0.28).setFill()
                bar.fill()
            }
            return true
        }
    }

}
