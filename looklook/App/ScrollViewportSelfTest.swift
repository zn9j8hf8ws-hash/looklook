import AppKit
import CoreGraphics

/// `--selftest-scroll-viewport <dir>`：长截图的「范围框」验三件事。
///
/// 1. 合成用例（不依赖屏幕）：框真的被拼进图时必须检出；背景噪声/整体曝光变化/局部运动必须不误报
/// 2. 真屏：抓选区与隐藏框后抓选区，用同一套判定确认框没有进图
/// 3. 证据图 `scroll-viewport.png`、`viewport-with-frame.png`、`viewport-without-frame.png`
///
/// 判定不看"整图平均差"一个数——那既会被背景运动污染，也说不清"是框还是噪声"。
enum ScrollViewportSelfTest {

    // MARK: - 判定

    /// 环带签名：只比较框边 2px 环带与框内区域的差异。
    /// 背景运动、整体曝光变化会同时改变两者，环带/内部比值不动；框被拼进图时只有环带变。
    struct RingSignature {
        var ring: Double
        var interior: Double
        var mean: Double

        /// 环带明显有变化，且是"环带独有"的变化
        var detected: Bool { ring > 0.02 && ring > interior * 4 }
    }

    static func ringSignature(with frame: CGImage, hidden: CGImage,
                              rect: CGRect, thickness: Int = 2) -> RingSignature? {
        guard let grid = diffGrid(frame, hidden) else { return nil }
        let width = grid.width, height = grid.height
        let inner = rect.insetBy(dx: CGFloat(thickness + 4), dy: CGFloat(thickness + 4))
        let edge = rect.insetBy(dx: CGFloat(thickness), dy: CGFloat(thickness))
        var ring = 0.0, ringCount = 0.0
        var interior = 0.0, interiorCount = 0.0
        var total = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let value = grid.data[y * width + x]
                total += value
                let point = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                if !rect.contains(point) { continue }
                if inner.contains(point) {
                    interior += value; interiorCount += 1
                } else if !edge.contains(point) {
                    // 只取框边 thickness 像素这一圈，不被更宽的带子稀释
                    ring += value; ringCount += 1
                }
            }
        }
        guard ringCount > 0, interiorCount > 0 else { return nil }
        return RingSignature(ring: ring / ringCount,
                             interior: interior / interiorCount,
                             mean: total / Double(width * height))
    }

    private struct Grid {
        var data: [Double]
        var width: Int
        var height: Int
    }

    /// 逐像素 RGB 平均绝对差，归一化到 0…1
    private static func diffGrid(_ a: CGImage, _ b: CGImage) -> Grid? {
        guard a.width == b.width, a.height == b.height else { return nil }
        guard let left = bytes(a), let right = bytes(b) else { return nil }
        let count = a.width * a.height
        var data = [Double](repeating: 0, count: count)
        var index = 0
        for pixel in 0..<count {
            let base = pixel * 4
            let diff = (abs(Double(left[base]) - Double(right[base]))
                        + abs(Double(left[base + 1]) - Double(right[base + 1]))
                        + abs(Double(left[base + 2]) - Double(right[base + 2]))) / 3.0
            data[index] = diff / 255.0
            index += 1
        }
        return Grid(data: data, width: a.width, height: a.height)
    }

    private static func bytes(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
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

    // MARK: - 合成用例

    private enum Variant {
        case base, box, movedBlock, exposureShift
    }

    private static func render(_ variant: Variant, width: Int = 400, height: Int = 240) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 翻成"左上角原点"，与后面按行扫描的坐标一致
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        let colors = [CGColor(red: 0.18, green: 0.20, blue: 0.24, alpha: 1),
                      CGColor(red: 0.42, green: 0.40, blue: 0.38, alpha: 1)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero,
                                       end: CGPoint(x: width, y: height), options: [])
        }

        switch variant {
        case .base:
            break
        case .box:
            let rect = CGRect(x: 40, y: 40, width: CGFloat(width - 80), height: CGFloat(height - 80))
            context.setStrokeColor(CGColor(red: 0.15, green: 0.52, blue: 0.95, alpha: 1))
            context.setLineWidth(2)
            context.stroke(rect)
        case .movedBlock:
            // 模拟终端刷日志：一块 60×60 区域整块变了，且不贴在框边上
            context.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.85, alpha: 0.35))
            context.fill(CGRect(x: 150, y: 90, width: 60, height: 60))
        case .exposureShift:
            context.setFillColor(CGColor(gray: 1, alpha: 0.03))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return context.makeImage()
    }

    /// 给整幅图加确定性抖动：模拟两次抓图之间背景的随机噪点
    private static func addNoise(_ image: CGImage, amplitude: Int, seed: UInt64) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let base = context.data else { return nil }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let rowBytes = context.bytesPerRow
        var state = seed
        for y in 0..<height {
            for x in 0..<width {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let delta = Int((state >> 33) % UInt64(amplitude * 2 + 1)) - amplitude
                for channel in 0..<3 {
                    let index = y * rowBytes + x * 4 + channel
                    pixels[index] = UInt8(max(0, min(255, Int(pixels[index]) + delta)))
                }
            }
        }
        return context.makeImage()
    }

    /// 返回 (用例名, 期望检出, 实测) —— 正例必须检出，负例必须不检
    static func syntheticCases() -> [(String, Bool, Bool, RingSignature)] {
        let rect = CGRect(x: 40, y: 40, width: 320, height: 160)
        var results: [(String, Bool, Bool, RingSignature)] = []
        guard let base = render(.base), let box = render(.box) else { return results }

        func add(_ name: String, _ frame: CGImage, expected: Bool) {
            guard let signature = ringSignature(with: frame, hidden: base, rect: rect) else { return }
            results.append((name, expected, signature.detected, signature))
        }
        add("框被拼进图", box, expected: true)
        if let noiseA = addNoise(base, amplitude: 8, seed: 7),
           let noiseB = addNoise(base, amplitude: 8, seed: 99) {
            guard let signature = ringSignature(with: noiseB, hidden: noiseA, rect: rect) else {
                return results
            }
            results.append(("背景噪声（±8 灰度级，两次独立）", false, signature.detected, signature))
        }
        if let moved = render(.movedBlock) { add("局部运动（60×60 块）", moved, expected: false) }
        if let shifted = render(.exposureShift) { add("整体曝光变化", shifted, expected: false) }
        return results
    }

    // MARK: - 入口

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var failures: [String] = []
        var lines: [String] = ["# 长截图范围框自检", ""]

        // 1. 合成用例：判定本身灵不灵
        lines.append("## 合成用例（不依赖屏幕）")
        for (name, expected, actual, signature) in syntheticCases() {
            let verdict = expected == actual ? "OK" : "MISMATCH"
            if expected != actual {
                failures.append("\(name)：期望 \(expected ? "检出" : "不检出")，实测 \(actual)")
            }
            lines.append(String(format: "- %@：环带 %.4f / 内部 %.4f / 全图 %.4f → %@（%@）",
                                name, signature.ring, signature.interior, signature.mean,
                                actual ? "检出" : "不检出", verdict))
        }
        guard failures.isEmpty else {
            lines.append("")
            lines.append("FAIL: " + failures.joined(separator: "；"))
            let report = lines.joined(separator: "\n")
            print(report)
            try? report.write(to: dir.appendingPathComponent("scroll-viewport.md"), atomically: true, encoding: .utf8)
            return 1
        }

        // 2. 真屏：抓选区 vs 隐藏框后抓选区
        lines.append("")
        lines.append("## 真屏")
        guard let screen = NSScreen.main else {
            print("FAIL: 没有可用屏幕")
            return 1
        }
        let appKitRegion = CGRect(x: (screen.frame.midX - 300).rounded(),
                                  y: (screen.frame.midY - 150).rounded(),
                                  width: 600, height: 300)
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? screen.frame.height)
        let quartzRegion = geometry.quartzRect(fromAppKit: appKitRegion)

        let viewport = ScrollCaptureViewport(region: appKitRegion)
        viewport.updateSize(pointSize: appKitRegion.size)
        viewport.orderFrontRegardless()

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
        let hidden1 = await ScrollCaptureSession.capture(region: quartzRegion)
        let hidden2 = await ScrollCaptureSession.capture(region: quartzRegion)

        if let a = withBorder?.0, let b = hidden1?.0, let c = hidden2?.0 {
            lines.append("- 抓选区像素：\(a.width)×\(a.height)")
            try? ImageEncoder.write(a, to: dir.appendingPathComponent("viewport-with-frame.png"), format: .png)
            try? ImageEncoder.write(b, to: dir.appendingPathComponent("viewport-without-frame.png"), format: .png)
            let full = CGRect(x: 0, y: 0, width: CGFloat(b.width), height: CGFloat(b.height))
            let noise = ringSignature(with: c, hidden: b, rect: full)
            let leak = ringSignature(with: a, hidden: b, rect: full)
            if let noise {
                lines.append(String(format: "- 背景噪声基线（两次无框）：环带 %.4f / 内部 %.4f", noise.ring, noise.interior))
            }
            if let leak {
                lines.append(String(format: "- 有框 / 无框：环带 %.4f / 内部 %.4f / 全图 %.4f",
                                    leak.ring, leak.interior, leak.mean))
                if leak.detected {
                    failures.append(String(format: "范围框被拼进抓图（环带 %.4f，内部 %.4f）", leak.ring, leak.interior))
                }
            } else {
                failures.append("抓图尺寸不一致")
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
}
