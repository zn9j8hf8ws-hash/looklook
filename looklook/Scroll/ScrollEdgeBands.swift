import AppKit
import CoreGraphics

/// 静态边带检测：找出每帧都在同一位置、不随滚动变化的条带（固定表头 / 固定底栏 / 悬浮条）。
///
/// **借鉴 screen-capture-macos（https://github.com/nasadunadu/screen-capture-macos，Apache-2.0）**
/// 的 `stationaryEdgeInsets`：逐行算「同位置差分」和「行结构（水平/垂直边缘能量）」，
/// 再从上下边缘往里走，遇到明显变化的行就停。
///
/// 两个关键细节照抄它的做法，因为都是踩出来的：
/// 1. 条带必须有结构（文字、图标、按钮），纯白空白行不算——否则页面底部的空白会被误判成固定栏，白裁一段。
/// 2. 中间区域必须真的有位移，才认可上下检测结果——静止画面里「所有行都一样」，按差分算会得出整屏都是固定栏。
enum ScrollEdgeBands {

    /// 一帧里顶部/底部各有多少行是固定的（像素）
    static func insets(previous: CGImage, next: CGImage) -> (leading: Int, trailing: Int) {
        guard previous.width == next.width, previous.height == next.height else { return (0, 0) }
        guard let a = grayBytes(previous), let b = grayBytes(next) else { return (0, 0) }
        // 与 grayBytes 同口径：按降采样后的宽度算行统计
        let width = min(analysisWidth, previous.width), height = previous.height
        guard width > 4, height >= 48 else { return (0, 0) }

        // 两帧一模一样就没有条带可量（也省掉整轮扫描）
        if a == b { return (0, 0) }

        var rowDiff = [Double](repeating: 0, count: height)
        var rowStructure = [Double](repeating: 0, count: height)
        let span = Double(max(1, width - 1) * 255)

        for y in 0..<height {
            let up = max(0, y - 1)
            let down = min(height - 1, y + 1)
            var diffSum = 0
            var structureSum = 0
            for x in 1..<width {
                let pixelA = Int(a[y * width + x])
                let pixelB = Int(b[y * width + x])
                diffSum += abs(pixelA - pixelB)
                let horizontal = max(abs(pixelA - Int(a[y * width + x - 1])),
                                     abs(pixelB - Int(b[y * width + x - 1])))
                let verticalA = max(abs(pixelA - Int(a[up * width + x])),
                                    abs(pixelA - Int(a[down * width + x])))
                let verticalB = max(abs(pixelB - Int(b[up * width + x])),
                                    abs(pixelB - Int(b[down * width + x])))
                structureSum += max(horizontal, max(verticalA, verticalB))
            }
            rowDiff[y] = Double(diffSum) / span
            rowStructure[y] = Double(structureSum) / span
        }

        // 中间区域得真的有东西在动，否则「整屏不变」会被当成整屏固定栏
        let midStart = height / 4
        let midEnd = max(midStart + 1, height * 3 / 4)
        var movingDiff = 0.0
        var movingRows = 0
        for y in midStart..<midEnd where rowStructure[y] >= 0.006 || rowDiff[y] >= 0.015 {
            movingDiff += rowDiff[y]
            movingRows += 1
        }
        guard movingRows > 0, movingDiff / Double(movingRows) >= 0.010 else { return (0, 0) }

        let maxBand = height / 3
        let leading = band(rows: 0..<maxBand, rowDiff: rowDiff, rowStructure: rowStructure, fromTop: true)
        let trailing = band(rows: (height - maxBand)..<height, rowDiff: rowDiff, rowStructure: rowStructure, fromTop: false)
        return (leading, trailing)
    }

    /// 从一端往里走：行差很小就继续，容忍两行轻微抗锯齿差；走出第一步就停
    private static func band(rows: Range<Int>, rowDiff: [Double], rowStructure: [Double], fromTop: Bool) -> Int {
        let sequence = fromTop ? Array(rows) : Array(rows.reversed())
        var end = 0
        var tolerance = 2
        for y in sequence {
            if rowDiff[y] <= 0.014 {
                end += 1
            } else if rowDiff[y] <= 0.032, tolerance > 0 {
                tolerance -= 1
                end += 1
            } else {
                break
            }
        }
        // 从内侧往外退掉没有结构的行：纯色/空白不算固定栏
        while end > 0, rowStructure[sequence[end - 1]] < 0.008 { end -= 1 }
        // 容忍行（差异只是轻微抗锯齿）不能算进条带：多算一行就会把一行真正的内容当界面裁掉，
        // 表现为整张长图从那一行开始整体错位一行——肉眼几乎看不出，但逐像素比对立刻暴露
        while end > 0, rowDiff[sequence[end - 1]] > 0.014 { end -= 1 }
        guard end >= 6 else { return 0 }
        let structured = sequence.prefix(end).filter { rowStructure[$0] >= 0.008 }.count
        return structured >= max(2, end / 10) ? end : 0
    }

    /// 左右固定栏（侧栏）：同一屏位置上每帧都一样的列，且这些列本身有结构（图标/文字），
    /// 同时中间区域确实在滚动。返回像素宽度（0 表示没有）。
    static func columnInsets(previous: CGImage, next: CGImage) -> (leading: Int, trailing: Int) {
        guard previous.width == next.width, previous.height == next.height,
              let a = grayBytes(previous), let b = grayBytes(next) else { return (0, 0) }
        let width = min(analysisWidth, previous.width), height = previous.height
        guard width >= 64, height >= 48, a != b else { return (0, 0) }

        var diff = [Double](repeating: 0, count: width)
        var structure = [Double](repeating: 0, count: width)
        for x in 0..<width {
            let left = max(0, x - 1)
            var diffSum = 0.0, structureSum = 0.0
            for y in 0..<height {
                let up = max(0, y - 1)
                let pa = Int(a[y * width + x]), pb = Int(b[y * width + x])
                diffSum += Double(abs(pa - pb))
                let horizontal = max(abs(pa - Int(a[y * width + left])), abs(pb - Int(b[y * width + left])))
                let vertical = max(abs(pa - Int(a[up * width + x])), abs(pb - Int(b[up * width + x])))
                structureSum += Double(max(horizontal, vertical))
            }
            diff[x] = diffSum / Double(height) / 255.0
            structure[x] = structureSum / Double(height) / 255.0
        }

        // 中间列得真的有内容在动，否则整屏静止时所有列都"一样"
        let midStart = width / 4
        let midEnd = max(midStart + 1, width * 3 / 4)
        let moving = (midStart..<midEnd).filter { diff[$0] >= 0.010 || structure[$0] >= 0.006 }.count
        guard moving >= max(4, (midEnd - midStart) / 10) else { return (0, 0) }

        func band(fromLeft: Bool) -> Int {
            let maxBand = width / 3
            var end = 0
            for index in 0..<maxBand {
                let x = fromLeft ? index : width - 1 - index
                if diff[x] <= 0.012 {
                    end += 1
                } else {
                    break
                }
            }
            guard end >= 8 else { return 0 }
            let columns = (0..<end).map { fromLeft ? $0 : width - 1 - $0 }
            let structured = columns.filter { structure[$0] >= 0.008 }.count
            // 至少要有两条真正的结构边（图标/文字轮廓），否则纯留白也会被当成固定栏抹平。
            // 侧栏通常只有零星图标，按比例要求会误杀，这里只要求绝对数量。
            guard structured >= 2 else { return 0 }
            return Int((Double(end) * Double(previous.width) / Double(width)).rounded())
        }

        return (band(fromLeft: true), band(fromLeft: false))
    }

    // MARK: - 灰度

    /// 缩到 ≤256 列再做行分析：原始 2200×1910 逐像素扫一遍要 2.5 秒（Debug），
    /// 而这里只要判断「这一行有没有结构、有没有变化」，横向降采样后结论完全一样。
    private static let analysisWidth = 256

    private static func grayBytes(_ image: CGImage) -> [UInt8]? {
        let width = min(analysisWidth, image.width), height = image.height
        var data = [UInt8](repeating: 0, count: width * height)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? data : nil
    }
}
