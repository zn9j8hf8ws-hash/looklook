import AppKit
import CoreGraphics

/// `--selftest-toolbar-contrast`：把工具条分别压在白底、黑底、彩色底上，真屏抓图后算对比度。
///
/// 为什么不用离屏渲染：`NSVisualEffectView` 的毛玻璃是窗口服务器给的，离屏画出来只是块灰，
/// 量出来的数没有意义。这里强制走「真窗口 + 真截屏」。
///
/// 判据（D-089 / D-090）：
/// - 图标 ≥ 3:1；普通文字 ≥ 4.5:1（工具条当前无文字，留作后续面板用）
/// - 边界分档：3:1 是给"承载识别功能的控件轮廓"定的门槛，套到 1pt 装饰发丝线上会把白底玻璃逼成黑框。
///   深色底片仍要 ≥3:1（必须压住深底）；近白底片只要求"看得见且克制"（1.15…1.6）；
///   中间档背景本身变暗、亮边对比度天然上升，只设下界，设上界会误杀。
@MainActor
enum ToolbarContrastSelfTest {

    struct Result {
        let material: String
        let backdrop: String
        let backdropLuminance: Double
        let iconContrast: Double
        let borderContrast: Double
        var borderOK: Bool { ToolbarContrastSelfTest.borderCriterion(forBackdropLuminance: backdropLuminance)
            .contains(borderContrast) }
        var borderBand: BorderCriterion {
            ToolbarContrastSelfTest.borderCriterion(forBackdropLuminance: backdropLuminance)
        }
        var iconOK: Bool { iconContrast >= 3.0 }
        var ok: Bool { iconOK && borderOK }
    }

    /// 边界对比度的分档判据（见文件头 D-090）。`upper == nil` 表示只卡下界。
    struct BorderCriterion {
        let lower: Double
        let upper: Double?

        func contains(_ value: Double) -> Bool {
            value >= lower && (upper.map { value <= $0 } ?? true)
        }

        var text: String {
            guard let upper else { return String(format: "≥%.2f", lower) }
            return String(format: "%.2f–%.2f", lower, upper)
        }
    }

    nonisolated static func borderCriterion(forBackdropLuminance luminance: Double) -> BorderCriterion {
        if luminance < 128 {
            // 深色底片：边界必须立得住，仍是 3:1，上不封顶（越清楚越好）
            return BorderCriterion(lower: 3.0, upper: nil)
        }
        if luminance >= 200 {
            // 近白底片：白高光压在纯白上天然只有 1.2 左右，超过 1.6 就说明被调成黑框了
            return BorderCriterion(lower: 1.15, upper: 1.6)
        }
        // 中间档：背景越深、亮边对比越大，只卡"别看不见"
        return BorderCriterion(lower: 1.15, upper: nil)
    }

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 只给自检用：强制 App 外观，用来验证同一组底片在浅色/夜间下量出的数一致
        if let forced = ProcessInfo.processInfo.environment["LOOKLOOK_SELFTEST_APPEARANCE"] {
            NSApplication.shared.appearance = NSAppearance(named: forced == "dark" ? .darkAqua : .aqua)
            print("toolbar-contrast: 强制外观 \(forced)")
        }
        guard let screen = NSScreen.main else { print("FAIL: 没有屏幕"); return 1 }
        let scale = screen.backingScaleFactor

        let backdrops: [(String, NSColor)] = [
            ("white", .white),
            ("black", .black),
            ("color", NSColor(srgbRed: 0.94, green: 0.36, blue: 0.42, alpha: 1))
        ]
        // 只测生产可达的材质：`CaptureToolbarPanel.backdrop` 全仓没有被赋过值，跑的一直是默认
        // `.popover`；`.hud` 与 `.elevated` 是没接线的降级选项，其中 `.elevated` 走实心底、
        // 完全不看底片，在夜间量出来是「白底 + 深条」（icon 4.18、border 6.46），
        // 拿它当门槛会天天红。留着代码不等于要测它，矩阵只留 popover。
        let materials: [(String, CaptureToolbarPanel.Backdrop)] = [
            ("popover", .popover)
        ]

        var results: [Result] = []
        var lines: [String] = ["# 工具条材质对比度实测", "",
                              "| 材质 | 背景 | 图标最低对比度 | 边界对比度 | 判定 |",
                              "|---|---|---|---|---|"]

        for (materialName, material) in materials {
            for (backdropName, color) in backdrops {
                let shot = capture(material: material, backdrop: color, screen: screen,
                                   name: "toolbar-\(materialName)-\(backdropName).png", dir: dir)
                guard let shot else {
                    print("FAIL: \(materialName)/\(backdropName) 没抓到")
                    continue
                }
                let measured = measure(image: shot.image, panelFrame: shot.panelFrame,
                                       screenHeight: screen.frame.height, scale: scale,
                                       buttons: shot.buttons)
                let luminance = backdropLuminance(color)
                let result = Result(material: materialName, backdrop: backdropName,
                                    backdropLuminance: luminance,
                                    iconContrast: measured.icon, borderContrast: measured.border)
                results.append(result)
                let bandText = result.borderBand.text
                lines.append(String(format: "| %@ | %@ | %.2f:1 | %.2f:1（判据 %@） | %@ |",
                                    materialName, backdropName, measured.icon, measured.border,
                                    bandText, result.ok ? "PASS" : "**FAIL**"))
                print(String(format: "toolbar-contrast: %@/%@ L=%.0f icon=%.2f border=%.2f (需 %@) %@",
                             materialName, backdropName, luminance, measured.icon, measured.border,
                             bandText, result.ok ? "PASS" : "FAIL"))
            }
        }

        let worst = results.min { min($0.iconContrast, $0.borderContrast) < min($1.iconContrast, $1.borderContrast) }
        if let worst {
            lines.append("")
            lines.append(String(format: "最差组合：%@ / %@，图标 %.2f:1、边界 %.2f:1",
                                worst.material, worst.backdrop, worst.iconContrast, worst.borderContrast))
        }
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("toolbar-contrast.md"),
                                                 atomically: true, encoding: .utf8)

        let failures = results.filter { !$0.ok }.count
        print(failures == 0 ? "toolbar-contrast-selftest: PASS" : "toolbar-contrast-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    /// 背景页的感知亮度（0–255），用来选边界判据的档位
    private static func backdropLuminance(_ color: NSColor) -> Double {
        let c = color.usingColorSpace(.deviceRGB) ?? color
        return ToolbarTone.luminance(red: Double(c.redComponent) * 255,
                                     green: Double(c.greenComponent) * 255,
                                     blue: Double(c.blueComponent) * 255)
    }

    // MARK: - 抓图

    private struct Shot {
        let image: CGImage
        let panelFrame: CGRect
        let buttons: [CGRect]
    }

    private static func capture(material: CaptureToolbarPanel.Backdrop,
                                backdrop color: NSColor,
                                screen: NSScreen,
                                name: String,
                                dir: URL) -> Shot? {
        CaptureToolbarPanel.backdrop = material

        let backdropWindow = NSWindow(contentRect: screen.frame,
                                      styleMask: [.borderless], backing: .buffered, defer: false)
        backdropWindow.isOpaque = true
        backdropWindow.backgroundColor = color
        backdropWindow.hasShadow = false
        backdropWindow.level = .normal
        backdropWindow.collectionBehavior = [.canJoinAllSpaces, .stationary]
        backdropWindow.orderFrontRegardless()

        let panel = CaptureToolbarPanel(actions: ToolbarAction.defaultActions, iconSize: 28)
        panel.updateActiveAction(.pen)
        let size = panel.frame.size
        let origin = CGPoint(x: screen.frame.midX - size.width / 2,
                             y: screen.frame.midY - size.height / 2)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()

        // 喂底片：生产路径由 `CaptureSession` 把选区截图交给 `applyBackdrop`，自检里没有截图，
        // 用与背景窗同色的纯色图代替。不喂会掉进「底片为 nil」分支——玻璃显示真实毛玻璃，
        // 图标明暗退回系统外观，同一组底片在夜间模式量出的数是反的，自检就没法当门槛。
        panel.applyBackdrop(solid(color, size: size))

        RunLoop.main.run(until: Date().addingTimeInterval(0.45))

        let raw = dir.appendingPathComponent("raw-\(name)")
        try? FileManager.default.removeItem(at: raw)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", raw.path]
        try? task.run()
        task.waitUntilExit()

        let buttons = panel.contentView?.subviews
            .flatMap { $0 is NSStackView ? ($0 as! NSStackView).arrangedSubviews : [$0] }
            .compactMap { view -> CGRect? in
                guard let button = view as? ToolbarButton else { return nil }
                let inWindow = button.convert(button.bounds, to: nil)
                return panel.convertToScreen(inWindow)
            } ?? []

        let panelFrame = panel.frame
        panel.orderOut(nil)
        panel.close()
        backdropWindow.orderOut(nil)
        backdropWindow.close()

        guard let source = CGImageSourceCreateWithURL(raw as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // 留一张裁剪图当证据
        crop(image: image, rect: pixelRect(panelFrame, screenHeight: screen.frame.height,
                                           scale: screen.backingScaleFactor, pad: 6))?
            .writePNG(to: dir.appendingPathComponent("crop-\(name)"))
        return Shot(image: image, panelFrame: panelFrame, buttons: buttons)
    }

    /// 与背景窗同色的纯色底片，尺寸给玻璃一个够采样的面积即可
    private static func solid(_ color: NSColor, size: CGSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.unlockFocus()
        return image
    }

    private static func pixelRect(_ rect: CGRect, screenHeight: CGFloat, scale: CGFloat, pad: CGFloat) -> CGRect {
        CGRect(x: (rect.minX - pad) * scale,
               y: (screenHeight - rect.maxY - pad) * scale,
               width: (rect.width + pad * 2) * scale,
               height: (rect.height + pad * 2) * scale)
    }

    private static func crop(image: CGImage, rect: CGRect) -> CGImage? {
        image.cropping(to: rect.integral)
    }

    // MARK: - 量对比度

    private static func measure(image: CGImage, panelFrame: CGRect, screenHeight: CGFloat,
                                scale: CGFloat, buttons: [CGRect]) -> (icon: Double, border: Double) {
        let width = image.width, height = image.height
        guard let data = pixels(of: image) else { return (0, 0) }

        func luminance(_ x: Int, _ y: Int) -> Double {
            let i = (y * width + x) * 4
            let r = Double(data[i]) / 255, g = Double(data[i + 1]) / 255, b = Double(data[i + 2]) / 255
            func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }

        func contrast(_ a: Double, _ b: Double) -> Double {
            let hi = max(a, b), lo = min(a, b)
            return (hi + 0.05) / (lo + 0.05)
        }

        // 逐按钮：取按钮内亮度中位数当底色，取偏离中位数最远的当图标色
        var worstIcon = Double.greatestFiniteMagnitude
        for button in buttons {
            let rect = pixelRect(button, screenHeight: screenHeight, scale: scale, pad: -3).integral
            let x0 = max(0, Int(rect.minX)), x1 = min(width, Int(rect.maxX))
            let y0 = max(0, Int(rect.minY)), y1 = min(height, Int(rect.maxY))
            guard x1 > x0, y1 > y0 else { continue }
            var values: [Double] = []
            values.reserveCapacity((x1 - x0) * (y1 - y0))
            for y in stride(from: y0, to: y1, by: 1) {
                for x in stride(from: x0, to: x1, by: 1) {
                    values.append(luminance(x, y))
                }
            }
            guard !values.isEmpty else { continue }
            values.sort()
            let bg = values[values.count / 2]
            let low = values[Int(Double(values.count) * 0.02)]
            let high = values[Int(Double(values.count) * 0.98)]
            let icon = max(contrast(bg, low), contrast(bg, high))
            if ProcessInfo.processInfo.environment["LOOKLOOK_CONTRAST_DEBUG"] != nil {
                print(String(format: "    button @%.0f,%.0f icon=%.2f bg=%.3f low=%.3f high=%.3f",
                             button.minX, button.minY, icon, bg, low, high))
            }
            worstIcon = min(worstIcon, icon)
        }

        // 边界：面板边缘内 1px 的线与面板外 4px 的背景
        let panelPixels = pixelRect(panelFrame, screenHeight: screenHeight, scale: scale, pad: 0).integral
        let borderY = Int(panelPixels.midY)
        let insideX = Int(panelPixels.minX) + 1
        let outsideX = Int(panelPixels.minX) - 5
        var borderContrast = Double.greatestFiniteMagnitude
        if insideX >= 0, outsideX >= 0, insideX < width, borderY < height {
            // 边框是 1pt（2x 下 2px）且带抗锯齿，取边带里最暗/最亮的那颗才算数
            let outside = luminance(outsideX, borderY)
            var band: [Double] = []
            for dx in 0..<3 {
                let x = Int(panelPixels.minX) + dx
                guard x >= 0, x < width else { continue }
                band.append(luminance(x, borderY))
            }
            let extreme = band.min().map { min($0, outside) }.flatMap { lo in
                band.max().map { hi in max(contrast(outside, lo), contrast(outside, hi)) }
            } ?? 0
            borderContrast = extreme
        }

        return (worstIcon == .greatestFiniteMagnitude ? 0 : worstIcon,
                borderContrast == .greatestFiniteMagnitude ? 0 : borderContrast)
    }

    private static func pixels(of image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &data, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return data
    }
}

private extension CGImage {
    func writePNG(to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, self, nil)
        CGImageDestinationFinalize(dest)
    }
}
