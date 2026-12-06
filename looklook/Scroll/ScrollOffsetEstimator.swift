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
        /// 0…1。只有「没有第二名候选咬得很紧」时才可能到 1.0
        let confidence: Double
        /// 是否存在与选中值相差很大、误差却几乎一样的候选（周期性内容）。此时结果不可当作确定结论。
        let ambiguous: Bool

        init(offset: Int, confidence: Double, ambiguous: Bool = false) {
            self.offset = offset
            self.confidence = confidence
            self.ambiguous = ambiguous
        }

        var isConfident: Bool { confidence >= 0.5 }
    }

    /// - Parameter expectedOffset: 上一帧认可的偏移。页面有周期性重复内容时（卡片列表、表格），
    ///   相差一两个周期的偏移会得到几乎一样的误差；这时只能靠运动连续性选对，选不出就不下结论。
    static func estimate(current: CGImage, previous: CGImage, expectedOffset: Int? = nil) -> Estimate? {
        guard current.width == previous.width, current.height == previous.height else { return nil }
        guard let overlap = PixelOverlap(current, previous) else { return nil }
        if overlap.current == overlap.previous {
            return Estimate(offset: 0, confidence: 1)
        }
        // 实机静止画面并不逐位相等：光标闪烁、抗锯齿、面板重绘都会让两帧整体差 1 个色阶左右。
        // 这种「噪声级差异」下所有偏移的误差都约等于 0，后面的「打平取大位移」会把 0 判成 -1/+2，
        // 长截图就会在没滚动的页面上一点点漂。这里先按整体差把静止判掉。
        if overlap.meanDifference < 1.5 {
            return Estimate(offset: 0, confidence: 1)
        }

        // 行摘要粗筛只算一次：后面可能要因为 Vision 提议重算，不能让粗筛重复跑。
        // 按 3 px 步长扫一遍再在候选附近补齐——搜索范围到 0.85 屏高时，逐像素扫是每帧几十毫秒的大头
        let stride = 3
        var coarseOffsets: [Int] = []
        var offsetCursor = -overlap.maximumOffset
        while offsetCursor <= overlap.maximumOffset {
            coarseOffsets.append(offsetCursor)
            offsetCursor += stride
        }
        let coarse = coarseOffsets.map { (offset: $0, errors: overlap.columnErrors(at: $0, coarse: true)) }
        let weights = overlap.columnWeights
        // 只要求 1/4 权重：真实页面里常常只有中间一列在滚，左右是固定侧栏。
        // 原来的 1/2 会让这种页面永远被判成「没滚动」——长截图在真机上「滚了没反应」就是这个。
        let requiredWeight = max(1, weights.reduce(0, +) / 4)
        // 亚像素滚动会让同一列的抗锯齿灰度差几个色阶，容忍到 6
        let maximumPixelError = 6.0

        func decide(proposed: Int?) -> Estimate? {
            var candidates: Set<Int> = []
            // 每列取「误差接近本列最优」的位置，并按 32 px 聚类后各留一个。
            // 只取前 3 名会在周期性页面上出错：卡片列表里 0、±一个周期都近似最优，
            // 前 3 名全落在 0 附近，真正的周期性候选（相差一整个卡片高度）根本没进候选集。
            for column in 0..<3 where weights[column] > 0 {
                let sorted = coarse.sorted { $0.errors[column] < $1.errors[column] }
                let bestError = sorted.first?.errors[column] ?? .infinity
                var centers: [Int] = []
                for item in sorted {
                    guard item.errors[column] <= bestError + 1.5 else { break }
                    if !centers.contains(where: { abs($0 - item.offset) < 32 }) {
                        centers.append(item.offset)
                        if centers.count >= 4 { break }
                    }
                }
                for center in centers { candidates.formUnion((center - stride)...(center + stride)) }
            }
            if let proposed { candidates.formUnion((proposed - 2)...(proposed + 2)) }
            if let expectedOffset { candidates.formUnion((expectedOffset - 2)...(expectedOffset + 2)) }
            let checked = candidates.filter { abs($0) <= overlap.maximumOffset }
                .map { (offset: $0, errors: overlap.columnErrors(at: $0)) }
            let minima = (0..<3).map { column in checked.map { $0.errors[column] }.min() ?? .infinity }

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

            // 周期性内容：相差很大（≥32 px，远超亚像素/抗锯齿）的偏移也可能一样好。
            // 实机证据：卡片列表滚 282 px 时，估算器会给出 -484，置信度还是 1.0，长图于是整块重复。
            // 这种情况不能自己拍板——有运动历史就按最接近的那个，没有就这次不结论（等下一帧）。
            var chosen = best
            let rival = agreeing.filter { abs($0.offset - best.offset) >= 32 }
                .min { $0.error < $1.error }
            var ambiguous = false
            // 歧义程度：第二名离第一名多近。0 = 完全打平，1 = 没有第二名咬得紧。
            var ambiguityFactor = 1.0
            if let rival, rival.error <= best.error + 0.75 {
                ambiguous = true
                ambiguityFactor = max(0, min(1, (rival.error - best.error) / 0.75))
                guard let expectedOffset,
                      let near = agreeing.filter({ abs($0.offset - expectedOffset) <= 48 })
                        .min(by: { $0.error < $1.error })
                else { return nil }
                chosen = near
            }

            // 置信度：可靠列占比越大越可信；误差 0 → 1，误差 6 → 约 0.5
            let reliableWeight = Double(reliable.reduce(0) { $0 + weights[$1] })
            let totalWeight = max(1, Double(weights.reduce(0, +)))
            let errorScore = max(0, 1 - chosen.error / maximumPixelError)
            // 1/3 权重的一列也应有 ~0.66：门槛是 0.5，乘 1.4 时单列只有 0.46，会被自己判成低置信
            // 歧义要一路带进置信度：候选打平时不许出现 1.0，也不许进正常拼接路径。
            // 1.0 的含义是「这一帧只有一个合理解释」，不是「这次匹配的误差小」。
            let confidence = min(1, max(0, reliableWeight / totalWeight) * (0.5 + 0.5 * errorScore) * 2.0)
                * ambiguityFactor
            return Estimate(offset: chosen.offset, confidence: confidence, ambiguous: ambiguous)
        }

        // 像素证据先拍板。像素这条路过不了（画面变化太碎、或跳得太远）才请 Vision 出提议再复核——
        // Vision 一次约 20ms，跑在 50ms 的采集节拍里纯属浪费，改成兜底。
        if let fast = decide(proposed: nil), fast.isConfident { return fast }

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
        return decide(proposed: proposed)
    }

}

/// 灰度缩略采样：只看结构和对比度，不看颜色
private struct PixelOverlap {
    let current: [UInt8]
    let previous: [UInt8]
    private let width: Int
    private let height: Int
    /// 每行三列的统计，扁平存放（行主序，长度 height*3）。
    /// 原来这里每行 new 一个结构体、5730 个/帧，Debug 下光这一步就 71ms；扁平数组 + 单遍扫描后降到个位数。
    private let currentRows: RowStats
    private let previousRows: RowStats

    struct RowStats {
        var mean: [Double]
        var weightedMean: [Double]
        var contrast: [Int]
    }

    var maximumOffset: Int { Int(Double(height) * 0.85) }

    /// 两帧的整体平均灰度差（0…255）。抽样即可，只为区分「没动」和「真在动」
    var meanDifference: Double {
        guard !current.isEmpty, current.count == previous.count else { return 0 }
        var total = 0, count = 0
        var index = 0
        while index < current.count {
            total += abs(Int(current[index]) - Int(previous[index]))
            count += 1
            index += 7
        }
        return count == 0 ? 0 : Double(total) / Double(count)
    }

    /// 每列的「有内容的纵向跨度」权重：整列都没什么对比度就当作不存在
    var columnWeights: [Int] {
        (0..<3).map { column in
            var count = 0, first = -1, last = -1
            for y in 0..<height {
                let index = y * 3 + column
                guard max(currentRows.contrast[index], previousRows.contrast[index]) >= 20 else { continue }
                count += 1
                if first < 0 { first = y }
                last = y
            }
            guard count >= max(4, height / 10), first >= 0 else { return 0 }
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

        self.current = current
        self.previous = previous
        self.width = width
        self.height = height
        currentRows = Self.stats(current, width: width, height: height)
        previousRows = Self.stats(previous, width: width, height: height)
    }

    /// 每行按三列分别求均值、加权均值、对比度；再给平坦区域补一点纵向信息
    private static func stats(_ pixels: [UInt8], width: Int, height: Int) -> RowStats {
        let count = height * 3
        var mean = [Double](repeating: 0, count: count)
        var weighted = [Double](repeating: 0, count: count)
        var contrast = [Int](repeating: 0, count: count)

        let ranges = (0..<3).map { columnRange($0, width: width) }

        mean.withUnsafeMutableBufferPointer { meanBuffer in
            weighted.withUnsafeMutableBufferPointer { weightedBuffer in
                contrast.withUnsafeMutableBufferPointer { contrastBuffer in
                    pixels.withUnsafeBufferPointer { source in
                        for column in 0..<3 {
                            let range = ranges[column]
                            guard !range.isEmpty else { continue }
                            // 每列横向权重固定，先算好，避免行内重复取模
                            var weights = [Int](repeating: 1, count: range.count)
                            for offset in 0..<range.count { weights[offset] = offset % 7 + 1 }
                            let weightTotal = weights.reduce(0, +)

                            for y in 0..<height {
                                let base = y * width
                                var sum = 0, weightSum = 0, low = 255, high = 0
                                for offset in 0..<range.count {
                                    let value = Int(source[base + range.lowerBound + offset])
                                    sum += value
                                    weightSum += value * weights[offset]
                                    if value < low { low = value }
                                    if value > high { high = value }
                                }
                                let index = y * 3 + column
                                meanBuffer[index] = Double(sum) / Double(range.count)
                                weightedBuffer[index] = Double(weightSum) / Double(weightTotal)
                                contrastBuffer[index] = high - low
                            }
                        }
                    }
                }
            }
        }

        // 平坦区域里用上下邻行的差异补一点「纵向信息」，否则大片留白会全是 0 对比度
        let radius = max(1, height / 20)
        for y in 0..<height {
            for column in 0..<3 {
                let index = y * 3 + column
                guard contrast[index] < 20 else { continue }
                let aboveIndex = max(0, y - radius) * 3 + column
                let belowIndex = min(height - 1, y + radius) * 3 + column
                guard contrast[aboveIndex] < 20, contrast[belowIndex] < 20 else { continue }
                let spread = max(mean[index], max(mean[aboveIndex], mean[belowIndex]))
                    - min(mean[index], min(mean[aboveIndex], mean[belowIndex]))
                if spread > Double(contrast[index]) { contrast[index] = Int(spread) }
            }
        }
        return RowStats(mean: mean, weightedMean: weighted, contrast: contrast)
    }

    private static func columnRange(_ column: Int, width: Int) -> Range<Int> {
        // 滚动条和采集边框会独立变化，两头各留一点边距
        let margin = min(3, width / 12)
        return max(margin, column * width / 3)..<max(max(margin, column * width / 3), min(width - margin, (column + 1) * width / 3))
    }

    func columnErrors(at offset: Int, coarse: Bool = false) -> [Double] {
        let overlapHeight = height - abs(offset)
        guard overlapHeight > 0 else { return Array(repeating: .infinity, count: 3) }
        let sampleCount = min(coarse ? 32 : 64, overlapHeight)
        let currentShift = max(0, -offset)
        let previousShift = max(0, offset)
        var columnErrors: [Double] = []
        for column in 0..<3 {
            let range = Self.columnRange(column, width: width)
            var rowErrors: [Double] = []
            rowErrors.reserveCapacity(sampleCount)
            for sample in 0..<sampleCount {
                let y = (sample * 2 + 1) * overlapHeight / (sampleCount * 2)
                let currentIndex = (y + currentShift) * 3 + column
                let previousIndex = (y + previousShift) * 3 + column
                guard max(currentRows.contrast[currentIndex], previousRows.contrast[previousIndex]) >= 20 else { continue }
                if coarse {
                    rowErrors.append((abs(currentRows.mean[currentIndex] - previousRows.mean[previousIndex])
                                      + abs(currentRows.weightedMean[currentIndex] - previousRows.weightedMean[previousIndex])) / 2)
                } else {
                    let currentRow = (y + currentShift) * width
                    let previousRow = (y + previousShift) * width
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
