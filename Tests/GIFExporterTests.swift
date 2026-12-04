import XCTest
import AppKit
@testable import looklook

final class GIFExporterTests: XCTestCase {

    private func makeImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.systemRed.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func testScaledCapsWidthKeepingAspect() {
        let source = makeImage(width: 960, height: 640)
        let output = GIFExporter.scaled(source, maxWidth: 360)
        XCTAssertEqual(output.width, 360)
        XCTAssertEqual(output.height, 240)
    }

    func testScaledLeavesSmallImageAlone() {
        let source = makeImage(width: 200, height: 120)
        let output = GIFExporter.scaled(source, maxWidth: 360)
        XCTAssertEqual(output.width, 200)
        XCTAssertEqual(output.height, 120)
    }

    func testEmptyRangeThrows() async {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("gif-empty.mp4")
        do {
            _ = try await GIFExporter.export(source: url, start: 1, end: 0.2, to: url, options: .default)
            XCTFail("区间非法时应抛错")
        } catch {
            // 期望：区间为空直接拒绝，不会去碰文件
        }
    }

}
