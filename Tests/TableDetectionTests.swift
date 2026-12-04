import CoreGraphics
import XCTest
@testable import looklook

/// 表格候选结构推断：规则表格要还原、段落和列表要被拒、参差行要报警告。
final class TableDetectionTests: XCTestCase {

    private func line(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat = 0.06) -> OCRLine {
        OCRLine(text: text, confidence: 0.9,
                boundingBox: CGRect(x: x, y: y, width: width, height: height))
    }

    private func result(_ lines: [OCRLine]) -> OCRResult {
        OCRResult(text: lines.map(\.text).joined(separator: "\n"), lines: lines,
                  languages: ["zh-Hans"], duration: 0.1,
                  imageSize: CGSize(width: 1600, height: 900))
    }

    /// 3×3 规则表格：行列、文本、置信度都要对
    func testRuleTableDetected() throws {
        let lines = [
            line("商品", x: 0.05, y: 0.80, width: 0.20), line("单价", x: 0.35, y: 0.80, width: 0.20), line("数量", x: 0.65, y: 0.80, width: 0.20),
            line("电脑桌", x: 0.05, y: 0.60, width: 0.20), line("660.00", x: 0.35, y: 0.60, width: 0.20), line("45", x: 0.65, y: 0.60, width: 0.20),
            line("办公椅", x: 0.05, y: 0.40, width: 0.20), line("320.00", x: 0.35, y: 0.40, width: 0.20), line("12", x: 0.65, y: 0.40, width: 0.20),
        ]
        let table = try XCTUnwrap(TableDetector.detect(from: result(lines)))
        XCTAssertEqual(table.rows, [["商品", "单价", "数量"], ["电脑桌", "660.00", "45"], ["办公椅", "320.00", "12"]])
        XCTAssertEqual(table.confidence, 1.0, accuracy: 0.001)
        XCTAssertTrue(table.warnings.isEmpty)
        XCTAssertFalse(table.isLowConfidence)
    }

    /// 普通段落（每行只有一块文字）不是表格
    func testParagraphRejected() {
        let lines = [
            line("这是第一行普通文字内容", x: 0.05, y: 0.80, width: 0.85),
            line("这是第二行普通文字内容", x: 0.05, y: 0.60, width: 0.85),
            line("这是第三行普通文字内容", x: 0.05, y: 0.40, width: 0.85),
        ]
        XCTAssertNil(TableDetector.detect(from: result(lines)))
    }

    /// 两列表中栏（左标题右值）应当被当成 2 列表格
    func testTwoColumnKeyValueDetected() throws {
        let lines = [
            line("订单号", x: 0.05, y: 0.75, width: 0.15), line("DD26120415094520", x: 0.45, y: 0.75, width: 0.35),
            line("采购人", x: 0.05, y: 0.55, width: 0.15), line("张颖", x: 0.45, y: 0.55, width: 0.10),
            line("总金额", x: 0.05, y: 0.35, width: 0.15), line("29700.00", x: 0.45, y: 0.35, width: 0.15),
        ]
        let table = try XCTUnwrap(TableDetector.detect(from: result(lines)))
        XCTAssertEqual(table.columnCount, 2)
        XCTAssertEqual(table.rows.count, 3)
        XCTAssertEqual(table.rows[0], ["订单号", "DD26120415094520"])
    }

    /// 合并表头：第一行跨前两列，文字只放左上角，且不报警
    func testMergedHeaderSpanDetected() throws {
        let lines = [
            line("订单信息", x: 0.05, y: 0.80, width: 0.18),
            line("状态", x: 0.70, y: 0.80, width: 0.10),
            line("订单号", x: 0.05, y: 0.62, width: 0.10), line("金额", x: 0.38, y: 0.62, width: 0.10), line("状态", x: 0.70, y: 0.62, width: 0.10),
            line("DD26120415", x: 0.05, y: 0.42, width: 0.22), line("29700.00", x: 0.38, y: 0.42, width: 0.18), line("待发货", x: 0.70, y: 0.42, width: 0.10),
        ]
        let table = try XCTUnwrap(TableDetector.detect(from: result(lines)))
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.rows.first, ["订单信息", "", "状态"])
        XCTAssertEqual(table.spans, [TableSpan(rows: 0...0, columns: 0...1)])
        XCTAssertEqual(table.confidence, 1.0, accuracy: 0.001)
        XCTAssertTrue(table.warnings.isEmpty)
    }

    /// 有行少一格：仍然出表格，但必须给出警告、置信度下降
    func testRaggedRowWarns() throws {
        let lines = [
            line("A", x: 0.05, y: 0.80, width: 0.2), line("B", x: 0.35, y: 0.80, width: 0.2), line("C", x: 0.65, y: 0.80, width: 0.2),
            line("D", x: 0.05, y: 0.60, width: 0.2), line("E", x: 0.35, y: 0.60, width: 0.2),
            line("F", x: 0.05, y: 0.40, width: 0.2), line("G", x: 0.35, y: 0.40, width: 0.2), line("H", x: 0.65, y: 0.40, width: 0.2),
        ]
        let table = try XCTUnwrap(TableDetector.detect(from: result(lines)))
        XCTAssertEqual(table.rows[1], ["D", "E", ""])
        XCTAssertFalse(table.warnings.isEmpty)
        XCTAssertLessThan(table.confidence, 1.0)
    }

    /// 一列文字（如名单）不是表格
    func testSingleColumnRejected() {
        let lines = [
            line("张三", x: 0.05, y: 0.80, width: 0.10),
            line("李四", x: 0.05, y: 0.60, width: 0.10),
            line("王五", x: 0.05, y: 0.40, width: 0.10),
        ]
        XCTAssertNil(TableDetector.detect(from: result(lines)))
    }

    /// TSV：制表符和换行会破坏结构，必须压成空格
    func testTSVEscapesCells() {
        let table = TableGrid(rows: [["a\nb", "c\td"], ["e", "f"]],
                              confidence: 1, warnings: [], columnDividers: [0.5], rowDividers: [0.5])
        XCTAssertEqual(table.tsv(), "a b\tc d\ne\tf")
        XCTAssertEqual(table.tsv(rowRange: 0...0, columnRange: 1...1), "c d")
    }
}
