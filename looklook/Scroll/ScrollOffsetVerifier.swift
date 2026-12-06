import AppKit
import CoreGraphics
import OSLog

/// 位移验证器：不看"相似度分数"，只看位移的定义是否在整块重叠区成立。
///
/// 机制移植自 Snapzy 的 `ScrollingCaptureOffsetVerifier`（MIT），按本项目尺寸与调用方式重写：
/// - 先把两帧缩到统一宽度的灰度平面，逐行取"有对比度"的列作为采样点；留白行不投票（白对白在任何位移下都成立）
/// - 一个位移成立的条件：当前帧第 y 行 = 上一帧第 y+offset 行，且过半"有内容"的行都满足
/// - 排除固定栏行（在每个位移下都不动的行，例如工具栏、固定表头），它们不投票
///
/// 这样做的理由：打分式匹配在周期性卡片页上会给多个位移相同的分，而"整块重叠区是否逐行成立"
/// 能把"相邻一个周期"这种错误位移筛掉——除非页面本身周期完全重复，那时才是真歧义。
enum ScrollOffsetVerifier {

    /// 逐帧诊断：长截图出问题时用 `log show --predicate 'subsystem == "com.looklook.app"'` 取
    private static let trace = Logger(subsystem: "com.looklook.app", category: "scroll")

    // 与参照实现一致的判据（注释里写明来源，后续用自己的样本再校准）
    static let maximumSampleDifference = 24
    static let minimumMatchingSampleFraction = 0.8
    static let minimumOverlapRows = 16
    static let backgroundRowSpread = 12
    static let minimumInformativeRows = 4
    static let minimumMatchingRowFraction = 0.5
    static let rowSamples = 160
    static let columnSamples = 64
    /// 判定残差：只统计"完全没动"的行时用的严格阈值
    static let unchangedSampleDifference = 6
    /// 亚像素渲染时的放宽判据（仅用于先验候选位置）
    static let relaxedSampleDifference = 128
    static let relaxedMinimumInformativeRows = 8
    static let relaxedMinimumMatchingRowFraction = 0.6

    /// 灰度平面。优先直接读 CGImage 的像素（屏幕截帧本来就是 32 位 BGRA），
    /// 逐点算灰度；只有格式不认识时才退回 CoreGraphics 灰度绘制。
    struct Plane {
        let width: Int
        let height: Int
        private let bytesPerRow: Int
        private let storage: CFData?
        private let pointer: UnsafePointer<UInt8>?
        /// BGRA 通道位置（0=B,1=G,2=R,3=A）
        private let channelOrder: (r: Int, g: Int, b: Int)?

        init?(image: CGImage, targetWidth: Int) {
            guard image.width > 0, image.height > 0 else { return nil }
            width = targetWidth
            height = max(1, Int((Double(image.height) * Double(targetWidth) / Double(image.width)).rounded()))

            let info = image.bitmapInfo
            let is32 = image.bitsPerPixel == 32 && image.bitsPerComponent == 8
            if targetWidth == image.width, is32,
               let provider = image.dataProvider, let cfData = provider.data {
                bytesPerRow = image.bytesPerRow
                storage = cfData
                pointer = CFDataGetBytePtr(cfData)
                // 32 位小端：first → BGRA，last → RGBA
                let little = info.contains(.byteOrder32Little)
                let first = info.contains(.alphaInfoMask) ? info : info
                _ = first
                let alphaFirst = info.rawValue & CGBitmapInfo.alphaInfoMask.rawValue == CGImageAlphaInfo.premultipliedFirst.rawValue
                channelOrder = little
                    ? (r: alphaFirst ? 2 : 0, g: 1, b: alphaFirst ? 0 : 2)
                    : (r: 0, g: 1, b: 2)
                return
            }

            // 慢路径：画进灰度上下文
            guard let context = CGContext(data: nil, width: targetWidth, height: height, bitsPerComponent: 8,
                                          bytesPerRow: targetWidth, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: height))
            guard let raw = context.data else { return nil }
            let buffer = Data(bytes: raw, count: targetWidth * height) as CFData
            bytesPerRow = targetWidth
            storage = buffer
            pointer = CFDataGetBytePtr(buffer)
            channelOrder = nil
        }

        func value(_ x: Int, _ y: Int) -> Int {
            guard let pointer else { return 0 }
            let px = min(max(x, 0), width - 1)
            let py = min(max(y, 0), height - 1)
            let base = py * bytesPerRow
            guard let order = channelOrder else { return Int(pointer[base + px]) }
            let offset = base + px * 4
            let r = Int(pointer[offset + order.r])
            let g = Int(pointer[offset + order.g])
            let b = Int(pointer[offset + order.b])
            return (r * 299 + g * 587 + b * 114) / 1000
        }
    }

    struct Row {
        let y: Int
        let columns: [Int]
        let values: [Int]
        let hasContent: Bool
        let informative: Bool
    }

    struct Plan {
        let previous: Plane
        let current: Plane
        let rows: [Row]
        let contentTop: Int
        let contentBottom: Int
    }

    struct Evidence {
        var rowsWithContent = 0
        var informativeRows = 0
        var matchingRows = 0
        var matchingFraction: Double {
            informativeRows > 0 ? Double(matchingRows) / Double(informativeRows) : 0
        }
    }

    enum Verdict: Equatable {
        case verified
        case rejected
        /// 重叠区是空白页：怎么对齐都无缝，不能据此判断位移
        case blank
        /// 有内容，但没有能投票的行
        case noEvidence

        var isVerified: Bool { self == .verified }
    }

    /// 两帧 + 裁边 → 可反复查询的判定计划
    /// - Parameter planeWidth: 0 表示按原分辨率取平面。缩到很窄会让一行混进好几个内容行，
    ///   真位移也会被压到 0.44 这样的分数（实测过），所以默认不缩。
    static func plan(current: CGImage, previous: CGImage,
                     headerRows: Int = 0, footerRows: Int = 0,
                     planeWidth: Int = 0) -> Plan? {
        guard current.width == previous.width, current.height == previous.height,
              let cur = plane(of: current, width: planeWidth > 0 ? planeWidth : current.width),
              let prev = plane(of: previous, width: planeWidth > 0 ? planeWidth : previous.width) else { return nil }
        return plan(current: cur, previous: prev, headerRows: headerRows, footerRows: footerRows)
    }

    static func plan(current: Plane, previous: Plane,
                     headerRows: Int = 0, footerRows: Int = 0) -> Plan? {
        guard current.width == previous.width, current.height == previous.height else { return nil }
        let contentTop = max(0, headerRows)
        let contentBottom = min(current.height, current.height - footerRows)
        guard contentBottom - contentTop >= minimumOverlapRows else { return nil }

        let rowStep = max(1, (contentBottom - contentTop) / max(1, rowSamples))
        let columnStep = max(1, current.width / max(1, columnSamples))

        var rows: [Row] = []
        rows.reserveCapacity(rowSamples)

        for y in stride(from: contentTop, to: contentBottom, by: rowStep) {
            var columns: [Int] = []
            var values: [Int] = []
            var unchanged = 0
            var low = 255
            var high = 0
            var verticalChange = 0
            var samples = 0
            let above = max(contentTop, y - 1)

            for x in stride(from: 0, to: current.width, by: columnStep) {
                let value = current.value(x, y)
                low = min(low, value)
                high = max(high, value)
                verticalChange = max(verticalChange, abs(value - current.value(x, above)))
                samples += 1

                // 只留横向有对比度的采样点：平背景在任何位移下都一致
                guard abs(value - current.value(x + columnStep, y)) >= backgroundRowSpread else { continue }
                columns.append(x)
                values.append(value)
                if abs(value - previous.value(x, y)) <= unchangedSampleDifference { unchanged += 1 }
            }

            let spread = max(high - low, verticalChange)
            guard samples > 0, spread >= backgroundRowSpread else { continue }

            // 一行在当前帧里没动 = 固定栏（工具栏/固定表头/提示条），对任何位移都不成立，不投票
            let stayedPut = columns.count >= 2
                && Double(unchanged) / Double(columns.count) >= minimumMatchingSampleFraction
            let informative = columns.count >= 3 && !stayedPut
            rows.append(Row(y: y, columns: informative ? columns : [],
                            values: informative ? values : [],
                            hasContent: true, informative: informative))
        }

        return Plan(previous: previous, current: current, rows: rows,
                    contentTop: contentTop, contentBottom: contentBottom)
    }

    /// 在计划上查询某个位移（单位为平面像素）
    static func evidence(_ plan: Plan, offset: Int) -> Evidence? {
        evidence(plan, offset: offset, sampleTolerance: maximumSampleDifference)
    }

    /// 放宽采样容差的证据统计。只用于"严格判据什么都没找到、但有滚轮先验"的那一档：
    /// 页面在亚像素位置渲染时（平滑滚动中途抓帧）整行不再逐点相等，严格判据会全灭。
    static func evidence(_ plan: Plan, offset: Int, sampleTolerance: Int) -> Evidence? {
        guard offset > 0 else { return nil }
        let upper = plan.contentBottom - offset
        guard upper - plan.contentTop >= minimumOverlapRows else { return nil }

        var result = Evidence()
        for row in plan.rows {
            guard row.y < upper else { break }
            if row.hasContent { result.rowsWithContent += 1 }
            guard row.informative else { continue }
            result.informativeRows += 1

            var agreeing = 0
            for index in row.columns.indices {
                let previousValue = plan.previous.value(row.columns[index], row.y + offset)
                if abs(row.values[index] - previousValue) <= sampleTolerance { agreeing += 1 }
            }
            if Double(agreeing) / Double(row.columns.count) >= minimumMatchingSampleFraction {
                result.matchingRows += 1
            }
        }
        return result
    }

    static func verdict(_ plan: Plan, offset: Int) -> Verdict {
        guard let evidence = evidence(plan, offset: offset) else {
            return offset > 0 ? .noEvidence : .rejected
        }
        guard evidence.rowsWithContent >= minimumInformativeRows else { return .blank }
        guard evidence.informativeRows >= minimumInformativeRows else { return .noEvidence }
        return evidence.matchingFraction >= minimumMatchingRowFraction ? .verified : .rejected
    }

    /// 扫出所有"被验证"的连续段，返回每段里被验证的位移列表（帧像素，升序）
    ///
    /// 必须逐像素扫。实测：真正成立的位移常常只有 1 px 宽——文字页 282 成立、281/283 只有
    /// 0.2~0.43 的一致率；卡片页同样。任何粗步长（哪怕 2）都可能整段跳过，
    /// 所以这里的 `step` 只是留给调用方声明"我不需要精度"时的优化，判定本身按 1 px 走。
    static func verifiedRuns(_ plan: Plan, range: ClosedRange<Int>, step: Int = 1) -> [[Int]] {
        let upper = min(range.upperBound, plan.contentBottom - minimumOverlapRows)
        let lower = max(1, range.lowerBound)
        guard upper >= lower else { return [] }
        let stride = max(1, step)

        var runs: [[Int]] = []
        var current: [Int] = []
        var offset = lower
        while offset <= upper {
            let ok = verdict(plan, offset: offset) == .verified
            if ok {
                current.append(offset)
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
            offset += stride
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    /// 验证结论
    enum Resolution: Equatable {
        /// 唯一解（或先验裁决后的解），单位：帧像素
        case verified(Int)
        /// 有多个同样成立的位移，且没有先验能裁决
        case ambiguous
        /// 帧里没有可判的证据（空白页、重叠太小），交给上层别的办法
        case none
    }

    /// 一次完整判定：粗扫找连续段 → 段内精修 → 多解用先验裁决。
    /// - Parameters:
    ///   - expected: 滚轮先验给出的预期位移（帧像素）。没有就传 nil，此时多解直接判 ambiguous。
    ///   - maxOffset: 搜索上限（帧像素），一般取「屏高 − 最小重叠」
    static func resolve(current: CGImage, previous: CGImage,
                        expected: Int?, headerRows: Int = 0, footerRows: Int = 0,
                        maxOffset: Int) -> Resolution {
        guard let plan = plan(current: current, previous: previous,
                              headerRows: headerRows, footerRows: footerRows) else { return .none }
        // 重叠区"几乎空白"的判据：有内容的行不超过这个数，就不足以独立定罪，只能参考先验
        let blankRowLimit = 8
        let limit = min(maxOffset, plan.contentBottom - minimumOverlapRows)
        guard limit > 8 else { return .none }

        // 逐像素扫。成立位移常常只有 1 px 宽（282 成立、281/283 只有 0.2~0.43），粗步长会整段跳过。
        let runs = verifiedRuns(plan, range: 1...limit)
        guard !runs.isEmpty else {
            // 严格判据什么都没找到：常见原因是这一帧停在亚像素位置（平滑滚动中途），
            // 整行不再逐点相等。此时只验先验给出的位置，图像只负责"不矛盾"。
            guard let expected, expected > 0, expected <= limit,
                  let relaxed = evidence(plan, offset: expected, sampleTolerance: relaxedSampleDifference),
                  relaxed.informativeRows >= relaxedMinimumInformativeRows,
                  relaxed.matchingFraction >= relaxedMinimumMatchingRowFraction else {
                let info = expected.flatMap { evidence(plan, offset: $0) }
                Self.trace.notice("resolve none expected=\(expected ?? -1, privacy: .public) rows=\(plan.rows.count, privacy: .public) info=\(info?.informativeRows ?? -1, privacy: .public) match=\(info?.matchingRows ?? -1, privacy: .public)")
                return .none
            }
            Self.trace.notice("resolve relaxed expected=\(expected, privacy: .public) rows=\(relaxed.informativeRows, privacy: .public) frac=\(relaxed.matchingFraction, privacy: .public)")
            return .verified(expected)
        }

        // 每段取"证据最多"的点当代表：匹配行数是绝对量，能区分"真位移"和"页面里恰好重复的一小段"
        func score(_ offset: Int) -> (rows: Int, fraction: Double) {
            guard let evidence = evidence(plan, offset: offset) else { return (0, 0) }
            return (evidence.matchingRows, evidence.matchingFraction)
        }
        var candidates = runs.map { run -> (offset: Int, rows: Int) in
            var best = run[run.count / 2]
            var bestScore = score(best)
            for offset in run {
                let current = score(offset)
                if current.rows > bestScore.rows
                    || (current.rows == bestScore.rows && current.fraction > bestScore.fraction) {
                    best = offset
                    bestScore = current
                }
            }
            return (best, bestScore.rows)
        }
        candidates.sort { $0.rows > $1.rows }
        guard let top = candidates.first else { return .none }

        // 证据量碾压：另一个段只是页面里碰巧重复的几行，不当成真歧义。
        // 门槛要高（≥12 行且 2.5 倍），否则"真位移落在空白区看不见"时，零星别名会被误当成唯一解。
        let runnerUp = candidates.dropFirst().first?.rows ?? 0
        if runnerUp == 0 || (top.rows >= 12 && Double(top.rows) >= 2.5 * Double(runnerUp)) {
            Self.trace.notice("resolve unique offset=\(top.offset, privacy: .public) rows=\(top.rows, privacy: .public) second=\(runnerUp, privacy: .public) runs=\(candidates.count, privacy: .public) expected=\(expected ?? -1, privacy: .public)")
            return .verified(top.offset)
        }

        // 真多解：先验落点本身被验证，就用它（而不是段中心，段可能横跨整个周期）
        if let expected, expected > 0 {
            if runs.contains(where: { $0.contains(expected) }) {
                Self.trace.notice("resolve prior offset=\(expected, privacy: .public) runs=\(candidates.count, privacy: .public) top=\(top.rows, privacy: .public) second=\(runnerUp, privacy: .public)")
                return .verified(expected)
            }
            let tolerance = max(16, expected * 15 / 100)
            if let nearest = candidates
                .filter({ abs($0.offset - expected) <= tolerance })
                .min(by: { abs($0.offset - expected) < abs($1.offset - expected) }) {
                return .verified(nearest.offset)
            }
            // 重叠区几乎是空白（极少数行有内容，且这些行在先验位移下全部对得上）：
            // 图像没有能力否证先验，也谈不上拼错——页面上本来就没东西可重复。此时用先验落点。
            if expected <= limit, let evidence = evidence(plan, offset: expected),
               evidence.informativeRows <= blankRowLimit,
               evidence.matchingRows == evidence.informativeRows {
                return .verified(expected)
            }
        }
        Self.trace.notice("resolve ambiguous expected=\(expected ?? -1, privacy: .public) runs=\(candidates.count, privacy: .public) top=\(top.rows, privacy: .public) second=\(runnerUp, privacy: .public) first=\(top.offset, privacy: .public)")
        return .ambiguous
    }

    /// 灰度平面：等比缩到指定宽度（0 表示原分辨率）
    static func plane(of image: CGImage, width: Int) -> Plane? {
        Plane(image: image, targetWidth: width > 0 ? min(width, image.width) : image.width)
    }
}
