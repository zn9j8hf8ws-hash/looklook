import AppKit
import CoreGraphics
import Vision

/// 滚动位移估算。
///
/// **移植自 ScrollSnap（https://github.com/brkgng/ScrollSnap，MIT License，Copyright (c) 2025 Berker Gungor）**
/// 的 `VisionOffsetEstimator` / `PixelOverlap`，按本项目的调用方式改写：
/// - 输入输出换成 CGImage / Int 偏移，不再走 NSImage 与 CGPoint
/// - 去掉与 UI 相关的 confidence 语义，改成我们的 0…1 置信度
///
/// 比「自己写一遍全局重叠对齐」强的地方（都是实测踩出来的）：
/// 1. 三列分别算误差并加权：只有一列有内容（比如侧边栏）时不会误判
/// 2. 丢掉误差最差的三分之一行：固定表头/固定底栏不会把偏移带偏
/// 3. Vision 先给一个提议，再用像素逐列复核：亚像素滚动的抗锯齿差异能容忍
/// 4. 多个相邻偏移都成立时要求它们互相印证，避免重复纹理蒙混
enum ScrollOffsetEstimator {

    struct Estimate {
        /// 正数 = 内容往上走（用户往下滚）
        let offset: Int
        /// 0…1
        let confidence: Double

        var isConfident: Bool { confidence >= 0.5 }
    }

    static func estimate(current: CGImage, previous: CGImage) -> Estimate? {
        guard current.width == previous.width, current.height == previous.height else { return nil }
        guard let overlap = PixelOverlap(current, previous) else { return nil }
        if overlap.current == overlap.previous {
            return Estimate(offset: 0, confidence: 1)
        }

        // Vision 的提议只用来扩展候选集合，最终仍由像素误差拍板
        var proposed: Int?
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: previous)
        try? VNImageRequestHandler(cgImage: current, options: [:]).perform([request])
        if let observation = request.results?.first as? VNImageTranslationAlignmentObservation {
            let translation = observation.alignmentTransform
            if abs(translation.tx) <= 3, abs(translation.ty) <= CGFloat(overlap.maximumOffset) {
                let offset = Int(translation.ty.rounded())
                let errors = overlap.columnErrors(at: offset).filter(\.isFinite)
                if !errors.isEmpty, errors.allSatisfy({ $0 <= 0.05 }) {
                    proposed = offset
                }
            }
        }

        // 先用行摘要粗筛候选，再逐像素复核
        let coarse = (-overlap.maximumOffset...overlap.maximumOffset)
            .map { (offset: $0, errors: overlap.columnErrors(at: $0, coarse: true)) }
        var candidates: Set<Int> = []
        for column in 0..<3 {
            for candidate in coarse.sorted(by: { $0.errors[column] < $1.errors[column] }).prefix(3) {
                candidates.formUnion((candidate.offset - 2)...(candidate.offset + 2))
            }
        }
        if let proposed { candidates.formUnion((proposed - 2)...(proposed + 2)) }
        let checked = candidates.filter { abs($0) <= overlap.maximumOffset }
            .map { (offset: $0, errors: overlap.columnErrors(at: $0)) }
        let minima = (0..<3).map { column in checked.map { $0.errors[column] }.min() ?? .infinity }

        // 亚像素滚动会让同一列的抗锯齿灰度差几个色阶，容忍到 6
        let maximumPixelError = 6.0
        let weights = overlap.columnWeights
        // 只要求 1/4 权重：真实页面里常常只有中间一列在滚，左右是固定侧栏。
        // 原来的 1/2 会让这种页面永远被判成「没滚动」——长截图在真机上「滚了没反应」就是这个。
        let requiredWeight = max(1, weights.reduce(0, +) / 4)
        let reliable = (0..<3).filter { weights[$0] > 0 && minima[$0] <= maximumPixelError }
        guard reliable.reduce(0, { $0 + weights[$1] }) > requiredWeight else { return nil }

        let agreeing = checked.compactMap { candidate -> (offset: Int, error: Double, weight: Int)? in
            let columns = reliable.filter { column in
                candidate.errors[column] <= maximumPixelError && checked.contains { neighbour in
                    abs(neighbour.offset - candidate.offset) <= 1 && neighbour.errors[column] <= minima[column] + 0.5
                }
            }
            let weight = columns.reduce(0) { $0 + weights[$1] }
            guard weight > requiredWeight else { return nil }
            let error = columns.reduce(0.0) { $0 + candidate.errors[$1] * Double(weights[$1]) } / Double(weight)
            return (candidate.offset, error, weight)
        }
        // 误差打平时选位移大的那个：画面既然已经确认有变化（整帧相同在上面就短路了），
        // 「偏移 0」只是固定区域给出的假解
        guard let best = agreeing.min(by: { lhs, rhs in
            abs(lhs.error - rhs.error) <= 0.5
                ? abs(lhs.offset) > abs(rhs.offset)
                : lhs.error < rhs.error
        }) else { return nil }

        // 置信度：可靠列占比越大越可信；误差 0 → 1，误差 6 → 约 0.5
        let reliableWeight = Double(reliable.reduce(0) { $0 + weights[$1] })
        let totalWeight = max(1, Double(weights.reduce(0, +)))
        let errorScore = max(0, 1 - best.error / maximumPixelError)
        // 1/3 权重的一列也应有 ~0.66：门槛是 0.5，乘 1.4 时单列只有 0.46，会被自己判成低置信
        let confidence = min(1, max(0, reliableWeight / totalWeight) * (0.5 + 0.5 * errorScore) * 2.0)
        return Estimate(offset: best.offset, confidence: confidence)
    }
}

/// 灰度缩略采样：只看结构和对比度，不看颜色
private struct PixelOverlap {
    let current: [UInt8]
    let previous: [UInt8]
    private let width: Int
    private let height: Int
    private let currentRows: [RowSignature]
    private let previousRows: [RowSignature]

    private struct RowSignature {
        let mean: Double
        let weightedMean: Double
        let contrast: Int
    }

    var maximumOffset: Int { Int(Double(height) * 0.85) }

    /// 每列的「有内容的纵向跨度」权重：整列都没什么对比度就当作不存在
    var columnWeights: [Int] {
        (0..<3).map { column in
            let rows = (0..<height).filter { y in
                max(currentRows[y * 3 + column].contrast, previousRows[y * 3 + column].contrast) >= 20
            }
            guard rows.count >= max(4, height / 10), let first = rows.first, let last = rows.last else { return 0 }
            return last - first + 1
        }
    }

    init?(_ currentImage: CGImage, _ previousImage: CGImage) {
        guard currentImage.width == previousImage.width, currentImage.height == previousImage.height,
              currentImage.width >= 3, currentImage.height > 0 else { return nil }
        let width = min(96, currentImage.width)
        let height = currentImage.height
        func pixels(_ image: CGImage) -> [UInt8]? {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let data = context.data else { return nil }
            return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height))
        }
        guard let current = pixels(currentImage), let previous = pixels(previousImage) else { return nil }

        func signatures(_ pixels: [UInt8]) -> [RowSignature] {
            let rows = (0..<height * 3).map { index -> RowSignature in
                let y = index / 3
                let column = index % 3
                let range = Self.columnRange(column, width: width)
                let start = range.lowerBound
                let end = range.upperBound
                var sum = 0, weighted = 0, weights = 0, low = 255, high = 0
                for x in start..<end {
                    let value = Int(pixels[y * width + x])
                    let weight = (x - start) % 7 + 1
                    sum += value; weighted += value * weight; weights += weight
                    low = min(low, value); high = max(high, value)
                }
                return RowSignature(mean: Double(sum) / Double(max(1, end - start)),
                                    weightedMean: Double(weighted) / Double(max(1, weights)),
                                    contrast: high - low)
            }
            // 平坦区域里用上下邻行的差异补一点「纵向信息」，否则大片留白会全是 0 对比度
            let radius = max(1, height / 20)
            return rows.enumerated().map { index, row in
                let y = index / 3, column = index % 3
                let above = rows[max(0, y - radius) * 3 + column]
                let below = rows[min(height - 1, y + radius) * 3 + column]
                guard row.contrast < 20, above.contrast < 20, below.contrast < 20 else { return row }
                let verticalContrast = max(row.mean, max(above.mean, below.mean)) - min(row.mean, min(above.mean, below.mean))
                return RowSignature(mean: row.mean, weightedMean: row.weightedMean,
                                    contrast: max(row.contrast, Int(verticalContrast)))
            }
        }
        currentRows = signatures(current)
        previousRows = signatures(previous)
        self.current = current
        self.previous = previous
        self.width = width
        self.height = height
    }

    private static func columnRange(_ column: Int, width: Int) -> Range<Int> {
        // 滚动条和采集边框会独立变化，两头各留一点边距
        let margin = min(3, width / 12)
        return max(margin, column * width / 3)..<min(width - margin, (column + 1) * width / 3)
    }

    func columnErrors(at offset: Int, coarse: Bool = false) -> [Double] {
        let overlapHeight = height - abs(offset)
        guard overlapHeight > 0 else { return Array(repeating: .infinity, count: 3) }
        let sampleCount = min(coarse ? 32 : 128, overlapHeight)
        var columnErrors: [Double] = []
        for column in 0..<3 {
            let range = Self.columnRange(column, width: width)
            var rowErrors: [Double] = []
            for sample in 0..<sampleCount {
                let y = (sample * 2 + 1) * overlapHeight / (sampleCount * 2)
                let currentRow = (y + max(0, -offset)) * width
                let previousRow = (y + max(0, offset)) * width
                let a = currentRows[(y + max(0, -offset)) * 3 + column]
                let b = previousRows[(y + max(0, offset)) * 3 + column]
                guard max(a.contrast, b.contrast) >= 20 else { continue }
                if coarse {
                    rowErrors.append((abs(a.mean - b.mean) + abs(a.weightedMean - b.weightedMean)) / 2)
                } else {
                    var difference = 0
                    for x in range.lowerBound..<range.upperBound {
                        difference += abs(Int(current[currentRow + x]) - Int(previous[previousRow + x]))
                    }
                    rowErrors.append(Double(difference) / Double(max(1, range.count)))
                }
            }
            guard rowErrors.count >= 4 else { columnErrors.append(.infinity); continue }
            rowErrors.sort()
            // 丢掉最差的三分之一：固定表头那几行最可能在这里
            let count = max(1, rowErrors.count * 2 / 3)
            columnErrors.append(rowErrors.prefix(count).reduce(0, +) / Double(count))
        }
        return columnErrors
    }
}
