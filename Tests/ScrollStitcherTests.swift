import XCTest
import AppKit
@testable import looklook

/// 长截图拼接的 ground truth 测试：自己造一页「长图」，按已知滚动量切帧，
/// 看算法能不能把偏移算回来、拼出来的图和原图逐像素对得上。
final class ScrollStitcherTests: XCTestCase {

    // MARK: - 造素材

    /// 造一页 400×1200 的「网页」：每 40 行一条横纹 + 每 120 行一个文字块，避免全同色导致无法定位
    private func makePage(width: Int = 400, height: Int = 1200) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for row in stride(from: 0, to: height, by: 40) {
            let shade = CGFloat((row / 40) % 7) / 9.0
            context.setFillColor(NSColor(white: shade, alpha: 1).cgColor)
            // 注意：这里的 y 是「底部起算」，为了后面按顶部切帧更方便，统一从顶部算
            let y = height - row - 6
            context.fill(CGRect(x: 0, y: y, width: width, height: 6))
        }
        for block in stride(from: 0, to: height, by: 120) {
            context.setFillColor(NSColor(white: Double((block / 120) % 5) / 6.0, alpha: 1).cgColor)
            let y = height - block - 60
            context.fill(CGRect(x: 20, y: y, width: 120 + (block % 160), height: 30))
        }
        return context.makeImage()!
    }

    /// 从长图顶部起裁一块（top 为顶部起算的行号）
    private func crop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

    // MARK: - 偏移识别

    func testFindsDownwardScrollOffset() throws {
        let page = makePage()
        let frameHeight = 400
        let first = crop(page, top: 0, height: frameHeight)
        let second = crop(page, top: 120, height: frameHeight)

        let previous = try XCTUnwrap(ScrollStitcher.grayImage(from: first, maxWidth: 720))
        let next = try XCTUnwrap(ScrollStitcher.grayImage(from: second, maxWidth: 720))
        let match = try XCTUnwrap(ScrollStitcher.match(previous: previous, next: next))

        XCTAssertEqual(match.offset, 120, "向下滚 120 像素，偏移必须是 120（正数表示内容向上走）")
        XCTAssertLessThan(match.score, 0.01)
        XCTAssertTrue(match.isConfident, "score=\(match.score) ambiguity=\(match.ambiguity)")
    }

    func testNoScrollReportsZero() throws {
        let page = makePage()
        let frame = crop(page, top: 200, height: 400)
        let gray = try XCTUnwrap(ScrollStitcher.grayImage(from: frame, maxWidth: 720))
        let match = try XCTUnwrap(ScrollStitcher.match(previous: gray, next: gray))
        XCTAssertEqual(match.offset, 0)
        XCTAssertEqual(match.score, 0, accuracy: 1e-9)
    }

    func testFindsBackwardScroll() throws {
        let page = makePage()
        let first = crop(page, top: 300, height: 400)
        let second = crop(page, top: 180, height: 400)   // 往上回滚 120

        let previous = try XCTUnwrap(ScrollStitcher.grayImage(from: first, maxWidth: 720))
        let next = try XCTUnwrap(ScrollStitcher.grayImage(from: second, maxWidth: 720))
        let match = try XCTUnwrap(ScrollStitcher.match(previous: previous, next: next))
        XCTAssertEqual(match.offset, -120, "反向滚动要能给出负偏移")
    }

    /// 纯重复纹理：应当识别出「可疑」，不能假装很有把握
    func testRepeatingTextureIsLowConfidence() throws {
        let width = 300, height = 400
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(NSColor.black.cgColor)
        for y in stride(from: 0, to: height, by: 20) {
            context.fill(CGRect(x: 0, y: y, width: width, height: 4))
        }
        let image = context.makeImage()!
        let gray = try XCTUnwrap(ScrollStitcher.grayImage(from: image, maxWidth: 720))
        let match = try XCTUnwrap(ScrollStitcher.match(previous: gray, next: gray))
        XCTAssertLessThan(match.ambiguity, 1.4, "横纹等距时多个位置都匹配，必须判为低置信")
        XCTAssertFalse(match.isConfident)
    }

    // MARK: - 拼接

    func testStitchMatchesGroundTruth() throws {
        let page = makePage()
        let frameHeight = 400
        let tops = [0, 120, 260]
        let frames = tops.map { crop(page, top: $0, height: frameHeight) }
        let expected = [120, 140]

        var previous = try XCTUnwrap(ScrollStitcher.grayImage(from: frames[0], maxWidth: 720))
        var offsets: [Int] = []
        for frame in frames.dropFirst() {
            let next = try XCTUnwrap(ScrollStitcher.grayImage(from: frame, maxWidth: 720))
            let match = try XCTUnwrap(ScrollStitcher.match(previous: previous, next: next))
            XCTAssertTrue(match.isConfident)
            offsets.append(match.offset)
            previous = next
        }
        XCTAssertEqual(offsets, expected)

        let stitched = try XCTUnwrap(ScrollStitcher.stitch(frames: frames, offsets: offsets))
        XCTAssertEqual(stitched.height, 260 + frameHeight, "拼出来的高度 = 总滚动量 + 一屏高度")
        XCTAssertEqual(stitched.width, page.width)

        // 逐像素比：拼接结果必须等于原图 0..660 那段
        let truth = crop(page, top: 0, height: stitched.height)
        let difference = try XCTUnwrap(pixelDifference(stitched, truth))
        XCTAssertLessThan(difference, 0.02, "拼接结果与原图平均差 \(difference)，超过 2% 说明接缝错位")
    }

    // MARK: - 工具

    /// 两张同尺寸图逐像素平均绝对差（0...1）
    private func pixelDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height else { return nil }
        let width = a.width, height = a.height
        func bytes(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            return ok ? data : nil
        }
        guard let left = bytes(a), let right = bytes(b) else { return nil }
        var total = 0.0
        var count = 0
        for index in stride(from: 0, to: left.count, by: 4) {
            total += abs(Double(left[index]) - Double(right[index]))
            count += 1
        }
        return total / Double(count) / 255.0
    }
}
