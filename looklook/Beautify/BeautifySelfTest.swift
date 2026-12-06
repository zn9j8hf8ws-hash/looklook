import AppKit

/// 美化渲染的证据生成：造一张像截图的内容（白底 + 文字 + 色块），跑真实渲染函数写出 PNG。
/// 只用于 --selftest-beautify，不参与产品链路。
enum BeautifySelfTest {

    @MainActor
    static func run(directory: String) -> Int32 {
        let url = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        guard let base = makeSampleScreenshot() else {
            print("beautify-selftest: make sample FAIL")
            return 1
        }
        var failures = 0

        var light = BeautifyStyle()
        light.background = BeautifyStyle.presets[0].1
        var dark = BeautifyStyle()
        dark.background = BeautifyStyle.presets[3].1
        dark.aspect = .square

        for (name, style) in [("beautify-light.png", light), ("beautify-dark-square.png", dark)] {
            guard let output = BeautifyRenderer.render(base: base, style: style),
                  let data = pngData(output.image) else {
                print("beautify-selftest: \(name) FAIL")
                failures += 1
                continue
            }
            try? data.write(to: url.appendingPathComponent(name))
            print("beautify-selftest: \(name) \(output.image.width)x\(output.image.height) -> ok")
        }
        // 工作区窗口本体：离屏渲染 contentView，不抓屏幕
        let controller = BeautifyWindowController(base: base)
        if let window = controller.window, let view = window.contentView {
            window.setContentSize(NSSize(width: 880, height: 560))
            view.frame = CGRect(origin: .zero, size: NSSize(width: 880, height: 560))
            window.orderFrontRegardless()
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let data = renderView(view) {
                try? data.write(to: url.appendingPathComponent("beautify-window.png"))
                print("beautify-selftest: beautify-window.png \(Int(view.bounds.width))x\(Int(view.bounds.height)) -> ok")
            } else {
                print("beautify-selftest: beautify-window FAIL")
                failures += 1
            }
        }
        if let window = controller.window, let view = window.contentView {
            window.setContentSize(NSSize(width: 620, height: 420))
            view.frame = CGRect(origin: .zero, size: NSSize(width: 620, height: 420))
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            if let data = renderView(view) {
                try? data.write(to: url.appendingPathComponent("beautify-window-min.png"))
                print("beautify-selftest: beautify-window-min.png \(Int(view.bounds.width))x\(Int(view.bounds.height)) -> ok")
            }
        }
        controller.window?.orderOut(nil)

        return failures == 0 ? 0 : 1
    }

    private static func makeSampleScreenshot() -> CGImage? {
        let width = 720, height = 460
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor.white.setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()

        NSColor(srgbRed: 0.15, green: 0.47, blue: 0.95, alpha: 1).setFill()
        CGRect(x: 32, y: height - 96, width: 220, height: 56).fill()

        let title = "LookLook 截图美化"
        (title as NSString).draw(at: CGPoint(x: 32, y: height - 170), withAttributes: [
            .font: NSFont.systemFont(ofSize: 30, weight: .semibold),
            .foregroundColor: NSColor(white: 0.12, alpha: 1)
        ])
        let body = "预览与导出共用同一个渲染函数，改参数看到什么，保存就是什么。"
        (body as NSString).draw(at: CGPoint(x: 32, y: height - 215), withAttributes: [
            .font: NSFont.systemFont(ofSize: 18, weight: .regular),
            .foregroundColor: NSColor(white: 0.35, alpha: 1)
        ])
        for index in 0..<4 {
            NSColor(srgbRed: 0.9 - Double(index) * 0.18, green: 0.35, blue: 0.45, alpha: 1).setFill()
            CGRect(x: 32 + index * 96, y: 40, width: 72, height: 72).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private static func renderView(_ view: NSView) -> Data? {
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        if let layer = view.layer {
            layer.render(in: context.cgContext)
        } else {
            view.draw(view.bounds)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
