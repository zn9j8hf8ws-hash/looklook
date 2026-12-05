import AppKit

/// `--selftest-toolbar-occlusion`：200×200 小选区 + 工具条 + 样式面板同时在场时会不会互相压。
///
/// 用真窗口、真桌面、真抓图。灰块窗口当"选区内容"，两块面板走与运行时完全相同的落位函数
/// （ToolbarLayout + StylePanelLayout），所以这里看到的遮挡就是用户会看到的遮挡。
enum ToolbarOcclusionSelfTest {

    static func run(directory: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        guard let screen = NSScreen.screens.first else {
            print("toolbar-occlusion: 没有屏幕")
            return 1
        }

        let root = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let primaryHeight = NSScreen.screens[0].frame.height
        let geometry = ScreenGeometry(primaryHeight: primaryHeight)

        // 贴屏幕底边的 200×200 选区：工具条会被翻到选区上方，是最容易压图的一档
        let selectionAppKit = CGRect(x: screen.frame.midX - 100,
                                     y: screen.frame.minY + 30,
                                     width: Theme.Metrics.smallSelectionProbe.width,
                                     height: Theme.Metrics.smallSelectionProbe.height)

        let mock = MockSelectionWindow(frame: selectionAppKit)
        mock.orderFrontRegardless()

        let toolbar = CaptureToolbarPanel(actions: ToolbarAction.defaultActions, iconSize: 28)
        toolbar.updateActiveAction(.pen)
        let size = toolbar.frame.size
        let stylePanel = StylePanel(tool: .pen, style: .default(for: .pen))
        let panelSize = stylePanel.frame.size
        let quartzSelection = geometry.quartzRect(fromAppKit: selectionAppKit)
        // 与运行时一致：先按「工具条 + 二级条」总高度决定上下，二级条再贴同侧
        let quartzToolbar = ToolbarLayout.frame(selection: quartzSelection,
                                                size: size,
                                                screens: [geometry.quartzRect(fromAppKit: screen.frame)],
                                                reserveBelow: StylePanelLayout.gap + panelSize.height)
        toolbar.setFrame(geometry.appKitRect(fromQuartz: quartzToolbar), display: true)
        toolbar.orderFrontRegardless()

        let side: PanelSide = toolbar.frame.maxY > selectionAppKit.minY + 1 ? .above : .below
        let origin = StylePanelLayout.origin(size: panelSize,
                                             anchor: toolbar.frame,
                                             reference: toolbar.frame,
                                             screen: screen.frame,
                                             side: side)
        stylePanel.setFrame(CGRect(origin: origin, size: panelSize), display: true)
        stylePanel.orderFrontRegardless()

        RunLoop.current.run(until: Date().addingTimeInterval(0.8))

        let full = root.appendingPathComponent("occlusion-200-full.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", full.path]
        try? process.run()
        process.waitUntilExit()

        let union = selectionAppKit
            .union(toolbar.frame)
            .union(stylePanel.frame)
            .insetBy(dx: -24, dy: -24)
        let scale = CGFloat(screen.backingScaleFactor)
        let pixelRect = CGRect(x: union.minX * scale,
                               y: (primaryHeight - union.maxY) * scale,
                               width: union.width * scale,
                               height: union.height * scale)

        print(String(format: "toolbar-occlusion: selection=%@ toolbar=%@ panel=%@",
                     NSStringFromRect(selectionAppKit),
                     NSStringFromRect(toolbar.frame),
                     NSStringFromRect(stylePanel.frame)))
        print("toolbar-occlusion: 面板压选区 = \(stylePanel.frame.intersects(selectionAppKit))")
        print("toolbar-occlusion: 工具条压选区 = \(toolbar.frame.intersects(selectionAppKit))")
        print("toolbar-occlusion: 面板压工具条 = \(stylePanel.frame.intersects(toolbar.frame))")
        print("toolbar-occlusion: crop \(Int(pixelRect.minX)),\(Int(pixelRect.minY)),\(Int(pixelRect.width)),\(Int(pixelRect.height))")
        print("toolbar-occlusion: full -> \(full.path)")

        stylePanel.orderOut(nil)
        toolbar.orderOut(nil)
        mock.orderOut(nil)

        let ok = !stylePanel.frame.intersects(selectionAppKit)
            && !toolbar.frame.intersects(selectionAppKit)
            && !stylePanel.frame.intersects(toolbar.frame)
        print("toolbar-occlusion-selftest: \(ok ? "PASS" : "FAIL")")
        return ok ? 0 : 1
    }
}

/// 代表"被截取的那 200×200 内容"。灰底 + 网格 + 尺寸字样，压上去一眼就能看出来。
private final class MockSelectionWindow: NSWindow {

    init(frame: CGRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: false)
        isOpaque = true
        backgroundColor = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)
        level = .floating
        hasShadow = false
        ignoresMouseEvents = true
        contentView = MockSelectionContent(frame: CGRect(origin: .zero, size: frame.size))
    }
}

private final class MockSelectionContent: NSView {

    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1).setFill()
        bounds.fill()

        NSColor(srgbRed: 0.80, green: 0.80, blue: 0.82, alpha: 1).setStroke()
        let grid = NSBezierPath()
        grid.lineWidth = 1
        var x: CGFloat = 20
        while x < bounds.width { grid.move(to: CGPoint(x: x, y: 0)); grid.line(to: CGPoint(x: x, y: bounds.height)); x += 20 }
        var y: CGFloat = 20
        while y < bounds.height { grid.move(to: CGPoint(x: 0, y: y)); grid.line(to: CGPoint(x: bounds.width, y: y)); y += 20 }
        grid.stroke()

        let text = "选区内容 200×200"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 0.35, green: 0.35, blue: 0.38, alpha: 1)
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let size = string.size()
        string.draw(at: CGPoint(x: (bounds.width - size.width) / 2,
                                y: (bounds.height - size.height) / 2))

        NSColor(srgbRed: 0.10, green: 0.10, blue: 0.11, alpha: 0.55).setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }
}
