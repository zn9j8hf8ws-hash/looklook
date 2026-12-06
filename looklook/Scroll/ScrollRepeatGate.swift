import AppKit
import CoreGraphics

/// 重复段门禁：追加之前，先看这一条新内容是不是在长图尾部已经出现过。
///
/// 只做一件事：把「即将追加的条带」和「已拼接内容里、与接缝隔开一段距离的区域」逐行比一遍。
/// 之所以不整帧比：周期性列表里每张卡片本来就长得一样，整帧相似度必然很高，那样会把正常内容全拦掉。
/// 之所以要求「隔开一段」：紧贴接缝的那几行本来就和上一帧重叠，属于正常重叠，不算重复。
enum ScrollRepeatGate {

    struct Verdict {
        var duplicated = false
        /// 命中区域里逐行一致的比例（0…1）
        var score: Double = 0
        /// 命中区域在尾部切片中的起始行
        var tailStart: Int = 0
        var rows: Int = 0
    }

    struct Slice {
        var bytes: [UInt8]
        var rows: Int
        var width: Int
    }

    static let previewWidth = 96
    /// 单行平均灰度差 ≤ 3（0…255）算这一行「一样」
    static let rowTolerance: Double = 6.0
    /// 逐行一致比例到这个数才判重复。
    /// 用真实素材量出来：文字页「真重复」0.857 / 「新内容」0.333；等距卡片页「真重复」0.889 / 「新内容」0.818。
    /// 也就是说 0.8 只能在文字页成立，卡片页无论取哪个阈值都分不开——所以这条门禁当前只做「疑似」信号，没接进主链路。
    static let duplicateThreshold: Double = 0.8

    /// 把图缩到 96 宽灰度，方便逐行比
    static func slice(of image: CGImage, width: Int = previewWidth) -> Slice? {
        guard image.width > 0, image.height > 0 else { return nil }
        let targetWidth = min(width, image.width)
        let rows = max(1, Int((Double(image.height) * Double(targetWidth) / Double(image.width)).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: rows, bitsPerComponent: 8,
                                      bytesPerRow: targetWidth, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: rows))
        guard let data = context.data else { return nil }
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                              count: targetWidth * rows))
        return Slice(bytes: bytes, rows: rows, width: targetWidth)
    }

    /// - Parameter minimumGap: 命中区域至少要和接缝隔开多少行（preview 尺度），防止把正常重叠当重复
    static func check(strip: Slice, tail: Slice, minimumGap: Int) -> Verdict {
        var verdict = Verdict()
        verdict.rows = strip.rows
        guard strip.rows >= 4, strip.width == tail.width,
              tail.rows >= strip.rows + max(0, minimumGap) else { return verdict }

        // 只比「有内容」的行。真实网页大面积留白，白行跟任何白行都一样，
        // 全算进去会给任何两段内容打出 0.9 以上的相似度——第一版就是这么误判的。
        var informative: [Bool] = []
        var spread: [Double] = []
        informative.reserveCapacity(strip.rows)
        spread.reserveCapacity(strip.rows)
        for row in 0..<strip.rows {
            let base = row * strip.width
            var low = 255, high = 0
            for x in 0..<strip.width {
                let value = Int(strip.bytes[base + x])
                if value < low { low = value }
                if value > high { high = value }
            }
            informative.append(high - low >= 20)
            spread.append(Double(high - low))
        }
        let informativeCount = informative.filter { $0 }.count
        // 有内容的行太少就下不了结论，按「不重复」放行，宁可漏拦也不误拦
        guard informativeCount >= max(4, strip.rows / 5) else { return verdict }

        var best = 0.0
        var bestStart = 0
        let limit = tail.rows - strip.rows - max(0, minimumGap)
        for start in 0...max(0, limit) {
            var matched = 0
            for row in 0..<strip.rows where informative[row] {
                let left = row * strip.width
                // 缩略图的行是四舍五入出来的，可能差半行；上下各让一行，避免把同一内容判成不同行
                var bestRow = Double.greatestFiniteMagnitude
                for delta in -2...2 {
                    let tailRow = start + row + delta
                    guard tailRow >= 0, tailRow < tail.rows else { continue }
                    let right = tailRow * tail.width
                    var total = 0
                    for x in 0..<strip.width {
                        total += abs(Int(strip.bytes[left + x]) - Int(tail.bytes[right + x]))
                    }
                    bestRow = min(bestRow, Double(total) / Double(strip.width))
                }
                if bestRow <= rowTolerance { matched += 1 }
            }
            let score = Double(matched) / Double(informativeCount)
            if score > best {
                best = score
                bestStart = start
            }
            if best >= 0.995 { break }
        }
        verdict.score = best
        verdict.tailStart = bestStart
        verdict.duplicated = best >= duplicateThreshold
        return verdict
    }
}
