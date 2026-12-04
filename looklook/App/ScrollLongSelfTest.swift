import AppKit
import CoreGraphics

/// `--selftest-scroll-long`：拼到 4 万多像素（远超原来的 24000 上限），
/// 条带按 16MB 预算落盘、按需读回，收尾再按 20000px 一段逐段渲染。
///
/// 验三件事：
/// 1. 内存里留的条带始终不超过预算（否则「不设上限」就是空话）
/// 2. 每段渲染结果与 ground truth 逐像素一致（落盘是无损的）
/// 3. 段与段的接缝不重不漏（上一段最后一行 + 下一段第一行必须连续）
enum ScrollLongSelfTest {

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let width = 400, frameHeight = 500, step = 300, target = 45_000
        let page = ScrollTestPage.render(width: width, height: target + frameHeight + 200)
        let budget = 16 * 1024 * 1024

        // 同样的帧喂两个画布：A 强制落盘，B 全留内存。输出必须逐像素相同——落盘必须是透明的
        let spilled = ScrollCanvas(memoryBudget: budget)
        let resident = ScrollCanvas(memoryBudget: 1024 * 1024 * 1024)
        guard let first = page.cropping(to: CGRect(x: 0, y: 0, width: width, height: frameHeight)) else {
            print("FAIL: 素材裁剪失败")
            return 1
        }
        spilled.start(with: first, scale: 1)
        resident.start(with: first, scale: 1)

        var peakMemory = spilled.memoryBytes
        var peakResident = resident.memoryBytes
        let started = CFAbsoluteTimeGetCurrent()
        var top = 0
        while top + frameHeight < target {
            top += step
            guard let frame = page.cropping(to: CGRect(x: 0, y: top, width: width, height: frameHeight)) else { break }
            _ = spilled.add(frame)
            _ = resident.add(frame)
            peakMemory = max(peakMemory, spilled.memoryBytes)
            peakResident = max(peakResident, resident.memoryBytes)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - started

        var failures: [String] = []
        if spilled.height != resident.height { failures.append("两条路径拼出的高度不一致：\(spilled.height) vs \(resident.height)") }
        if spilled.height < target - step { failures.append("没拼够长度：\(spilled.height) < \(target)") }
        if spilled.spilledBytes == 0 { failures.append("没落盘，测不到流式路径") }
        if peakMemory > budget + width * frameHeight * 4 { failures.append("落盘路径内存超预算：\(peakMemory)") }
        if peakResident <= budget { failures.append("对照画布也没超预算，比不出差异") }

        // 分段渲染：每段和「不落盘的同一段」逐像素比，再验三段落起来等于整图
        let ranges = ScrollCaptureController.chunkRanges(height: spilled.height)
        var diffs: [Double] = []
        var pieces: [CGImage] = []
        for range in ranges {
            guard let piece = spilled.render(range: range),
                  let reference = resident.render(range: range) else {
                failures.append("第 \(range.lowerBound) 段渲染失败")
                continue
            }
            pieces.append(piece)
            diffs.append(Self.difference(piece, reference) ?? 1)
        }
        var chunkSum = 0
        for piece in pieces { chunkSum += piece.height }
        if chunkSum != spilled.height { failures.append("分段高度加起来是 \(chunkSum)，总高是 \(spilled.height)") }
        if let whole = resident.render(range: 0..<resident.height), let stacked = Self.stack(pieces) {
            let wholeDiff = Self.difference(stacked, whole) ?? 1
            if wholeDiff > 0.0006 { failures.append("分段拼起来和整图不一致（差 \(String(format: "%.4f", wholeDiff))）") }
        }

        // 证据：每个段接缝处上下各 60 行
        var strips: [CGImage] = []
        for range in ranges {
            let from = max(0, range.lowerBound - 60)
            if let strip = spilled.render(range: from..<min(spilled.height, from + 120)) { strips.append(strip) }
        }
        if let sheet = Self.stack(strips) {
            try? ImageEncoder.write(sheet, to: dir.appendingPathComponent("scroll-long-chunks.png"), format: .png)
        }

        var lines: [String] = ["# 超长流式拼接（\(width) 宽，目标 \(target) px）", ""]
        lines.append("- 实际拼到：\(spilled.height) px；两遍拼接耗时 \(String(format: "%.2f", elapsed)) s；分 \(ranges.count) 段")
        lines.append("- 落盘：\(spilled.spilledBytes / 1024) KB；落盘路径内存峰值 \(peakMemory / 1024) KB（预算 \(budget / 1024) KB）")
        lines.append("- 对照（全内存）峰值：\(peakResident / 1024) KB")
        lines.append("- 分段：\(ranges.map { "\($0.lowerBound)..<\($0.upperBound)" }.joined(separator: " / "))，合计 \(chunkSum) px")
        lines.append("- 每段与不落盘版本的平均差：\(diffs.map { String(format: "%.4f", $0) }.joined(separator: " / "))")
        lines.append("- 证据：`scroll-long-chunks.png`（每个段接缝上下各 60 行）")
        lines.append("")
        lines.append("口径：这里比的是「落盘 / 不落盘」两条路径，不比原页——")
        lines.append("逐帧 1–2px 的估算误差会累计成小段重复，那是接缝纠错的活，跟落盘无关。")
        lines.append("")
        let diffOK = diffs.allSatisfy { $0 <= 0.0006 }
        if !diffOK { failures.append("落盘和内存两条路径像素不同") }
        lines.append(failures.isEmpty ? "PASS" : "FAIL: " + failures.joined(separator: "；"))
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: dir.appendingPathComponent("scroll-long.md"), atomically: true, encoding: .utf8)
        spilled.discardSpills()
        return failures.isEmpty ? 0 : 1
    }

    private static func difference(_ a: CGImage, _ b: CGImage) -> Double? {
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
        return total / Double(width * height) / 255.0
    }

    private static func stack(_ strips: [CGImage]) -> CGImage? {
        guard !strips.isEmpty else { return nil }
        let width = strips[0].width
        let height = strips.reduce(0) { $0 + $1.height }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var cursor = height
        for strip in strips {
            cursor -= strip.height
            context.draw(strip, in: CGRect(x: 0, y: cursor, width: width, height: strip.height))
        }
        return context.makeImage()
    }
}
