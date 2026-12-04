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
    }

    private let lineTexts: [String]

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
    func text(in range: ClosedRange<Int>) -> String {
        var output = ""
        for index in range where chars.indices.contains(index) {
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

    /// 选区在每一行里的连续矩形（合并成一段，避免逐字描边闪烁）
    func rects(in range: ClosedRange<Int>) -> [CGRect] {
        var result: [CGRect] = []
        var currentLine: Int?
        var union: CGRect = .null
        for index in range where chars.indices.contains(index) {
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
