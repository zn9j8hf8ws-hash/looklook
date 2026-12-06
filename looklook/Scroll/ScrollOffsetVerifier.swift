import AppKit
import CoreGraphics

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

    /// 灰度平面。优先直接读 CGImage 的像素（屏幕截帧本来就是 32 位 BGRA），
    /// 逐点算灰度；只有格式不认识时才退回 CoreGraphics 灰度绘制。
    struct Plane {
        let width: Int
        let height: Int
        private let bytesPerRow: Int
        private let storage: Data?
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
                let data = cfData as Data
                bytesPerRow = image.bytesPerRow
                storage = data
                pointer = data.withUnsafeBytes { $0.baseAddress?.assumingMemoryBound(to: UInt8.self) }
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
            let buffer = Data(bytes: raw, count: targetWidth * height)
            bytesPerRow = targetWidth
            storage = buffer
            pointer = buffer.withUnsafeBytes { $0.baseAddress?.assumingMemoryBound(to: UInt8.self) }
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
                if abs(row.values[index] - previousValue) <= maximumSampleDifference { agreeing += 1 }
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

    /// 扫出所有"被验证"的连续段，返回每段中心（平面像素）
    static func verifiedRuns(_ plan: Plan, range: ClosedRange<Int>, step: Int = 1) -> [[Int]] {
        var runs: [[Int]] = []
        var current: [Int] = []
        var offset = max(1, range.lowerBound)
        let upper = min(range.upperBound, plan.contentBottom - minimumOverlapRows)
        let stride = max(1, step)
        while offset <= upper {
            if verdict(plan, offset: offset) == .verified {
                if let last = current.last, offset - last > stride * 2 {
                    runs.append(current)
                    current = []
                }
                current.append(offset)
            }
            offset += stride
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    /// 灰度平面：等比缩到指定宽度（0 表示原分辨率）
    static func plane(of image: CGImage, width: Int) -> Plane? {
        Plane(image: image, targetWidth: width > 0 ? min(width, image.width) : image.width)
    }
}
