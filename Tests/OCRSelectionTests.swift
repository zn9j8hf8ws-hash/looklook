import AppKit
import XCTest
@testable import looklook

/// 图片选字：逐字框、命中、跨行选区、复制文本、退化到整行的行为
final class OCRSelectionTests: XCTestCase {

    private func line(_ text: String, boxes: [CGRect], y: CGFloat = 0.6) -> OCRLine {
        OCRLine(text: text, confidence: 0.9,
                boundingBox: CGRect(x: 0.1, y: y, width: 0.5, height: 0.08),
                charBoxes: boxes)
    }

    private func synthetic(_ lines: [OCRLine]) -> OCRResult {
        OCRResult(text: lines.map(\.text).joined(separator: "\n"),
                  lines: lines, languages: ["zh-Hans"], duration: 0.1,
                  imageSize: CGSize(width: 900, height: 300))
    }

    private func boxes(_ count: Int, startX: CGFloat = 0.1, y: CGFloat = 0.6) -> [CGRect] {
        (0..<count).map { CGRect(x: startX + CGFloat($0) * 0.05, y: y, width: 0.045, height: 0.08) }
    }

    // MARK: - 文本与选区

    func testPartialChineseSelectionCopiesExactCharacters() {
        let model = OCRSelectionModel(result: synthetic([line("文字识别测试", boxes: boxes(6))]))
        XCTAssertEqual(model.text, "文字识别测试")
        // 选「识别」两个字（第 3、4 个字）
        XCTAssertEqual(model.text(in: 2...3), "识别")
        XCTAssertEqual(model.text(in: 0...0), "文")
        XCTAssertEqual(model.text(in: 5...5), "试")
    }

    func testCrossLineSelectionIncludesNewline() {
        let model = OCRSelectionModel(result: synthetic([
            line("ab", boxes: boxes(2), y: 0.7),
            line("cde", boxes: boxes(3), y: 0.5)
        ]))
        // chars: a b \n c d e
        XCTAssertEqual(model.chars.count, 6)
        XCTAssertEqual(model.text(in: 1...3), "b\nc")
        XCTAssertEqual(model.text(in: 0...5), "ab\ncde")
    }

    func testRectsAreMergedPerLine() {
        let model = OCRSelectionModel(result: synthetic([
            line("ab", boxes: boxes(2), y: 0.7),
            line("cde", boxes: boxes(3), y: 0.5)
        ]))
        XCTAssertEqual(model.rects(in: 0...1).count, 1, "同一行应合并成一段")
        XCTAssertEqual(model.rects(in: 1...3).count, 2, "跨行应分成两段")
    }

    func testHitTestingReturnsCharacterUnderPoint() {
        let model = OCRSelectionModel(result: synthetic([line("文字识别测试", boxes: boxes(6))]))
        let third = model.chars[2].rect
        let hit = model.characterIndex(at: CGPoint(x: third.midX, y: third.midY))
        XCTAssertEqual(hit, 2)
        XCTAssertEqual(model.text(in: (hit ?? 0)...(hit ?? 0)), "识")
    }

    func testHitTestingSnapsWithinLineBlankSpace() {
        let model = OCRSelectionModel(result: synthetic([line("ab", boxes: boxes(2))]))
        // 行内但落在两个字之间偏右的位置
        let point = CGPoint(x: model.chars[1].rect.midX + 0.03, y: model.chars[1].rect.midY)
        XCTAssertEqual(model.characterIndex(at: point), 1)
    }

    /// 引擎不给逐字框时必须退化成整行可选，文本依然完整，且绝不按比例假造字框
    func testFallbackToLineGranularityKeepsTextIntact() {
        let model = OCRSelectionModel(result: synthetic([
            line("整行一", boxes: []),
            line("整行二", boxes: [])
        ]))
        XCTAssertEqual(model.text, "整行一\n整行二")
        XCTAssertEqual(model.chars.filter { $0.rect.width > 0 }.count, 2, "每行只应有一个可选单元")
        XCTAssertEqual(model.text(in: 0...0), "整行一")
        XCTAssertEqual(model.text(in: 2...2), "整行二")
    }

    // MARK: - 真实识别结果

    private func fixture(_ name: String) throws -> CGImage {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let url = base.appendingPathComponent("Fixtures/ocr/\(name).png")
        let image = try XCTUnwrap(NSImage(contentsOf: url))
        return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    func testVisionProvidesCharacterBoxesForEveryCharacter() async throws {
        for name in ["zh", "en", "mixed"] {
            let result = try await VisionOCRProvider().recognize(image: try fixture(name), options: OCROptions())
            for line in result.lines {
                XCTAssertEqual(line.charBoxes.count, line.text.count,
                               "\(name) 行「\(line.text)」的逐字框数量必须与字符数一致")
                for box in line.charBoxes {
                    XCTAssertTrue(box.minX >= -0.01 && box.maxX <= 1.01, "框必须在归一化图像范围内")
                    XCTAssertTrue(box.minY >= -0.01 && box.maxY <= 1.01)
                }
            }
        }
    }

    func testRealChineseLineSelectionCopiesSubstring() async throws {
        let result = try await VisionOCRProvider().recognize(image: try fixture("zh"), options: OCROptions())
        let model = OCRSelectionModel(result: result)
        XCTAssertTrue(model.text.hasPrefix("文字识别测试"))
        // 前两个字
        XCTAssertEqual(model.text(in: 0...1), "文字")
        // 命中第一行第一个字
        let first = model.chars[0].rect
        XCTAssertEqual(model.characterIndex(at: CGPoint(x: first.midX, y: first.midY)), 0)
    }

    func testRealMixedLineNumbersSelectable() async throws {
        let result = try await VisionOCRProvider().recognize(image: try fixture("mixed"), options: OCROptions())
        let model = OCRSelectionModel(result: result)
        let chars = Array(model.text)
        // 找到日期里的 "1204" 并验证能精确取出来
        guard let start = model.text.range(of: "2026") else {
            return XCTFail("实际识别文本：\(model.text)")
        }
        let offset = model.text.distance(from: model.text.startIndex, to: start.lowerBound)
        let range = offset...(offset + 8)   // 2026-1204 共 9 个字符
        XCTAssertEqual(model.text(in: range), "2026-1204")
        XCTAssertGreaterThan(chars.count, 10)
    }
}
