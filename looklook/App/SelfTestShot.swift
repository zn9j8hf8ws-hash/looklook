import AppKit

/// 界面自检共用的取图工具：把窗口或视图落成 PNG。
///
/// 只用测试代码，不参与正式运行路径。
enum SelfTestShot {

    /// 真窗口截图：透明/毛玻璃/圆角窗口靠窗口号抓最忠实，离屏渲染会丢背景与圆角
    static func window(_ window: NSWindow, to url: URL) -> Bool {
        window.orderFrontRegardless()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        try? FileManager.default.removeItem(at: url)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l\(window.windowNumber)", url.path]
        try? task.run()
        task.waitUntilExit()
        window.orderOut(nil)
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 离屏渲染：适合没有窗口材质、纯自绘的面板
    static func view(_ view: NSView, to url: URL) -> Bool {
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }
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

    /// 自检用的样张：渐变 + 两条斜线，足够看出缩放与边界，不依赖外部图片
    static func sampleImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colors = [CGColor(red: 0.20, green: 0.55, blue: 0.95, alpha: 1),
                      CGColor(red: 0.95, green: 0.45, blue: 0.35, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: 0, y: 0),
                                       end: CGPoint(x: CGFloat(width), y: CGFloat(height)),
                                       options: [])
        }
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
        context.setLineWidth(CGFloat(max(2, width / 60)))
        context.move(to: CGPoint(x: 0, y: 0))
        context.addLine(to: CGPoint(x: CGFloat(width), y: CGFloat(height)))
        context.move(to: CGPoint(x: 0, y: CGFloat(height) / 2))
        context.addLine(to: CGPoint(x: CGFloat(width), y: CGFloat(height) / 2))
        context.strokePath()
        return context.makeImage()
    }
}
