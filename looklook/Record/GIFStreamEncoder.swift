import AVFoundation
import CoreGraphics
import Foundation

/// 原型：流式 GIF89a 编码器。
///
/// 与旧 `GIFExporter` 的唯一区别，也是决定上限的那个：**不在内存里攒整段帧**。
/// 每帧抽出来就地量化、LZW、追加写盘，写完即丢；时长只受磁盘与时间限制。
///
/// 画质：每帧独立 256 色调色板（popularity 量化），逐像素映射，不抖动。
/// 录屏以大面积纯色为主，这套策略接近无损；照片类会有色带。
/// 体积：与上一帧逐像素比较，只写变化矩形；完全相同的帧并入前一帧延时。
///
/// 默认走这里；`LookLookLegacyGIFEncoder` 设为 YES 可退回旧实现。
enum GIFStreamEncoder {

    struct Options {
        var fps: Double = 10
        var maxWidth: CGFloat = 720
        var loopCount: Int = 0
        static let `default` = Options()
    }

    struct Report {
        var sourceFrames = 0
        var writtenFrames = 0
        var mergedFrames = 0
        var bytes = 0
        var elapsed: Double = 0
    }

    enum EncodeError: LocalizedError {
        case emptyRange
        case openFailed
        case noFrames
        case destinationFailed

        var errorDescription: String? {
            switch self {
            case .emptyRange: return "导出区间为空。"
            case .openFailed: return "无法创建 GIF 文件。"
            case .noFrames: return "这段视频抽不到画面。"
            case .destinationFailed: return "GIF 写入失败。"
            }
        }
    }

    // MARK: - 入口

    static func encode(source: URL, start: TimeInterval, end: TimeInterval,
                       to destination: URL, options: Options = .default) async throws -> Report {
        guard end - start >= 0.1, options.fps > 0 else { throw EncodeError.emptyRange }
        let began = Date()

        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: options.maxWidth, height: 0)

        let first = CMTime(seconds: start, preferredTimescale: 600)
        guard let probe = try? await generator.image(at: first).image else { throw EncodeError.noFrames }
        let width = probe.width
        let height = probe.height
        guard width > 1, height > 1 else { throw EncodeError.noFrames }

        try? FileManager.default.removeItem(at: destination)
        let writer = try ByteWriter(url: destination)
        defer { writer.close() }

        let renderer = try FrameRenderer(width: width, height: height)
        // 全局表用首帧调色板；后续帧若颜色变化不大就沿用它（省掉每帧 768 字节的色表），
        // 变化明显才给该帧单独写局部表。
        renderer.draw(probe)
        let globalPalette = PaletteBuilder.build(renderer.pixels, width: width, height: height)
        writer.write(GIFWriter.header(width: width, height: height, loopCount: options.loopCount,
                                      palette: globalPalette))
        var previous: [UInt8]?

        let step = 1.0 / options.fps
        let delay = centiseconds(step)
        var pendingDelay = 0
        var report = Report()
        var time = start
        var reuse: CGImage? = probe
        var lastFrameOffset: Int?

        while time < end - 0.001 {
            let frameBegan = Date()
            let image: CGImage
            if let ready = reuse {
                image = ready
                reuse = nil
            } else {
                let at = CMTime(seconds: time, preferredTimescale: 600)
                guard let decoded = try? await generator.image(at: at).image else {
                    time += step
                    pendingDelay += delay
                    continue
                }
                image = decoded
            }
            report.sourceFrames += 1

            renderer.draw(image)
            let candidate = PaletteBuilder.build(renderer.pixels, width: width, height: height)
            let reuseGlobal = candidate.isClose(to: globalPalette)
            let palette = reuseGlobal ? globalPalette : candidate
            renderer.quantize(palette)

            let previousIndices = previous
            guard let patch = renderer.patch(against: previousIndices) else {
                pendingDelay += delay
                report.mergedFrames += 1
                time += step
                continue
            }

            let frameOffset = writer.count
            writer.write(GIFWriter.frame(indices: patch.payload,
                                         width: patch.width, height: patch.height,
                                         left: patch.minX, top: patch.minY,
                                         delay: delay + pendingDelay,
                                         palette: palette,
                                         useLocalTable: !reuseGlobal,
                                         transparent: previousIndices != nil))
            pendingDelay = 0
            previous = renderer.indices
            report.writtenFrames += 1
            lastFrameOffset = frameOffset

            let cost = Date().timeIntervalSince(frameBegan)
            if cost > 1.5 { print("  帧 \(report.sourceFrames) 耗时 \(String(format: "%.2f", cost))s") }
            time += step
        }

        // 结尾的静止段并进了最后一帧的延时：把这段补回去，否则总时长会短
        if pendingDelay > 0, let offset = lastFrameOffset {
            let total = delay + pendingDelay
            writer.patch(at: offset + 4, bytes: [UInt8(total & 0xFF), UInt8((total >> 8) & 0xFF)])
        }
        writer.write(Data([0x3B]))
        writer.flush()
        guard report.writtenFrames > 0 else { throw EncodeError.noFrames }

        report.bytes = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
        report.elapsed = Date().timeIntervalSince(began)
        return report
    }

    // MARK: - 小工具

    static func centiseconds(_ step: Double) -> Int {
        max(2, Int((step * 100).rounded()))
    }

}

// MARK: - 写盘

final class ByteWriter {
    private let handle: FileHandle
    private var buffer = Data()
    private(set) var count = 0

    init(url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = FileHandle(forWritingAtPath: url.path) else {
            throw GIFStreamEncoder.EncodeError.openFailed
        }
        self.handle = handle
        buffer.reserveCapacity(1 << 20)
    }

    func write(_ data: Data) {
        buffer.append(data)
        count += data.count
        if buffer.count >= 1 << 20 { flush() }
    }

    /// 回填已经写出的字节（用于修正最后一帧的延时）
    func patch(at offset: Int, bytes: [UInt8]) {
        flush()
        let end = try? handle.offset()
        try? handle.seek(toOffset: UInt64(offset))
        handle.write(Data(bytes))
        if let end { try? handle.seek(toOffset: end) } else { try? handle.seekToEnd() }
    }

    func flush() {
        guard !buffer.isEmpty else { return }
        handle.write(buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    func close() {
        flush()
        try? handle.close()
    }
}

// MARK: - 帧缓冲

final class FrameRenderer {
    let width: Int
    let height: Int
    private let buffer: UnsafeMutablePointer<UInt8>
    private var context: CGContext?
    private(set) var indices: [UInt8]
    let pixels: UnsafeMutableBufferPointer<UInt8>

    init(width: Int, height: Int) throws {
        self.width = width
        self.height = height
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height * 4)
        buffer.initialize(repeating: 0, count: width * height * 4)
        pixels = UnsafeMutableBufferPointer(start: buffer, count: width * height * 4)
        indices = [UInt8](repeating: 0, count: width * height)
        context = CGContext(data: buffer, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard context != nil else { throw GIFStreamEncoder.EncodeError.destinationFailed }
    }

    deinit {
        buffer.deallocate()
    }

    func draw(_ image: CGImage) {
        guard let context else { return }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    struct Patch {
        var minX: Int
        var minY: Int
        var width: Int
        var height: Int
        var payload: [UInt8]
    }

    /// 与上一帧比对，只保留变化矩形；矩形内没变的像素写成透明索引 0。
    /// 首帧返回整幅、无透明。
    func patch(against previous: [UInt8]?) -> Patch? {
        guard let previous, previous.count == indices.count else {
            return Patch(minX: 0, minY: 0, width: width, height: height, payload: indices)
        }
        var minX = width, minY = height, maxX = -1, maxY = -1
        indices.withUnsafeBufferPointer { cur in
            previous.withUnsafeBufferPointer { old in
                for y in 0..<height {
                    let row = y * width
                    for x in 0..<width where cur[row + x] != old[row + x] {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        maxY = y
                    }
                }
            }
        }
        guard maxX >= 0, maxY >= 0 else { return nil }
        let patchWidth = maxX - minX + 1
        let patchHeight = maxY - minY + 1
        var payload = [UInt8](repeating: 0, count: patchWidth * patchHeight)
        indices.withUnsafeBufferPointer { cur in
            previous.withUnsafeBufferPointer { old in
                payload.withUnsafeMutableBufferPointer { dst in
                    for y in 0..<patchHeight {
                        let srcRow = (minY + y) * width + minX
                        let dstRow = y * patchWidth
                        for x in 0..<patchWidth {
                            let current = cur[srcRow + x]
                            dst[dstRow + x] = current == old[srcRow + x] ? 0 : current
                        }
                    }
                }
            }
        }
        return Patch(minX: minX, minY: minY, width: patchWidth, height: patchHeight, payload: payload)
    }

    /// RGB → 调色板索引；映射表按 5 位色格预计算
    func quantize(_ palette: Palette) {
        let total = width * height
        let src = pixels
        indices.withUnsafeMutableBufferPointer { out in
            var i = 0
            var p = 0
            while i < total {
                let r = Int(src[p]) >> 3
                let g = Int(src[p + 1]) >> 3
                let b = Int(src[p + 2]) >> 3
                out[i] = palette.lut[(r << 10) | (g << 5) | b]
                i += 1
                p += 4
            }
        }
    }

    func crop(_ rect: (minX: Int, minY: Int, width: Int, height: Int)) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: rect.width * rect.height)
        indices.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<rect.height {
                    let srcRow = (rect.minY + y) * width + rect.minX
                    let dstRow = y * rect.width
                    for x in 0..<rect.width {
                        dst[dstRow + x] = src[srcRow + x]
                    }
                }
            }
        }
        return out
    }
}

// MARK: - 调色板

struct Palette {
    /// 最多 256 组 RGB
    var colors: [UInt8]
    /// 5 位色格 → 索引（32768 项）
    var lut: [UInt8]
    /// 实际用到的颜色数（决定 GIF 的色表大小与 LZW 起始码长）
    var count: Int = 1

    /// 两套调色板是否"看起来一样"：逐项比较，色差都小就复用全局表
    func isClose(to other: Palette) -> Bool {
        guard count == other.count else { return false }
        for i in 1..<min(count, 255) {
            let dr = Int(colors[i * 3]) - Int(other.colors[i * 3])
            let dg = Int(colors[i * 3 + 1]) - Int(other.colors[i * 3 + 1])
            let db = Int(colors[i * 3 + 2]) - Int(other.colors[i * 3 + 2])
            if abs(dr) + abs(dg) + abs(db) > 24 { return false }
        }
        return true
    }

    /// 色表要写成 2 的幂，GIF 只认这个
    var tableBits: Int { max(1, min(8, Int(ceil(log2(Double(max(2, count))))))) }
    var tableSize: Int { 1 << tableBits }
}

enum PaletteBuilder {

    /// 中位切分：按像素权重把颜色空间切成 256 个盒子，取每盒加权均值。
    /// 比"取出现次数最多的 256 个色格"更适合渐变画面。
    static func build(_ pixels: UnsafeMutableBufferPointer<UInt8>, width: Int, height: Int) -> Palette {
        var counts = [Int32](repeating: 0, count: 32768)
        var sumR = [Int32](repeating: 0, count: 32768)
        var sumG = [Int32](repeating: 0, count: 32768)
        var sumB = [Int32](repeating: 0, count: 32768)
        var touched: [Int32] = []
        touched.reserveCapacity(8192)

        var p = 0
        let total = width * height
        for _ in 0..<total {
            let r = Int(pixels[p]) >> 3
            let g = Int(pixels[p + 1]) >> 3
            let b = Int(pixels[p + 2]) >> 3
            let key = (r << 10) | (g << 5) | b
            if counts[key] == 0 { touched.append(Int32(key)) }
            counts[key] += 1
            sumR[key] += Int32(pixels[p])
            sumG[key] += Int32(pixels[p + 1])
            sumB[key] += Int32(pixels[p + 2])
            p += 4
        }
        if touched.isEmpty { return Palette(colors: [UInt8](repeating: 0, count: 768),
                                            lut: [UInt8](repeating: 0, count: 32768), count: 1) }

        // 每个色格的实际均值，切分和取色都用它
        var meanR = [UInt8](repeating: 0, count: 32768)
        var meanG = [UInt8](repeating: 0, count: 32768)
        var meanB = [UInt8](repeating: 0, count: 32768)
        for key32 in touched {
            let key = Int(key32)
            let n = max(1, counts[key])
            meanR[key] = UInt8(min(255, sumR[key] / n))
            meanG[key] = UInt8(min(255, sumG[key] / n))
            meanB[key] = UInt8(min(255, sumB[key] / n))
        }

        struct Box {
            var members: [Int32]
            var count: Int
            var rMin: Int, rMax: Int
            var gMin: Int, gMax: Int
            var bMin: Int, bMax: Int
        }

        func makeBox(_ members: [Int32]) -> Box {
            var box = Box(members: members, count: 0, rMin: 255, rMax: 0, gMin: 255, gMax: 0, bMin: 255, bMax: 0)
            for key32 in members {
                let key = Int(key32)
                box.count += Int(counts[key])
                let r = Int(meanR[key]), g = Int(meanG[key]), b = Int(meanB[key])
                box.rMin = min(box.rMin, r); box.rMax = max(box.rMax, r)
                box.gMin = min(box.gMin, g); box.gMax = max(box.gMax, g)
                box.bMin = min(box.bMin, b); box.bMax = max(box.bMax, b)
            }
            return box
        }

        var boxes = [makeBox(touched)]
        while boxes.count < 255 {
            // 选"可切且权重最大"的盒子
            var target = -1
            var bestCount = 0
            for (i, box) in boxes.enumerated() where box.members.count > 1 {
                let range = max(box.rMax - box.rMin, max(box.gMax - box.gMin, box.bMax - box.bMin))
                if range == 0 { continue }
                if box.count > bestCount {
                    bestCount = box.count
                    target = i
                }
            }
            guard target >= 0 else { break }
            var box = boxes[target]
            let rRange = box.rMax - box.rMin
            let gRange = box.gMax - box.gMin
            let bRange = box.bMax - box.bMin
            let axis = rRange >= gRange && rRange >= bRange ? 0 : (gRange >= bRange ? 1 : 2)
            box.members.sort { lhs, rhs in
                let l = Int(lhs), r = Int(rhs)
                switch axis {
                case 0: return meanR[l] < meanR[r]
                case 1: return meanG[l] < meanG[r]
                default: return meanB[l] < meanB[r]
                }
            }
            var half = box.count / 2
            var cut = 0
            var accumulated = 0
            for (i, key32) in box.members.enumerated() {
                accumulated += Int(counts[Int(key32)])
                cut = i + 1
                if accumulated >= half { break }
            }
            cut = min(max(1, cut), box.members.count - 1)
            half = 0
            let left = Array(box.members[0..<cut])
            let right = Array(box.members[cut...])
            boxes[target] = makeBox(left)
            boxes.append(makeBox(right))
        }

        // 索引 0 留给透明，真实颜色从 1 开始
        var colors = [UInt8](repeating: 0, count: 768)
        var colorCount = 0
        for box in boxes {
            var r = 0, g = 0, b = 0, n = 0
            for key32 in box.members {
                let key = Int(key32)
                let c = Int(counts[key])
                r += Int(meanR[key]) * c
                g += Int(meanG[key]) * c
                b += Int(meanB[key]) * c
                n += c
            }
            if n == 0 { continue }
            colors[(colorCount + 1) * 3] = UInt8(min(255, r / n))
            colors[(colorCount + 1) * 3 + 1] = UInt8(min(255, g / n))
            colors[(colorCount + 1) * 3 + 2] = UInt8(min(255, b / n))
            colorCount += 1
        }

        var lut = [UInt8](repeating: 0, count: 32768)
        for key32 in touched {
            let key = Int(key32)
            let br = Int(meanR[key]), bg = Int(meanG[key]), bb = Int(meanB[key])
            var best = 0
            var bestDistance = Int.max
            for i in 0..<colorCount {
                let dr = Int(colors[(i + 1) * 3]) - br
                let dg = Int(colors[(i + 1) * 3 + 1]) - bg
                let db = Int(colors[(i + 1) * 3 + 2]) - bb
                let d = dr * dr + dg * dg + db * db
                if d < bestDistance {
                    bestDistance = d
                    best = i
                    if d == 0 { break }
                }
            }
            lut[key] = UInt8(best + 1)
        }
        return Palette(colors: colors, lut: lut, count: max(1, colorCount + 1))
    }
}

// MARK: - GIF 结构 + LZW

enum GIFWriter {

    static func header(width: Int, height: Int, loopCount: Int, palette: Palette) -> Data {
        var data = Data()
        data.append(contentsOf: Array("GIF89a".utf8))
        data.append(contentsOf: le16(width))
        data.append(contentsOf: le16(height))
        let bits = max(2, palette.tableBits)
        data.append(contentsOf: [UInt8(0xF0 | (bits - 1)), 0x00, 0x00]) // 有全局色表，大小随颜色数
        data.append(contentsOf: palette.colors[0..<(1 << bits) * 3])
        data.append(contentsOf: [0x21, 0xFF, 0x0B])
        data.append(contentsOf: Array("NETSCAPE2.0".utf8))
        data.append(contentsOf: [0x03, 0x01])
        data.append(contentsOf: le16(loopCount))
        data.append(0x00)
        return data
    }

    static func frame(indices: [UInt8], width: Int, height: Int,
                      left: Int, top: Int, delay: Int,
                      palette: Palette, useLocalTable: Bool,
                      transparent: Bool) -> Data {
        var data = Data()
        // 图形控制扩展：处置方式 1（保留上一帧）；透明索引 0 表示"这块没变"
        data.append(contentsOf: [0x21, 0xF9, 0x04, transparent ? 0x05 : 0x04])
        data.append(contentsOf: le16(delay))
        data.append(contentsOf: [0x00, 0x00])
        // 图像描述符
        data.append(0x2C)
        data.append(contentsOf: le16(left))
        data.append(contentsOf: le16(top))
        data.append(contentsOf: le16(width))
        data.append(contentsOf: le16(height))
        let bits = max(2, palette.tableBits)
        if useLocalTable {
            data.append(UInt8(0x80 | (bits - 1))) // 局部色表，大小按实际颜色数
            data.append(contentsOf: palette.colors[0..<(1 << bits) * 3])
        } else {
            data.append(0x00) // 沿用全局色表
        }
        data.append(UInt8(bits))
        data.append(lzw(indices, minCodeSize: bits))
        data.append(0x00)
        return data
    }

    static func le16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    static func lzw(_ indices: [UInt8], minCodeSize: Int) -> Data {
        var out = Data()
        var block = [UInt8]()
        block.reserveCapacity(255)
        var bitBuffer: UInt32 = 0
        var bitCount = 0
        let clearCode = 1 << minCodeSize
        let endCode = clearCode + 1
        var codeSize = minCodeSize + 1
        var nextCode = endCode + 1

        let tableSize = 5021
        var keys = [Int32](repeating: -1, count: tableSize)
        var codes = [Int32](repeating: 0, count: tableSize)

        func flushBlock() {
            guard !block.isEmpty else { return }
            out.append(UInt8(block.count))
            out.append(contentsOf: block)
            block.removeAll(keepingCapacity: true)
        }

        func emit(_ code: Int) {
            bitBuffer |= UInt32(code) << UInt32(bitCount)
            bitCount += codeSize
            while bitCount >= 8 {
                block.append(UInt8(bitBuffer & 0xFF))
                bitBuffer >>= 8
                bitCount -= 8
                if block.count == 255 { flushBlock() }
            }
        }

        func slot(for key: Int32) -> Int {
            var hash = Int((Int64(key) &* 2_654_435_761) % Int64(tableSize))
            while keys[hash] != -1 && keys[hash] != key {
                hash += 1
                if hash == tableSize { hash = 0 }
            }
            return hash
        }

        func resetTable() {
            for i in 0..<tableSize { keys[i] = -1 }
            nextCode = endCode + 1
            codeSize = minCodeSize + 1
        }

        emit(clearCode)
        guard let firstByte = indices.first else {
            emit(endCode)
            if bitCount > 0 { block.append(UInt8(bitBuffer & 0xFF)) }
            flushBlock()
            return out
        }

        var prefix = Int(firstByte)
        for i in 1..<indices.count {
            let c = Int(indices[i])
            let key = Int32(prefix << 8 | c)
            let index = slot(for: key)
            if keys[index] == key {
                prefix = Int(codes[index])
                continue
            }
            emit(prefix)
            if nextCode < 4096 {
                keys[index] = key
                codes[index] = Int32(nextCode)
                nextCode += 1
                if nextCode > (1 << codeSize) && codeSize < 12 { codeSize += 1 }
            } else {
                emit(clearCode)
                resetTable()
            }
            prefix = c
        }
        emit(prefix)
        emit(endCode)
        if bitCount > 0 {
            block.append(UInt8(bitBuffer & 0xFF))
            if block.count == 255 { flushBlock() }
        }
        flushBlock()
        return out
    }
}
