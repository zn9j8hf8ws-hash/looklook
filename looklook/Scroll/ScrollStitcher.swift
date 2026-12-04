import AppKit
import CoreGraphics

/// 长截图拼接：灰度行匹配求「这一帧相对上一帧往上滚了多少像素」，然后把新露出来的部分接上去。
///
/// 只有纯几何计算，不碰屏幕、不碰窗口——这样才能用合成图做 ground truth 对比。
enum ScrollStitcher {

    /// 匹配用的灰度图（可以比真实帧小，`scale` 记录缩小倍数）
    struct GrayImage {
        let width: Int
        let height: Int
        /// 每行 width 个 UInt8，行优先
        let pixels: [UInt8]
        let scale: Int

        /// 第 y 行、第 x 列（越界返回 0，避免调用方到处判边界）
        func pixel(x: Int, y: Int) -> UInt8 {
            guard x >= 0, x < width, y >= 0, y < height else { return 0 }
            return pixels[y * width + x]
        }
    }

    /// 一帧的匹配结果
    struct Match: Equatable {
        /// 内容往上移动了多少真实像素；>0 表示向下滚动，<0 表示回滚
        let offset: Int
        /// 归一化差异，0 = 完全相同
        let score: Double
        /// 次优解与最优解的比，越接近 1 越可疑（重复纹理）
        let ambiguity: Double

        var isConfident: Bool { score < 0.06 && ambiguity > 1.4 }
    }

    /// 把 CGImage 转成灰度匹配图；宽度超过 `maxWidth` 就按整数倍缩小
    static func grayImage(from image: CGImage, maxWidth: Int = 720) -> GrayImage? {
        let scale = max(1, image.width / maxWidth)
        let width = image.width / scale
        let height = image.height / scale
        guard width > 8, height > 8 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        return GrayImage(width: width, height: height, pixels: pixels, scale: scale)
    }

    /// 找两帧之间「内容整体移动了多少」：重叠区域对齐得最好的那个偏移就是答案。
    ///
    /// 正数 = 内容往上走（用户往下滚），负数 = 回滚。粗搜 + 局部精修，避免每帧几千万次比较。
    static func match(previous: GrayImage, next: GrayImage) -> Match? {
        guard previous.width == next.width, previous.height == next.height else { return nil }
        let height = previous.height
        let minOverlap = max(24, height / 4)
        guard height - minOverlap > 0 else { return nil }

        var best = (offset: 0, score: Double.greatestFiniteMagnitude)
        var second = Double.greatestFiniteMagnitude

        func consider(_ offset: Int, _ score: Double) {
            if score < best.score {
                second = best.score
                best = (offset, score)
            } else if score < second {
                second = score
            }
        }

        // 粗搜：偏移每 2 像素、行每 3 行、列每 4 列取一次
        var offset = -(height - minOverlap)
        while offset <= height - minOverlap {
            consider(offset, overlapScore(previous: previous, next: next, offset: offset,
                                          rowStep: 3, columnStep: 4))
            offset += 2
        }
        guard best.score.isFinite else { return nil }

        // 精修：在最优点附近 ±2 像素、逐行逐列
        let coarse = best.offset
        for fine in (coarse - 2)...(coarse + 2) where fine != coarse {
            let score = overlapScore(previous: previous, next: next, offset: fine, rowStep: 1, columnStep: 2)
            if score < best.score {
                second = best.score
                best = (fine, score)
            } else if score < second {
                second = score
            }
        }

        // 差异为 0 时用极小数兜底，否则「完全相同」会把歧义判成绝对自信
        let epsilon = 1e-3
        let ambiguity = min(999, (second + epsilon) / (best.score + epsilon))
        return Match(offset: best.offset * previous.scale,
                     score: best.score,
                     ambiguity: ambiguity)
    }

    /// 给定偏移量，算重叠区域的平均绝对差（0...1）
    private static func overlapScore(previous: GrayImage, next: GrayImage, offset: Int,
                                     rowStep: Int, columnStep: Int) -> Double {
        let height = previous.height
        let width = previous.width
        let startPrevious = max(0, offset)
        let startNext = max(0, -offset)
        let overlap = height - abs(offset)
        guard overlap > 0 else { return .greatestFiniteMagnitude }

        var total = 0
        var count = 0
        var y = 0
        while y < overlap {
            var x = 0
            while x < width {
                let delta = Int(previous.pixel(x: x, y: startPrevious + y)) - Int(next.pixel(x: x, y: startNext + y))
                total += abs(delta)
                count += 1
                x += columnStep
            }
            y += rowStep
        }
        guard count > 0 else { return .greatestFiniteMagnitude }
        return Double(total) / Double(count) / 255.0
    }

    // MARK: - 拼接

    /// 把多帧按偏移拼成一张长图。
    ///
    /// - Parameters:
    ///   - frames: 按采集顺序
    ///   - offsets: 每一帧相对上一帧的偏移（第一帧忽略）
    ///   - maxHeight: 输出高度上限，超过就截断（避免一次性分配巨大位图）
    static func stitch(frames: [CGImage], offsets: [Int], maxHeight: Int = 20000) -> CGImage? {
        guard let first = frames.first, frames.count == offsets.count + 1 else { return nil }
        let width = first.width

        // 每帧在长图里的起点（相对第一帧顶部）
        var tops: [Int] = [0]
        var cursor = 0
        for offset in offsets {
            cursor += offset
            tops.append(cursor)
        }
        let lowest = tops.min() ?? 0
        // 允许向上滚（负偏移）时把整张图下移，保证都在正坐标里
        let shift = max(0, -lowest)
        let totalHeight = min(maxHeight, (tops.max() ?? 0) + shift + first.height)
        guard totalHeight > 0 else { return nil }

        guard let context = CGContext(data: nil, width: width, height: totalHeight,
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))

        for (index, frame) in frames.enumerated() {
            let top = tops[index] + shift
            // CGContext 原点在左下：长图第 top 行（顶部起算）对应 y = totalHeight - top - height
            let y = totalHeight - top - frame.height
            guard y + frame.height > 0, y < totalHeight else { continue }
            context.draw(frame, in: CGRect(x: 0, y: y, width: width, height: frame.height))
        }
        return context.makeImage()
    }
}
