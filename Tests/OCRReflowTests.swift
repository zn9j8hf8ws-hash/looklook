import CoreGraphics
import XCTest
@testable import looklook

/// 复制时的软换行重排：被容器折行的文字拼回段落，真段落保留换行。
final class OCRReflowTests: XCTestCase {

    /// 造一行：字框按字符数均分，只为让索引能逐字取；几何判断只看行框。
    private func line(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat = 0.1) -> OCRLine {
        let characters = Array(text)
        let step = characters.isEmpty ? width : width / CGFloat(characters.count)
        let boxes = characters.indices.map {
            CGRect(x: x + CGFloat($0) * step, y: y, width: step, height: height)
        }
        return OCRLine(text: text, confidence: 1,
                       boundingBox: CGRect(x: x, y: y, width: width, height: height),
                       charBoxes: boxes)
    }

    private func result(_ lines: [OCRLine]) -> OCRResult {
        OCRResult(text: lines.map(\.text).joined(separator: "\n"), lines: lines,
                  languages: ["zh-Hans", "en-US"], duration: 0.1,
                  imageSize: CGSize(width: 1600, height: 900))
    }

    private func model(_ lines: [OCRLine]) -> OCRSelectionModel {
        OCRSelectionModel(result: result(lines))
    }

    private func all(_ model: OCRSelectionModel) -> String {
        model.reflowedText(in: 0...(model.chars.count - 1))
    }

    /// 中文被容器折行：拼成一句，中间不插空格、不留换行
    func testChineseSoftWrapJoinsWithoutSpace() {
        let m = model([
            line("调整选区重新触发，2可以，3可以，4可以，5不需要在乎安全事", x: 0, y: 0.5, width: 0.9),
            line("用，", x: 0, y: 0.38, width: 0.05),
        ])
        XCTAssertEqual(all(m).contains("\n"), false, "软换行不应该保留")
        XCTAssertEqual(all(m).contains(" ") , false, "中文之间不应该插空格")
        XCTAssertTrue(all(m).hasSuffix("安全事用，"))
    }

    /// 英文折行：拼接处补一个空格，不出现双空格
    func testEnglishSoftWrapJoinsWithSingleSpace() {
        let m = model([
            line("The quick brown fox jumps over", x: 0.05, y: 0.5, width: 0.9),
            line("the lazy dog.", x: 0.05, y: 0.38, width: 0.2),
        ])
        XCTAssertEqual(all(m), "The quick brown fox jumps over the lazy dog.")
    }

    /// 段落间距大：保留换行，不当成折行
    func testParagraphGapKeepsNewline() {
        let m = model([
            line("第一段最后一行顶到右边", x: 0, y: 0.6, width: 0.9),
            line("第二段从新的一行开始", x: 0, y: 0.25, width: 0.9),
        ])
        XCTAssertTrue(all(m).contains("\n"))
    }

    /// 前一行没有顶到右边缘（标题、列表项）：保留换行
    func testShortLineKeepsNewline() {
        let m = model([
            line("一、标题", x: 0, y: 0.5, width: 0.3),
            line("正文内容接着写在这里", x: 0, y: 0.38, width: 0.9),
            line("正文第二行顶到右边缘继续写下去", x: 0, y: 0.26, width: 0.9),
        ])
        let text = all(m)
        XCTAssertTrue(text.hasPrefix("一、标题\n"))
    }

    /// 从行中开始选、跨到下一行：仍然拼成一段
    func testSelectionStartingMidLineStillMerges() {
        let m = model([
            line("abcdef", x: 0, y: 0.5, width: 0.9),
            line("ghijkl", x: 0, y: 0.38, width: 0.9),
        ])
        XCTAssertEqual(m.reflowedText(in: 2...12), "cdef ghijkl")
    }

    /// 只选到行中就结束：不引入下一行
    func testSelectionEndingMidLineStaysSingleLine() {
        let m = model([
            line("abcdef", x: 0, y: 0.5, width: 0.9),
            line("ghijkl", x: 0, y: 0.38, width: 0.9),
        ])
        XCTAssertEqual(m.reflowedText(in: 0...3), "abcd")
    }

    /// 中文与数字相接：不插空格
    func testChineseToNumberNoSpace() {
        let m = model([
            line("总金额", x: 0, y: 0.5, width: 0.9),
            line("128.00", x: 0, y: 0.38, width: 0.2),
        ])
        XCTAssertEqual(all(m), "总金额128.00")
    }

    /// 跨行拖选中的一段（不从头开始）：直接返回该段原文，不拼
    func testSingleLineSelectionUnchanged() {
        let m = model([line("abcdef", x: 0, y: 0.5, width: 0.9)])
        XCTAssertEqual(m.reflowedText(in: 2...4), "cde")
    }
}
