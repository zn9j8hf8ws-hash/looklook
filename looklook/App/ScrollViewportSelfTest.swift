import AppKit
import CoreGraphics

/// `--selftest-scroll-viewport <dir>`：长截图的「范围框」两件事各验一次。
///
/// 1. 真屏截图里能看到框（证据图 `scroll-viewport.png`）
/// 2. 框显示时抓选区与隐藏后抓选区逐像素一致 —— 证明它不会进长图
enum ScrollViewportSelfTest {

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        guard let screen = NSScreen.main else {
            print("FAIL: 没有可用屏幕")
            return 1
        }
        let appKitRegion = CGRect(x: (screen.frame.midX - 300).rounded(),
                                  y: (screen.frame.midY - 150).rounded(),
                                  width: 600, height: 300)
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? screen.frame.height)
        let quartzRegion = geometry.quartzRect(fromAppKit: appKitRegion)

        var failures: [String] = []
        var lines: [String] = ["# 长截图范围框自检", ""]

        let viewport = ScrollCaptureViewport(region: appKitRegion)
        viewport.updateSize(pointSize: appKitRegion.size)
        viewport.orderFrontRegardless()

        // 实时预览面板：贴一张假长图，确认它画得出来、也不进抓图
        let preview = ScrollCapturePreview()
        preview.place(beside: appKitRegion, visible: screen.visibleFrame)
        preview.update(image: ScrollTestPage.render(width: 600, height: 2600), height: 2600, screens: 2.7)
        preview.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 500_000_000)

        let shotURL = dir.appendingPathComponent("scroll-viewport.png")
        try? FileManager.default.removeItem(at: shotURL)
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", shotURL.path]
        try? shot.run()
        shot.waitUntilExit()

        let withBorder = await ScrollCaptureSession.capture(region: quartzRegion)
        preview.orderOut(nil)
        viewport.orderOut(nil)
        try? await Task.sleep(nanoseconds: 300_000_000)
        let withoutBorder = await ScrollCaptureSession.capture(region: quartzRegion)

        lines.append("- 范围框：AppKit \(Self.describe(appKitRegion)) / Quartz \(Self.describe(quartzRegion))")
        lines.append("- 证据图：`scroll-viewport.png`（范围框 + 实时预览）（\(FileManager.default.fileExists(atPath: shotURL.path) ? "已写" : "没写成")）")

        if shot.terminationStatus != 0 || !FileManager.default.fileExists(atPath: shotURL.path) {
            failures.append("真屏截图失败")
        }

        if let a = withBorder?.0, let b = withoutBorder?.0 {
            lines.append("- 抓选区像素：\(a.width)×\(a.height)")
            let difference = Self.pixelDifference(a, b)
            lines.append("- 显示框 / 隐藏框 两张抓图平均差：\(difference.map { String(format: "%.4f", $0) } ?? "尺寸不一致")")
            if difference != 0 {
                failures.append("范围框被拼进了抓图")
            }
        } else {
            failures.append("抓选区失败")
        }

        lines.append("")
        lines.append(failures.isEmpty ? "PASS" : "FAIL: " + failures.joined(separator: "；"))
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: dir.appendingPathComponent("scroll-viewport.md"), atomically: true, encoding: .utf8)

        if !failures.isEmpty {
            Log.capture.error("scroll viewport selftest failed: \(failures.joined(separator: "; "), privacy: .public)")
            return 1
        }
        Log.capture.info("scroll viewport selftest passed")
        return 0
    }

    private static func describe(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height))"
    }

    private static func pixelDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height else { return nil }
        let width = a.width, height = a.height
        func bytes(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            return ok ? data : nil
        }
        guard let left = bytes(a), let right = bytes(b) else { return nil }
        var total = 0.0
        for index in stride(from: 0, to: left.count, by: 4) {
            total += abs(Double(left[index]) - Double(right[index]))
        }
        return total / Double(left.count / 4) / 255.0
    }
}
