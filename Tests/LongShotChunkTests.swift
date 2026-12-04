import XCTest
import AppKit
@testable import looklook

/// 超长分段导出：一张 4 万多像素高的长图要切得完整、不重不漏
@MainActor
final class LongShotChunkTests: XCTestCase {

    private func makeImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 每一行涂成不同灰度，切错位置立刻能看出来
        for y in 0..<height {
            context.setFillColor(NSColor(white: CGFloat(y % 255) / 255, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: y, width: width, height: 1))
        }
        return context.makeImage()!
    }

    func testSplitsWithoutGapOrOverlap() {
        let image = makeImage(width: 40, height: 45000)
        let ranges = ScrollCaptureController.chunkRanges(height: image.height, limit: 20000)
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges.map(\.count), [20000, 20000, 5000])
        XCTAssertEqual(ranges.reduce(0) { $0 + $1.count }, image.height)
        // 每段的第一行必须接着上一段的最后一行（y 从顶部算）：比像素值，不比 CGImage 对象
        let pieces = ranges.map { image.cropping(to: CGRect(x: 0, y: $0.lowerBound, width: 40, height: $0.count))! }
        let seam = Self.pixel(pieces[1].cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
        let expected = Self.pixel(image.cropping(to: CGRect(x: 0, y: 20000, width: 1, height: 1)))
        XCTAssertEqual(seam, expected)
    }

    /// 取 1×1 图的灰度值，用来验接缝
    private static func pixel(_ image: CGImage?) -> Int? {
        guard let image else { return nil }
        var byte: UInt8 = 0
        let ok = withUnsafeMutableBytes(of: &byte) { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return ok ? Int(byte) : nil
    }

    func testShortImageStaysSinglePiece() {
        let ranges = ScrollCaptureController.chunkRanges(height: 3000, limit: 20000)
        XCTAssertEqual(ranges.count, 1)
        XCTAssertEqual(ranges[0].count, 3000)
    }
}
