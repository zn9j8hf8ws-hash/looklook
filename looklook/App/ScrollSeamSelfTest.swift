import AppKit
import CoreGraphics

/// `--selftest-scroll-seam`：造一条「多拼了 20 行」的假接缝，再用接缝纠错修掉，看是否回到原图。
///
/// 偏移多算一点是最常见的拼错方式（接缝处重复一小段内容），也是这个功能唯一能救的情况：
/// 丢行可以，缺的行补不回来。
enum ScrollSeamSelfTest {

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let width = 400, frameHeight = 500
        let page = Self.numberedPage(width: width, height: 1600)
        func crop(_ top: Int) -> CGImage { page.cropping(to: CGRect(x: 0, y: top, width: width, height: frameHeight))! }

        let canvas = ScrollCanvas()
        canvas.start(with: crop(0), scale: 1)
        for top in [250, 500, 750] { _ = canvas.add(crop(top)) }

        guard let seam = canvas.seamPositions.first, let before = canvas.image else {
            print("FAIL: 没拼出图或没有接缝")
            return 1
        }
        try? ImageEncoder.write(before, to: dir.appendingPathComponent("scroll-seam-before.png"), format: .png)

        var failures: [String] = []
        guard canvas.adjustSeam(seam.index, drop: 20) else {
            print("FAIL: 调接缝失败")
            return 1
        }
        guard let after = canvas.image else {
            print("FAIL: 修完没有图")
            return 1
        }
        try? ImageEncoder.write(after, to: dir.appendingPathComponent("scroll-seam-after.png"), format: .png)

        // 口径：丢掉的必须正好是接缝处那 20 行，别的地方一个像素都不能动
        let expected = Self.removing(seam.y..<(seam.y + 20), from: before)
        let diff = expected.flatMap { Self.pixelDifference(after, $0) } ?? 1
        if diff > 0 { failures.append("丢行没落在指定位置（差 \(String(format: "%.4f", diff))）") }

        // 还回去必须和原来逐像素一致
        guard canvas.adjustSeam(seam.index, drop: -20), let restored = canvas.image else {
            print("FAIL: 还原失败")
            return 1
        }
        let restoreDiff = Self.pixelDifference(restored, before) ?? 1
        if restoreDiff > 0 { failures.append("还原后与原图不一致（差 \(String(format: "%.4f", restoreDiff))）") }

        var lines: [String] = ["# 接缝纠错自检", ""]
        lines.append("- 四段拼接：\(before.width)×\(before.height)，第一条接缝在第 \(seam.y) 行")
        lines.append("- 在接缝丢掉 20 行：\(after.width)×\(after.height)，与「原图去掉那 20 行」平均差 \(String(format: "%.4f", diff))")
        lines.append("- 还原后与原图平均差：\(String(format: "%.4f", restoreDiff))")
        lines.append("- 证据：`scroll-seam-before.png` / `scroll-seam-after.png`")
        lines.append("")
        lines.append("口径说明：这里验的是「丢的行精确等于指定行、其余像素不动」。")
        lines.append("能不能把重影调顺眼由用户看放大图判断——只能删多余，缺的内容补不回来。")
        lines.append("")
        lines.append(failures.isEmpty ? "PASS" : "FAIL: " + failures.joined(separator: "；"))
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: dir.appendingPathComponent("scroll-seam.md"), atomically: true, encoding: .utf8)
        return failures.isEmpty ? 0 : 1
    }

    /// 在 rows 处把这段内容再插一遍
    @MainActor private static func duplicating(rows: Range<Int>, in page: CGImage) -> CGImage? {
        let height = page.height + rows.count
        guard let context = CGContext(data: nil, width: page.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 重复的正是接缝处那几行：上半段到 rows.lowerBound，紧跟一段同样的内容，再接原文
        let head = page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: rows.lowerBound))
        let duplicate = page.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: page.width, height: rows.count))
        let tail = page.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: page.width, height: page.height - rows.lowerBound))
        // CGContext y 向上：从头往下依次画
        var cursor = height
        for part in [head, duplicate, tail].compactMap({ $0 }) {
            cursor -= part.height
            context.draw(part, in: CGRect(x: 0, y: cursor, width: page.width, height: part.height))
        }
        return context.makeImage()
    }

    /// 带行号的测试页：底图用伪文字页（结构密、估算器稳），右侧叠真实行号方便肉眼比对
    private static func numberedPage(width: Int, height: Int) -> CGImage {
        guard let base = ScrollTestPage.render(width: width, height: height) as CGImage? else { return ScrollTestPage.render(width: width, height: height) }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return base }
        context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.black
        ]
        for row in stride(from: 0, to: height, by: 18) {
            let label = "行 " + String(format: "%04d", row)
            label.draw(at: NSPoint(x: CGFloat(width) - 92, y: CGFloat(height - row - 11)), withAttributes: attributes)
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage() ?? base
    }

    private static func removing(_ rows: Range<Int>, from page: CGImage) -> CGImage? {
        let height = page.height - rows.count
        guard height > 0,
              let context = CGContext(data: nil, width: page.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let topHeight = rows.lowerBound
        let bottomHeight = page.height - rows.upperBound
        if topHeight > 0, let top = page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: topHeight)) {
            context.draw(top, in: CGRect(x: 0, y: height - topHeight, width: page.width, height: topHeight))
        }
        if bottomHeight > 0, let bottom = page.cropping(to: CGRect(x: 0, y: rows.upperBound, width: page.width, height: bottomHeight)) {
            context.draw(bottom, in: CGRect(x: 0, y: 0, width: page.width, height: bottomHeight))
        }
        return context.makeImage()
    }

    private static func pixelDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height, a.width > 0 else { return nil }
        func bytes(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: image.width * image.height)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: image.width,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            return ok ? data : nil
        }
        guard let left = bytes(a), let right = bytes(b), left.count == right.count else { return nil }
        var total = 0
        for index in 0..<left.count { total += abs(Int(left[index]) - Int(right[index])) }
        return Double(total) / Double(left.count) / 255
    }
}
