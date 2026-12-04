import XCTest
import AppKit
@testable import looklook

/// 接缝纠错：在接缝处丢几行，长图要变成「原来那张去掉那几行」；还回去必须一模一样。
///
/// 这里用「改前 vs 改后」自比，不用原页对照：估算器在这套小素材上偶尔差 1–2 px，
/// 那是估算精度问题（由 ScrollCanvasTests 管），不该混进接缝逻辑的验证里。
@MainActor
final class SeamAdjustTests: XCTestCase {

    private let width = 400
    private let frameHeight = 500

    private func canvas() -> ScrollCanvas {
        let page = ScrollTestPage.render(width: width, height: 1400)
        let canvas = ScrollCanvas()
        canvas.start(with: page.cropping(to: CGRect(x: 0, y: 0, width: width, height: frameHeight))!, scale: 1)
        for top in [250, 500, 750] {
            _ = canvas.add(page.cropping(to: CGRect(x: 0, y: top, width: width, height: frameHeight))!)
        }
        return canvas
    }

    func testDropRowsAtSeamRemovesExactlyThoseRows() throws {
        let canvas = canvas()
        let seams = canvas.seamPositions
        XCTAssertEqual(seams.count, 3, "四段应该有三条接缝")
        let before = try XCTUnwrap(canvas.image)
        let beforeHeight = canvas.height
        let first = try XCTUnwrap(seams.first)

        XCTAssertTrue(canvas.adjustSeam(first.index, drop: 40))
        XCTAssertEqual(canvas.height, beforeHeight - 40)
        XCTAssertEqual(canvas.droppedRows(at: first.index), 40)

        let after = try XCTUnwrap(canvas.image)
        XCTAssertEqual(after.height, beforeHeight - 40)
        let expected = try XCTUnwrap(removing(first.y..<(first.y + 40), from: before))
        XCTAssertEqual(try XCTUnwrap(pixelDifference(after, expected)), 0, "丢掉的必须正好是接缝处那 40 行")

        // 还回去必须和原来逐像素一致
        XCTAssertTrue(canvas.adjustSeam(first.index, drop: -40))
        XCTAssertEqual(canvas.height, beforeHeight)
        XCTAssertEqual(try XCTUnwrap(pixelDifference(try XCTUnwrap(canvas.image), before)), 0)
    }

    func testCannotDropMoreThanSegment() throws {
        let canvas = canvas()
        let first = try XCTUnwrap(canvas.seamPositions.first)
        let before = canvas.height
        // 第二段只有 250 行，丢 400 行必须被拒绝，长度不变
        XCTAssertFalse(canvas.adjustSeam(first.index, drop: 400))
        XCTAssertEqual(canvas.height, before)
        XCTAssertEqual(canvas.droppedRows(at: first.index), 0)
    }

    // MARK: - 辅助

    /// 参照图：把原图中间那几行去掉
    private func removing(_ rows: Range<Int>, from page: CGImage) -> CGImage? {
        let height = page.height - rows.count
        guard let context = CGContext(data: nil, width: page.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let topHeight = rows.lowerBound
        let bottomHeight = page.height - rows.upperBound
        if topHeight > 0, let top = page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: topHeight)) {
            context.draw(top, in: CGRect(x: 0, y: height - topHeight, width: page.width, height: topHeight))
        }
        if bottomHeight > 0, let bottom = page.cropping(to: CGRect(x: 0, y: rows.upperBound, width: page.width, height: bottomHeight)) {
            context.draw(bottom, in: CGRect(x: 0, y: 0, width: page.width, height: bottomHeight))
        }
        return context.makeImage()
    }

    /// 原尺寸逐像素比，返回平均差（0…1）
    private func pixelDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height, a.width > 0 else { return nil }
        func bytes(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: image.width * image.height)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: image.width,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            return ok ? data : nil
        }
        guard let left = bytes(a), let right = bytes(b), left.count == right.count else { return nil }
        var total = 0
        for index in 0..<left.count { total += abs(Int(left[index]) - Int(right[index])) }
        return Double(total) / Double(left.count) / 255
    }
}
