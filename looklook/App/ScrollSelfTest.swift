import AppKit
import CoreGraphics

/// `--selftest-scroll <dir>`：长截图的两条关键链路各验一次。
///
/// 1. 合成一页长图 → 按已知间隔切帧 → 拼接 → 与原图逐像素对比（有 ground truth）。
/// 2. 真抓一次屏幕 → 裁出选区 → 再抓一次 → 偏移必须是 0（静止画面）。
enum ScrollSelfTest {

    // MARK: - 合成素材

    private static func makePage(width: Int = 640, height: Int = 2400) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 横纹：每 36 行一条，深浅轮换
        for row in stride(from: 0, to: height, by: 36) {
            let shade = CGFloat((row / 36) % 6) / 8.0
            context.setFillColor(NSColor(white: shade, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: height - row - 5, width: width, height: 5))
        }
        // 文字块：模拟段落，长度不一，避免等距重复
        for block in stride(from: 40, to: height, by: 90) {
            context.setFillColor(NSColor(white: Double((block / 90) % 4) / 7.0, alpha: 1).cgColor)
            let width2 = 120 + (block * 7) % 320
            context.fill(CGRect(x: 24, y: height - block - 26, width: width2, height: 22))
        }
        return context.makeImage()!
    }

    private static func crop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

    private static func pixelDifference(_ a: CGImage, _ b: CGImage, rowRange: Range<Int>? = nil) -> Double? {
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
        let rows = rowRange ?? 0..<height
        var total = 0.0
        var count = 0
        for y in rows {
            for x in 0..<width {
                let index = (y * width + x) * 4
                total += abs(Double(left[index]) - Double(right[index]))
                count += 1
            }
        }
        return count > 0 ? total / Double(count) / 255.0 : nil
    }

    private static func write(_ image: CGImage, to url: URL) {
        if let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }

    // MARK: - 主流程

    @MainActor static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // ---- 1. 合成拼接
        let page = makePage()
        let frameHeight = 800
        let tops = [0, 300, 660, 1150, 1500]
        let frames = tops.map { crop(page, top: $0, height: frameHeight) }
        write(page, to: dir.appendingPathComponent("scroll-page.png"))

        var offsets: [Int] = []
        var scores: [Double] = []
        var ambiguities: [Double] = []
        var previous = ScrollStitcher.grayImage(from: frames[0])
        for frame in frames.dropFirst() {
            guard let last = previous, let gray = ScrollStitcher.grayImage(from: frame),
                  let match = ScrollStitcher.match(previous: last, next: gray) else {
                print("FAIL: 匹配失败")
                return 1
            }
            offsets.append(match.offset)
            scores.append(match.score)
            ambiguities.append(match.ambiguity)
            previous = gray
        }
        let expected = [300, 360, 490, 350]
        guard offsets == expected else {
            print("FAIL: 偏移不对，得到 \(offsets)，期望 \(expected)")
            return 1
        }

        guard let stitched = ScrollStitcher.stitch(frames: frames, offsets: offsets) else {
            print("FAIL: 拼接失败")
            return 1
        }
        write(stitched, to: dir.appendingPathComponent("scroll-stitched.png"))

        let truth = crop(page, top: 0, height: stitched.height)
        let overall = pixelDifference(stitched, truth) ?? 1

        // 接缝处单独看：每段接缝上下各 8 行
        var seams: [(Int, Double)] = []
        var running = 0
        for offset in offsets {
            running += offset
            let seamRow = max(0, min(stitched.height - 17, running - 8))
            if let diff = pixelDifference(stitched, truth, rowRange: seamRow..<(seamRow + 16)) {
                seams.append((running, diff))
            }
        }
        let worstSeam = seams.map(\.1).max() ?? 1

        // ---- 2. 真实抓屏 + 裁剪 + 静止偏移
        var realCropSize = "n/a"
        var realOffset = -9999
        if PermissionManager.hasScreenRecordingPermission {
            let box = RealCaptureBox()
            Task {
                box.result = try? await ScreenCapturer.captureAllDisplays(includeCursor: false)
            }
            let deadline = Date().addingTimeInterval(10)
            while box.result == nil, Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            if let result = box.result {
                let region = CGRect(x: 300, y: 300, width: 600, height: 400)
                if let first = ScrollCaptureSession.crop(region: region, from: result),
                   let firstGray = ScrollStitcher.grayImage(from: first) {
                    realCropSize = "\(first.width)x\(first.height)"
                    box.second = nil
                    Task { box.second = try? await ScreenCapturer.captureAllDisplays(includeCursor: false) }
                    let deadline2 = Date().addingTimeInterval(10)
                    while box.second == nil, Date() < deadline2 {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    }
                    if let second = box.second,
                       let cropped = ScrollCaptureSession.crop(region: region, from: second),
                       let gray = ScrollStitcher.grayImage(from: cropped),
                       let match = ScrollStitcher.match(previous: firstGray, next: gray) {
                        realOffset = match.offset
                    }
                    write(first, to: dir.appendingPathComponent("scroll-real-crop.png"))
                }
            }
        }

        // ---- 3. 报告
        let lines = [
            "# 长截图自检",
            "",
            "## 合成拼接（有 ground truth）",
            "",
            "- 原页：`scroll-page.png`（\(page.width)×\(page.height)）",
            "- 切帧：\(tops.count) 帧，每帧高 \(frameHeight)，顶部起点 \(tops)",
            "- 识别偏移：\(offsets)（期望 \(expected)）",
            "- 匹配分数：" + scores.map { String(format: "%.4f", $0) }.joined(separator: " / "),
            "- 歧义比：" + ambiguities.map { String(format: "%.1f", $0) }.joined(separator: " / "),
            "- 拼出：`scroll-stitched.png`（\(stitched.width)×\(stitched.height)）",
            "- 整图平均差：\(String(format: "%.4f", overall))（0 = 完全一致）",
            "- 接缝平均差：" + seams.map { "第\($0.0)行 \(String(format: "%.4f", $0.1))" }.joined(separator: " / "),
            "- 最差接缝：\(String(format: "%.4f", worstSeam))",
            "",
            "## 真实抓屏",
            "",
            "- 选区 600×400 点，裁出的像素块：\(realCropSize)（Retina 应为 1200×800）",
            "- 静止画面两次抓图的偏移：\(realOffset)（应为 0）",
            "- 裁图：`scroll-real-crop.png`"
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("scroll.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        let passed = offsets == expected && overall < 0.02 && worstSeam < 0.05 && realOffset == 0
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }

    private final class RealCaptureBox {
        var result: CaptureResult?
        var second: CaptureResult?
    }
}
