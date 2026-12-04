import AppKit
import XCTest
@testable import looklook

/// OCR：固定样本集识别、行序、指纹、元数据可序列化
final class OCRTests: XCTestCase {

    private func fixture(_ name: String) throws -> CGImage {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let url = base.appendingPathComponent("Fixtures/ocr/\(name).png")
        let image = try XCTUnwrap(NSImage(contentsOf: url))
        return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    func testChineseSample() async throws {
        let result = try await VisionOCRProvider().recognize(image: try fixture("zh"), options: OCROptions())
        XCTAssertTrue(result.text.contains("文字识别"), "实际：\(result.text)")
        XCTAssertTrue(result.text.contains("第二行"), "实际：\(result.text)")
        XCTAssertGreaterThanOrEqual(result.lines.count, 2)
        XCTAssertGreaterThan(result.duration, 0)
    }

    func testEnglishSample() async throws {
        let result = try await VisionOCRProvider().recognize(image: try fixture("en"), options: OCROptions())
        XCTAssertTrue(result.text.contains("Hello"), "实际：\(result.text)")
        XCTAssertTrue(result.text.contains("LookLook"), "实际：\(result.text)")
        XCTAssertTrue(result.text.contains("2026"), "实际：\(result.text)")
    }

    func testMixedSample() async throws {
        let result = try await VisionOCRProvider().recognize(image: try fixture("mixed"), options: OCROptions())
        XCTAssertTrue(result.text.contains("订单号"), "实际：\(result.text)")
        XCTAssertTrue(result.text.contains("2026-1204"), "实际：\(result.text)")
        XCTAssertTrue(result.text.contains("128"), "实际：\(result.text)")
    }

    /// 行必须按“从上到下、从左到右”排，vision 的 y 轴向上
    func testLinesAreSortedTopDown() async throws {
        let result = try await VisionOCRProvider().recognize(image: try fixture("zh"), options: OCROptions())
        let mids = result.lines.map(\.boundingBox.midY)
        XCTAssertEqual(mids, mids.sorted(by: >), "行序必须自上而下")
    }

    /// 纯色图没有文字，必须抛 noText 而不是返回空串
    func testBlankImageThrowsNoText() async throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        let blank = try XCTUnwrap(ctx.makeImage())
        do {
            _ = try await VisionOCRProvider().recognize(image: blank, options: OCROptions())
            XCTFail("空白图不应该识别出内容")
        } catch OCRError.noText {
            // 预期
        } catch {
            XCTFail("应抛 noText，实际：\(error)")
        }
    }

    func testFingerprintStableAndDiscriminating() throws {
        let a = OCRMetadataStore.fingerprint(of: try fixture("zh"))
        let b = OCRMetadataStore.fingerprint(of: try fixture("zh"))
        let c = OCRMetadataStore.fingerprint(of: try fixture("en"))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(a.count, 32)
    }

    func testRecordEncodesAllRequiredFields() throws {
        let record = OCRRecord(id: "x", createdAt: Date(timeIntervalSince1970: 0),
                               imageFingerprint: "abc", pixelWidth: 900, pixelHeight: 300,
                               pointWidth: 450, pointHeight: 150,
                               languages: ["zh-Hans"], accurate: true, duration: 0.2,
                               lineCount: 1, text: "文字",
                               lines: [OCRLine(text: "文字", confidence: 0.9,
                                               boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1))])
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(OCRRecord.self, from: data)
        XCTAssertEqual(decoded.text, "文字")
        XCTAssertEqual(decoded.lines.count, 1)
        XCTAssertEqual(decoded.pixelWidth, 900)
    }
}
