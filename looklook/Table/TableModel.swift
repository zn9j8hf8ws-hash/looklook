import CoreGraphics
import Foundation

/// 一个跨列单元格（合并表头等）。目前只支持横向合并：纵向合并会把两行文字挤进一行，暂不推断。
struct TableSpan: Equatable {
    let rows: ClosedRange<Int>
    let columns: ClosedRange<Int>
}

/// 识别出来的表格：二维文本 + 置信度 + 警告。
///
/// 只承载「规则表格」的候选结构；合并单元格、跨行文本等不规则结构不硬猜，
/// 而是把置信度压低、把原因写进 `warnings`，交给用户改。
struct TableGrid: Equatable {
    /// 行优先的二维文本，每行列数一致
    var rows: [[String]]
    /// 0…1，规则表格应当接近 1
    var confidence: Double
    /// 给人看的问题说明，例如「第 2 行少一格」
    var warnings: [String]
    /// 列分隔线（归一化 x，只存内部 columnCount-1 条，从左到右）
    var columnDividers: [CGFloat]
    /// 行分隔线（归一化 y 向上，只存内部 rowCount-1 条，从上到下）
    var rowDividers: [CGFloat]
    /// 跨列单元格：文字保存在左上角，其余被覆盖的格子留空
    var spans: [TableSpan] = []

    var columnCount: Int { rows.first?.count ?? 0 }
    var rowCount: Int { rows.count }

    var isEmpty: Bool { rows.isEmpty || columnCount < 2 }

    /// 低置信：界面必须明说「请核对」，不能当作准确结果
    var isLowConfidence: Bool { confidence < 0.75 }

    /// 这个单元格是不是被某个跨列格子盖住了
    func span(coveringRow row: Int, column: Int) -> TableSpan? {
        spans.first { $0.rows.contains(row) && $0.columns.contains(column) }
    }

    func tsv() -> String {
        rows.map { row in row.map(Self.escape).joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// 某个矩形区域（行列范围）的 TSV，钉图里复制选区用
    func tsv(rowRange: ClosedRange<Int>, columnRange: ClosedRange<Int>) -> String {
        let rows = rowRange.compactMap { self.rows.indices.contains($0) ? self.rows[$0] : nil }
        return rows.map { row in
            columnRange.compactMap { row.indices.contains($0) ? Self.escape(row[$0]) : nil }
                .joined(separator: "\t")
        }.joined(separator: "\n")
    }

    /// 单元格里的制表符/换行会破坏 TSV 结构：压成空格
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }
}

/// 从 Vision 文本框推断候选表格。
///
/// 只做规则表格：同一行的文本框纵向对齐、每行列数一致、列边界稳定。
/// 条件不满足时宁可返回 nil（当普通文字处理），也不拼一个假表格出来。
enum TableDetector {

    /// 一行里允许的列数最小值：少于两列不是表格
    static let minimumColumns = 2
    static let minimumRows = 2

    static func detect(from result: OCRResult) -> TableGrid? {
        let lines = result.lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= minimumRows * minimumColumns else { return nil }

        let rowGroups = clusterRows(lines)
        guard rowGroups.count >= minimumRows else { return nil }

        // 每行格子数取众数：参差的行要单独记账，不能拉低整个结构
        let counts = rowGroups.map(\.count)
        let columnCount = mode(of: counts.filter { $0 >= minimumColumns })
        guard columnCount >= minimumColumns else { return nil }
        let rowsWithFullCount = rowGroups.filter { $0.count == columnCount }
        guard rowsWithFullCount.count >= minimumRows else { return nil }

        // 列边界：用完整行的第 i 个格子取中位数，抗住个别行偏移
        var columnStarts: [CGFloat] = []
        var columnEnds: [CGFloat] = []
        for column in 0..<columnCount {
            let boxes = rowsWithFullCount.map { $0[column].boundingBox }
            columnStarts.append(median(boxes.map(\.minX)))
            columnEnds.append(median(boxes.map(\.maxX)))
        }

        var warnings: [String] = []
        var alignedRows = 0
        var grid: [[String]] = []
        var spans: [TableSpan] = []

        for (index, cells) in rowGroups.enumerated() {
            var row = [String](repeating: "", count: columnCount)

            if cells.count == columnCount {
                // 规则行：一格一列
                for cell in cells {
                    let column = nearestColumn(for: cell.boundingBox, starts: columnStarts, ends: columnEnds)
                    row[column] = row[column].isEmpty ? cell.text : row[column] + " " + cell.text
                }
                if rowIsAligned(cells, starts: columnStarts) {
                    alignedRows += 1
                } else {
                    warnings.append("第 \(index + 1) 行与列边界对不齐")
                }
            } else if cells.count < columnCount,
                      let ranges = spanRanges(for: cells, starts: columnStarts, ends: columnEnds, columnCount: columnCount) {
                // 跨列表头这类行：每个格子按横向覆盖范围占若干列
                var occupied: [Int: String] = [:]
                var tiled = true
                for (cell, range) in zip(cells, ranges) {
                    if occupied[range.lowerBound] != nil { tiled = false }
                    occupied[range.lowerBound] = cell.text
                    if range.count > 1 {
                        spans.append(TableSpan(rows: index...index, columns: range))
                    }
                }
                for (column, text) in occupied { row[column] = text }
                let covered = ranges.reduce(0) { $0 + $1.count }
                // 末尾格子靠“向右延伸”补齐列数：可能是真合并，也可能只是少了一格，标出来让人核对
                let trailingStretch = ranges.last.map { $0.upperBound > $0.lowerBound } ?? false
                if tiled, covered == columnCount, !trailingStretch {
                    alignedRows += 1
                } else if trailingStretch {
                    warnings.append("第 \(index + 1) 行末尾按跨列合并处理，请核对")
                } else {
                    warnings.append("第 \(index + 1) 行跨列结构不连续，请核对")
                }
            } else {
                // 既不是整行对齐，也给不出连续跨度：按最近列塞进去并报警
                for cell in cells {
                    let column = nearestColumn(for: cell.boundingBox, starts: columnStarts, ends: columnEnds)
                    row[column] = row[column].isEmpty ? cell.text : row[column] + " " + cell.text
                }
                warnings.append("第 \(index + 1) 行有 \(cells.count) 格，表头是 \(columnCount) 列")
            }
            grid.append(row)
        }

        let confidence = Double(alignedRows) / Double(rowGroups.count)
        guard confidence >= 0.34 else { return nil }

        let table = TableGrid(rows: grid,
                              confidence: confidence,
                              warnings: warnings,
                              columnDividers: dividers(lefts: columnStarts, rights: columnEnds),
                              rowDividers: rowDividers(rowGroups),
                              spans: spans)
        guard !table.isEmpty else { return nil }
        return table
    }

    // MARK: - 行聚类

    /// 纵向有重叠的文本框算同一行；行按从上到下排序（归一化 y 向上，所以 minY 大的在前）
    private static func clusterRows(_ lines: [OCRLine]) -> [[OCRLine]] {
        let sorted = lines.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var groups: [[OCRLine]] = []
        for line in sorted {
            if var last = groups.last, let reference = last.first,
               verticalOverlap(line.boundingBox, reference.boundingBox) {
                last.append(line)
                groups[groups.count - 1] = last.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            } else {
                groups.append([line])
            }
        }
        return groups
    }

    private static func verticalOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        let limit = min(a.height, b.height) * 0.45
        return overlap >= limit
    }

    // MARK: - 列归属

    private static func nearestColumn(for box: CGRect, starts: [CGFloat], ends: [CGFloat]) -> Int {
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for index in starts.indices {
            let center = (starts[index] + ends[index]) / 2
            let distance = abs(box.midX - center)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    private static func rowIsAligned(_ cells: [OCRLine], starts: [CGFloat]) -> Bool {
        guard cells.count == starts.count else { return false }
        for (index, cell) in cells.enumerated() {
            let height = max(cell.boundingBox.height, 0.0001)
            if abs(cell.boundingBox.minX - starts[index]) > height * 1.2 { return false }
        }
        return true
    }

    // MARK: - 跨列

    /// 一行格子数少于列数时，用「左沿落在哪一列」判断每个格子占了几列：
    /// 跨列表头常常左对齐，按宽度判断会漏，按左沿 + 下一格左沿才能稳定切出来。
    private static func spanRanges(for cells: [OCRLine], starts: [CGFloat], ends: [CGFloat],
                                   columnCount: Int) -> [ClosedRange<Int>]? {
        let sorted = cells.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
        var ranges: [ClosedRange<Int>] = []
        for (index, cell) in sorted.enumerated() {
            let tolerance = max(cell.boundingBox.height * 0.5, 0.004)
            guard let start = columnIndex(forX: cell.boundingBox.minX + tolerance, starts: starts) else { return nil }
            let end: Int
            if index + 1 < sorted.count {
                let nextX = sorted[index + 1].boundingBox.minX + tolerance
                guard let next = columnIndex(forX: nextX, starts: starts), next > start else { return nil }
                end = next - 1
            } else {
                end = columnCount - 1
            }
            guard end >= start else { return nil }
            ranges.append(start...end)
        }
        guard ranges.first?.lowerBound == 0, ranges.last?.upperBound == columnCount - 1 else { return nil }
        return ranges
    }

    /// 点落在哪一列：返回最后一个「左沿不超过该点」的列
    private static func columnIndex(forX x: CGFloat, starts: [CGFloat]) -> Int? {
        var result: Int?
        for (index, start) in starts.enumerated() where start <= x {
            result = index
        }
        return result
    }

    // MARK: - 分隔线

    /// 只给内部分隔线：文字块外侧的边界不可靠（单元格留白未知），不假装知道表格外框
    private static func dividers(lefts: [CGFloat], rights: [CGFloat]) -> [CGFloat] {
        guard lefts.count > 1 else { return [] }
        var result: [CGFloat] = []
        for index in 1..<lefts.count {
            result.append((rights[index - 1] + lefts[index]) / 2)
        }
        return result
    }

    /// 行分隔线同理，只取相邻两行文字空隙的中点
    private static func rowDividers(_ groups: [[OCRLine]]) -> [CGFloat] {
        let tops = groups.compactMap { $0.map(\.boundingBox.maxY).max() }
        let bottoms = groups.compactMap { $0.map(\.boundingBox.minY).min() }
        guard tops.count == groups.count, bottoms.count == groups.count, groups.count > 1 else { return [] }
        var result: [CGFloat] = []
        for index in 1..<groups.count {
            result.append((bottoms[index - 1] + tops[index]) / 2)
        }
        return result
    }

    // MARK: - 小工具

    private static func mode(of values: [Int]) -> Int {
        var counts: [Int: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        return counts.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value < rhs.value
        }?.key ?? 0
    }

    private static func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
