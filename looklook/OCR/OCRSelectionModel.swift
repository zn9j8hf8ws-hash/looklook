import CoreGraphics
import Foundation

/// 图片选字的几何与文本模型：把 OCR 的归一化行/字框变成“可以按字符命中和取文本”的结构。
///
/// 全部计算都在归一化图像坐标（原点左下、y 向上，和 Vision 一致）里做，
/// 只有绘制时才由视图换算成 AppKit 坐标——两边各转一次比中途混用两套坐标安全。
struct OCRSelectionModel {

    struct Char: Equatable {
        let character: Character
        /// 归一化图像坐标；换行符是零尺寸，只占文本位置、不参与命中
        let rect: CGRect
        let lineIndex: Int
    }

    let chars: [Char]
    let lineBoxes: [CGRect]
    /// 整段文字（含行间换行符）
    let text: String
    /// 列带（归一化 x 区间）与每个字归属的列；只有一个列带时等于「不分列」
    let columns: [ClosedRange<CGFloat>]
    private let columnOfChar: [Int]

    init(result: OCRResult) {
        var chars: [Char] = []
        var boxes: [CGRect] = []
        for (lineIndex, line) in result.lines.enumerated() {
            boxes.append(line.boundingBox)
            let characters = Array(line.text)
            if line.charBoxes.count == characters.count {
                for (offset, character) in characters.enumerated() {
                    chars.append(Char(character: character, rect: line.charBoxes[offset], lineIndex: lineIndex))
                }
            } else {
                // 引擎没给逐字框：整行当一个可选单元。宁可粗，也不按比例假造字框。
                chars.append(Char(character: "\u{0}", rect: line.boundingBox, lineIndex: lineIndex))
            }
            if lineIndex < result.lines.count - 1 {
                // 换行：贴在行框右下角，零尺寸
                let rect = CGRect(x: line.boundingBox.maxX, y: line.boundingBox.minY, width: 0, height: 0)
                chars.append(Char(character: "\n", rect: rect, lineIndex: lineIndex))
            }
        }
        // 整行单元（占位符）在拼全文时替换成行原文
        var text = ""
        for item in chars {
            if item.character == "\u{0}" {
                if result.lines.indices.contains(item.lineIndex) {
                    text += result.lines[item.lineIndex].text
                }
            } else {
                text.append(item.character)
            }
        }
        self.chars = chars
        self.lineBoxes = boxes
        self.lineTexts = result.lines.map(\.text)
        self.text = text
        let columns = Self.detectColumns(chars: chars, lineCount: result.lines.count)
        self.columns = columns
        self.columnOfChar = chars.map { item in
            guard item.rect.width > 0, columns.count > 1 else { return -1 }
            let center = item.rect.midX
            return columns.firstIndex { $0.contains(center) } ?? -1
        }
    }

    // MARK: - 列

    /// 把全图字框投影到 x 轴，按「被多少行覆盖」找竖直空白，据此切列。
    ///
    /// 不用「有没有字」当判据：表格顶部的标题行常常横跨整行，一旦按有无字算，
    /// 所有列缝都被那一行糊死，整页塌成一列（0.4.3 前的实拍就是这样）。
    /// 也不用「字框区间直接求并集」：单元格文字溢到邻列时会链式合并，同样塌成一列。
    static func detectColumns(chars: [Char], lineCount: Int) -> [ClosedRange<CGFloat>] {
        let bins = 256
        var coverage = [Set<Int>](repeating: [], count: bins)
        var anyInk = false
        for item in chars where item.rect.width > 0 && item.rect.height > 0 {
            anyInk = true
            let lower = max(0, Int(item.rect.minX * CGFloat(bins)))
            let upper = min(bins - 1, Int(item.rect.maxX * CGFloat(bins)))
            guard lower <= upper else { continue }
            for bin in lower...upper { coverage[bin].insert(item.lineIndex) }
        }
        guard anyInk, lineCount >= 3 else { return [0...1] }

        // 走得通的行数阈值：只有一两行跨过去的位置仍算列缝
        let allowed = max(1, Int(Double(lineCount) * 0.05))
        let free = coverage.map { $0.count <= allowed }

        var gutters: [ClosedRange<Int>] = []
        var bin = 0
        while bin < bins {
            if free[bin] {
                let start = bin
                while bin < bins, free[bin] { bin += 1 }
                // 窄缝是字间空白，不是列缝
                if bin - start >= bins * 1 / 100 { gutters.append(start...(bin - 1)) }
            } else {
                bin += 1
            }
        }
        guard !gutters.isEmpty else { return [0...1] }

        var columns: [ClosedRange<CGFloat>] = []
        var edge: CGFloat = 0
        for gutter in gutters {
            let start = CGFloat(gutter.lowerBound) / CGFloat(bins)
            if start - edge >= 0.01 { columns.append(edge...start) }
            edge = CGFloat(gutter.upperBound + 1) / CGFloat(bins)
        }
        if 1 - edge >= 0.01 { columns.append(edge...1) }
        return columns.isEmpty ? [0...1] : columns
    }

    /// 某个字所属的列（-1 = 不属于任何列，比如换行符）
    func column(of index: Int) -> Int {
        columnOfChar.indices.contains(index) ? columnOfChar[index] : -1
    }

    /// 竖向拖动时锚点所在列；横向拖动（左右位移大于上下）或只有一列返回 nil，按线性区间选。
    ///
    /// 判据用**指针位移**而不是两个字的中心距：同一列里往下拖，末字往往远在行的右边，
    /// 用字距判会把竖向拖动误判成横向（自检里就是这么翻的车）。
    func selectionColumn(anchor: Int, from start: CGPoint, to end: CGPoint) -> Int? {
        guard columns.count > 1, chars.indices.contains(anchor) else { return nil }
        guard abs(end.y - start.y) > abs(end.x - start.x) else { return nil }
        let column = columnOfChar[anchor]
        return column >= 0 ? column : nil
    }

    /// 区间里真正该选中的字符序号：给了列就只留该列，并只保留「该行有字被选中」的换行
    private func indices(in range: ClosedRange<Int>, column: Int?) -> [Int] {
        guard let column, columns.count > 1 else { return Array(range) }
        var keptLines = Set<Int>()
        for index in range where chars.indices.contains(index) {
            let item = chars[index]
            guard item.character != "\n", columnOfChar[index] == column else { continue }
            keptLines.insert(item.lineIndex)
        }
        var output: [Int] = []
        for index in range where chars.indices.contains(index) {
            let item = chars[index]
            if item.character == "\n" {
                if keptLines.contains(item.lineIndex) { output.append(index) }
            } else if columnOfChar[index] == column {
                output.append(index)
            }
        }
        return output
    }

    private let lineTexts: [String]

    /// 只读：某行的原文（自检与外部定位用）
    func lineText(at line: Int) -> String? {
        lineTexts.indices.contains(line) ? lineTexts[line] : nil
    }

    // MARK: - 命中

    /// 点（归一化）落在哪个字符上；落在行间空白但纵向属于某行时，取该行最近的字符
    func characterIndex(at point: CGPoint, tolerance: CGFloat = 0.004) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, item) in chars.enumerated() where item.rect.width > 0 && item.rect.height > 0 {
            let rect = item.rect.insetBy(dx: -tolerance, dy: -tolerance)
            if rect.contains(point) {
                let distance = abs(item.rect.midX - point.x)
                if best == nil || distance < best!.distance {
                    best = (index, distance)
                }
            }
        }
        if let best { return best.index }

        // 纵向命中行、横向在空白处：吸附到该行最近的字，拖选更顺
        var nearest: (index: Int, distance: CGFloat)?
        for (index, item) in chars.enumerated() where item.rect.width > 0 && item.rect.height > 0 {
            let verticalPadding = item.rect.height * 0.6
            guard point.y >= item.rect.minY - verticalPadding,
                  point.y <= item.rect.maxY + verticalPadding else { continue }
            let distance = abs(item.rect.midX - point.x)
            if nearest == nil || distance < nearest!.distance {
                nearest = (index, distance)
            }
        }
        return nearest?.index
    }

    // MARK: - 选区

    func selectedRange(anchor: Int, current: Int) -> ClosedRange<Int> {
        min(anchor, current)...max(anchor, current)
    }

    /// 选中内容；整行单元（占位符）会替换成行原文，跨行时保留换行
    func text(in range: ClosedRange<Int>, column: Int? = nil) -> String {
        var output = ""
        for index in indices(in: range, column: column) {
            let item = chars[index]
            if item.character == "\u{0}" {
                if lineTexts.indices.contains(item.lineIndex) {
                    output += lineTexts[item.lineIndex]
                }
            } else {
                output.append(item.character)
            }
        }
        return output
    }

    /// 复制用文本：把被容器宽度折出来的软换行拼回段落。
    ///
    /// 只有同时满足这三条，行尾的换行才算软换行、才拼起来：
    /// 1. 下一行紧邻，且选区当前行选到了行尾、下一行从行首开始；
    /// 2. 两行间距不超过行高 0.8 倍（段落之间会更大）；
    /// 3. 当前行右边缘贴着整块文字的右边缘（说明它顶到了容器宽度，是被折行的）。
    /// 中文之间直接相接，拉丁字符之间补一个空格；真正的段落换行原样保留。
    func reflowedText(in range: ClosedRange<Int>, column: Int? = nil) -> String {
        paragraphs(in: range, column: column).joined(separator: "\n")
    }

    /// 把选区切成段落：段内软换行拼回一句，段与段之间断开。
    ///
    /// 翻译按段送出去——整段一次比逐行一次译得准（有上下文、不会把半句当整句），
    /// 调用次数也少；回填时按段对齐，屏幕上就是“一段原文、一段译文”交替。
    func paragraphs(in range: ClosedRange<Int>, column: Int? = nil) -> [String] {
        let segments = lineSegments(in: range, column: column)
        guard let first = segments.first else { return [] }
        guard segments.count > 1 else { return [first.text] }
        // 有列约束时，“整块文字的右边缘”只能按这一列算：全图取 max 会拿到最右一列的边，
        // 表格里本列的折行就永远判不成软换行，复制出来仍是硬换行。
        let blockRight: CGFloat
        if column != nil {
            blockRight = segments.compactMap { box(ofLine: $0.line)?.maxX }.max() ?? 0
        } else {
            blockRight = lineBoxes.map(\.maxX).max() ?? 0
        }

        var output: [String] = [first.text]
        for index in 1..<segments.count {
            let previous = segments[index - 1]
            let current = segments[index]
            let joined: Bool
            if let previousBox = box(ofLine: previous.line),
               let currentBox = box(ofLine: current.line) {
                joined = isSoftWrap(previous: previous, previousBox: previousBox,
                                    current: current, currentBox: currentBox,
                                    blockRight: blockRight)
            } else {
                joined = false
            }
            if joined {
                if joinedNeedsSpace(previous.text, current.text) {
                    output[output.count - 1] += " "
                }
                output[output.count - 1] += current.text
            } else {
                output.append(current.text)
            }
        }
        return output
    }

    private struct LineSegment {
        let line: Int
        let start: Int
        let end: Int
        let text: String
    }

    /// 把字符区间切成“每一行选了哪一段”
    private func lineSegments(in range: ClosedRange<Int>, column: Int? = nil) -> [LineSegment] {
        var segments: [LineSegment] = []
        var current: (line: Int, start: Int, end: Int, text: String)?
        // 每个字符在它自己那一行里的偏移：选区可能从行中开始，偏移不能按“已遍历字符数”算
        var lineOffsets: [Int: Int] = [:]
        var charOffsets = [Int](repeating: 0, count: chars.count)
        for (index, item) in chars.enumerated() {
            let offset = lineOffsets[item.lineIndex] ?? 0
            charOffsets[index] = offset
            if item.character != "\n" {
                lineOffsets[item.lineIndex] = item.character == "\u{0}"
                    ? (lineTexts.indices.contains(item.lineIndex) ? lineTexts[item.lineIndex].count : offset + 1)
                    : offset + 1
            }
        }

        func close() {
            if let item = current { segments.append(LineSegment(line: item.line, start: item.start, end: item.end, text: item.text)) }
            current = nil
        }

        for index in indices(in: range, column: column) {
            let item = chars[index]
            if item.character == "\n" {
                close()
                continue
            }
            let offset = charOffsets[index]
            if item.character == "\u{0}" {
                // 无逐字框的整行单元：整行原文，偏移按整行算
                let length = lineTexts.indices.contains(item.lineIndex) ? lineTexts[item.lineIndex].count : 0
                if var open = current, open.line == item.lineIndex {
                    open.end = max(open.end, length)
                    current = open
                } else {
                    close()
                    current = (item.lineIndex, 0, length, lineTexts.indices.contains(item.lineIndex) ? lineTexts[item.lineIndex] : "")
                }

            } else {
                if var open = current, open.line == item.lineIndex {
                    open.text.append(item.character)
                    open.end = offset + 1
                    current = open
                } else {
                    close()
                    current = (item.lineIndex, offset, offset + 1, String(item.character))
                }

            }
        }
        close()
        return segments
    }

    private func box(ofLine line: Int) -> CGRect? {
        lineBoxes.indices.contains(line) ? lineBoxes[line] : nil
    }

    private func isSoftWrap(previous: LineSegment, previousBox: CGRect,
                            current: LineSegment, currentBox: CGRect,
                            blockRight: CGFloat) -> Bool {
        guard current.line == previous.line + 1 else { return false }
        guard lineTexts.indices.contains(previous.line) else { return false }
        guard previous.end >= lineTexts[previous.line].count else { return false }
        guard current.start == 0 else { return false }
        let height = max(previousBox.height, 0.0001)
        guard previousBox.minY - currentBox.maxY <= height * 0.8 else { return false }
        return previousBox.maxX >= blockRight - height * 0.9
    }

    /// 中文/中文标点相接不留空格；两侧都是拉丁字符时留一个空格
    private func joinedNeedsSpace(_ previous: String, _ current: String) -> Bool {
        guard let tail = previous.last, let head = current.first else { return false }
        if isCJK(tail) || isCJK(head) { return false }
        if previous.hasSuffix(" ") || current.hasPrefix(" ") { return false }
        return true
    }

    private func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        switch scalar.value {
        case 0x2E80...0x2EFF, 0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF,
             0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    /// 选区在每一行里的连续矩形（合并成一段，避免逐字描边闪烁）
    func rects(in range: ClosedRange<Int>, column: Int? = nil) -> [CGRect] {
        var result: [CGRect] = []
        var currentLine: Int?
        var union: CGRect = .null
        for index in indices(in: range, column: column) {
            let item = chars[index]
            guard item.rect.width > 0, item.rect.height > 0 else { continue }
            if currentLine == item.lineIndex {
                union = union.union(item.rect)
            } else {
                if !union.isNull { result.append(union) }
                currentLine = item.lineIndex
                union = item.rect
            }
        }
        if !union.isNull { result.append(union) }
        return result
    }

    /// 命中的行框，用于悬停提示
    func lineBox(at index: Int) -> CGRect? {
        guard chars.indices.contains(index) else { return nil }
        let line = chars[index].lineIndex
        return lineBoxes.indices.contains(line) ? lineBoxes[line] : nil
    }
}
