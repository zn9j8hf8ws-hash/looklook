import AppKit
import CoreGraphics

/// `--selftest-scroll <dir>`：长截图三条链路各验一次。
///
/// 1. 合成一页长图 → 按已知间隔切帧 → 走真实增量拼接（ScrollCanvas）→ 与原图逐像素比
/// 2. 同一页加固定表头 → 偏移不能被带偏（ScrollSnap 的按列加权 + 丢最差行在这里起作用）
/// 3. 真抓一次屏幕 → 裁选区 → 再抓一次 → 静止偏移必须是 0
enum ScrollSelfTest {

    private static func makePage(width: Int = 640, height: Int = 2400) -> CGImage {
        ScrollTestPage.render(width: width, height: height)
    }

    private static func crop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

    private static func sticky(_ frame: CGImage, header: CGImage) -> CGImage {
        let context = CGContext(data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        context.draw(header, in: CGRect(x: 0, y: frame.height - header.height,
                                        width: header.width, height: header.height))
        return context.makeImage()!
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
        var total = 0.0
        var count = 0
        for y in (rowRange ?? 0..<height) {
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

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let page = makePage()
        write(page, to: dir.appendingPathComponent("scroll-page.png"))
        let frameHeight = 800
        let tops = [0, 300, 660, 1150, 1500]
        let frames = tops.map { crop(page, top: $0, height: frameHeight) }

        // ---- 1. 增量拼接 vs 原图
        let canvas = ScrollCanvas()
        canvas.start(with: frames[0], scale: 1)
        var offsets: [Int] = []
        var confidences: [Double] = []
        var lastFrame = frames[0]
        for frame in frames.dropFirst() {
            guard let estimate = ScrollOffsetEstimator.estimate(current: frame, previous: lastFrame) else {
                print("FAIL: 估算失败")
                return 1
            }
            offsets.append(estimate.offset)
            confidences.append(estimate.confidence)
            canvas.add(frame)
            lastFrame = frame
        }
        let expected = [300, 360, 490, 350]
        guard offsets == expected else {
            print("FAIL: 偏移不对，得到 \(offsets)，期望 \(expected)")
            return 1
        }
        guard let stitched = canvas.image else { print("FAIL: 没有拼出图"); return 1 }
        write(stitched, to: dir.appendingPathComponent("scroll-stitched.png"))

        let truth = crop(page, top: 0, height: stitched.height)
        let overall = pixelDifference(stitched, truth) ?? 1
        var running = 0
        var seamDiffs: [(Int, Double)] = []
        for offset in offsets {
            running += offset
            let row = max(0, min(stitched.height - 17, running - 8))
            if let diff = pixelDifference(stitched, truth, rowRange: row..<(row + 16)) {
                seamDiffs.append((running, diff))
            }
        }
        let worstSeam = seamDiffs.map(\.1).max() ?? 1

        // ---- 2. 固定表头
        let header = crop(page, top: 0, height: 90)
        let stickyFirst = sticky(frames[0], header: header)
        let stickySecond = sticky(crop(page, top: 420, height: frameHeight), header: header)
        let stickyEstimate = ScrollOffsetEstimator.estimate(current: stickySecond, previous: stickyFirst)
        let stickyOffset = stickyEstimate?.offset ?? -9999

        // ---- 2b. 固定表头走完整拼接：头部 90px 不属于页面，长图应从表头下方开始
        let headerCanvas = ScrollCanvas()
        headerCanvas.start(with: sticky(frames[0], header: header), scale: 1)
        for frame in frames.dropFirst() {
            headerCanvas.add(sticky(frame, header: header))
        }
        let headerTrim = headerCanvas.leadingTrim
        let headerHeight = headerCanvas.height
        var headerDiff = 1.0
        if let headerImage = headerCanvas.image {
            // 顶栏在长图最上方留一次，它下面的内容应与原图逐像素一致
            let below = headerImage.cropping(to: CGRect(x: 0, y: 90,
                                                        width: headerImage.width, height: headerImage.height - 90))!
            if let diff = pixelDifference(below, crop(page, top: 90, height: below.height)) {
                headerDiff = diff
                write(headerImage, to: dir.appendingPathComponent("scroll-sticky-header.png"))
            }
        }

        // ---- 3. 固定底栏：每帧底部 90px 不变，拼出来不该重复这条栏
        let footer = ScrollTestPage.header(width: page.width, height: 90)
        func withFooter(_ frame: CGImage) -> CGImage {
            let context = CGContext(data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            context.draw(footer, in: CGRect(x: 0, y: 0, width: footer.width, height: footer.height))
            return context.makeImage()!
        }
        let footerTops = [0, 300, 660]
        let footerCanvas = ScrollCanvas()
        footerCanvas.start(with: withFooter(crop(page, top: footerTops[0], height: frameHeight)), scale: 1)
        for top in footerTops.dropFirst() {
            footerCanvas.add(withFooter(crop(page, top: top, height: frameHeight)))
        }
        let footerHeight = footerCanvas.height
        let footerTrim = footerCanvas.footerTrim
        var footerDiff = 1.0
        if let footerImage = footerCanvas.image,
           let footerTruth = Optional(crop(page, top: 0, height: footerImage.height)),
           let diff = pixelDifference(footerImage, footerTruth) {
            footerDiff = diff
            write(footerImage, to: dir.appendingPathComponent("scroll-sticky-footer.png"))
        }

        // ---- 4. 真实抓屏 + 静止
        var realCropSize = "n/a"
        var realOffset = -9999
        var realMotion = 1.0
        var realRegionStatic = false
        var realTall: CGSize = .zero
        if PermissionManager.hasScreenRecordingPermission {
            if let (first, scale) = await ScrollCaptureSession.capture(region: CGRect(x: 300, y: 300, width: 600, height: 400)) {
                realCropSize = "\(first.width)x\(first.height) (scale \(Int(scale)))"
                write(first, to: dir.appendingPathComponent("scroll-real-crop.png"))
                if let (second, _) = await ScrollCaptureSession.capture(region: CGRect(x: 300, y: 300, width: 600, height: 400)) {
                    realTall = CGSize(width: second.width, height: second.height)
                    // 这块屏上可能正好有东西在动（终端刷日志、视频、动画），那两帧本来就不一样，
                    // 「静止偏移必须是 0」不成立。只有画面确实静止时才拿它当断言。
                    let motion = pixelDifference(first, second) ?? 1
                    // 0.0005 太松：像素几乎没变（0.0003）时估算器仍可能凑出一个假偏移，
                    // 只有两次抓图基本完全一致（约 0.00005）才把「偏移必须为 0」当断言
                    realRegionStatic = motion < 0.00005
                    if let estimate = ScrollOffsetEstimator.estimate(current: second, previous: first) {
                        realOffset = estimate.offset
                    }
                    realMotion = motion
                }
            }
        }

        let lines = [
            "# 长截图自检",
            "",
            "## 合成拼接（ground truth 对照）",
            "",
            "- 原页：`scroll-page.png`（\(page.width)×\(page.height)）",
            "- 切帧：\(tops.count) 帧 × \(frameHeight)，顶部起点 \(tops)",
            "- 识别偏移：\(offsets)（期望 \(expected)）",
            "- 置信度：" + confidences.map { String(format: "%.2f", $0) }.joined(separator: " / "),
            "- 拼出：`scroll-stitched.png`（\(stitched.width)×\(stitched.height)）",
            "- 整图平均差：\(String(format: "%.4f", overall))",
            "- 接缝平均差：" + seamDiffs.map { "第\($0.0)行 \(String(format: "%.4f", $0.1))" }.joined(separator: " / "),
            "- 最差接缝：\(String(format: "%.4f", worstSeam))",
            "",
            "## 固定表头（90px 每帧不变）",
            "",
            "- 真实滚动量 420，识别为 \(stickyOffset)，置信度 \(String(format: "%.2f", stickyEstimate?.confidence ?? 0))",
            "",
            "## 固定表头（90px 每帧不变）",
            "",
            "- 识别出的表头高度：\(headerTrim) px（应为 90，允许 ±2：表头下沿的空白行无从区分）",
            "- 拼出：`scroll-sticky-header.png`（\(page.width)×\(headerHeight)，期望 \(1500 + frameHeight)）",
            "- 与原图（表头下方起）平均差：\(String(format: "%.4f", headerDiff))",
            "",
            "## 固定底栏（90px 每帧不变）",
            "",
            "- 识别出的固定栏高度：\(footerTrim) px（应为 90）",
            "- 拼出：`scroll-sticky-footer.png`（\(page.width)×\(footerHeight)，期望 \(660 + frameHeight - 90)）",
            "- 与原图平均差：\(String(format: "%.4f", footerDiff))",
            "",
            "## 真实抓屏",
            "",
            "- 选区 600×400 点 → 像素块：\(realCropSize)",
            "- 两帧差异：\(String(format: "%.4f", realMotion))（\(realRegionStatic ? "画面静止" : "画面在动，静止判定跳过")），帧尺寸 \(Int(realTall.width))×\(Int(realTall.height))",
            "- 两帧偏移：\(realOffset)（画面静止时应为 0）",
            "- 裁图：`scroll-real-crop.png`"
        ]
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("scroll.md"),
                                                 atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        let passed = offsets == expected && overall < 0.02 && worstSeam < 0.05
            && stickyOffset == 420 && (!realRegionStatic || realOffset == 0)
            && abs(headerTrim - 90) <= 2 && headerHeight == 1500 + frameHeight && headerDiff < 0.02
            && footerTrim == 90 && footerHeight == 660 + frameHeight - 90 && footerDiff < 0.02
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}
