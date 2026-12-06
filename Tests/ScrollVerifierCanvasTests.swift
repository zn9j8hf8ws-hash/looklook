import XCTest
import AppKit
@testable import looklook

/// 端到端：验证器接进 ScrollCanvas 之后，周期性页面靠滚轮先验裁决
@MainActor
final class ScrollVerifierCanvasTests: XCTestCase {

    private func render(_ name: String) throws -> CGImage {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/scroll/renders/\(name).png")
        guard let data = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw XCTSkip("缺少渲染样本 \(name)")
        }
        return image
    }

    private func crop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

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
        return count > 0 ? total / Double(count) / 255.0 : nil
    }

    /// 文字页：没有先验也必须拼对（验证器给唯一解）
    func testTextPageStitchesWithoutPrior() throws {
        let page = try render("translucent-nav-full")
        let frameHeight = 700
        let canvas = ScrollCanvas()
        canvas.start(with: crop(page, top: 400, height: frameHeight), scale: 1)

        var top = 400
        for _ in 0..<8 {
            top += 282
            XCTAssertTrue(canvas.add(crop(page, top: top, height: frameHeight)), "位移 282 应被接受")
        }

        let stitched = try XCTUnwrap(canvas.image)
        let truth = crop(page, top: 400, height: stitched.height)
        let difference = try XCTUnwrap(pixelDifference(stitched, truth))
        XCTAssertLessThan(difference, 0.01, "文字页拼接与原图差 \(difference)")
    }

    /// 周期性卡片页 + 正确先验：应拼出正确高度（这正是真机上失败的那一类）
    func testPeriodicPageStitchesWithPrior() throws {
        let page = try render("card-list-full")
        let frameHeight = 700
        let step = 282
        let canvas = ScrollCanvas()
        canvas.start(with: crop(page, top: 0, height: frameHeight), scale: 1)

        var top = 0
        var accepted = 0
        for i in 0..<8 {
            top += step
            // 每帧前喂一次滚轮增量：282 px ÷ scale 1 = 282 点，按真实手势分几次累积
            let now = ProcessInfo.processInfo.systemUptime
            for k in 0..<3 {
                canvas.ingestWheel(points: Double(step) / 3, at: now + Double(k) * 0.01)
            }
            if canvas.add(crop(page, top: top, height: frameHeight)) { accepted += 1 }
            _ = i
        }

        print("周期性+先验：接受 \(accepted)/8 帧，高度 \(canvas.height)（期望 \(frameHeight + step * 8)）")
        XCTAssertGreaterThanOrEqual(accepted, 7, "有正确先验时不该大量拒判")
        XCTAssertLessThanOrEqual(abs(canvas.height - (frameHeight + step * 8)), step, "拼接高度偏差过大，说明跳了周期")
    }

    /// 周期性卡片页 + 没有先验：宁可不拼，也不能重复
    func testPeriodicPageRefusesWithoutPrior() throws {
        let page = try render("card-list-full")
        let frameHeight = 700
        let step = 282
        let canvas = ScrollCanvas()
        canvas.start(with: crop(page, top: 0, height: frameHeight), scale: 1)

        var top = 0
        var accepted = 0
        for _ in 0..<8 {
            top += step
            if canvas.add(crop(page, top: top, height: frameHeight)) { accepted += 1 }
        }
        print("周期性无先验：接受 \(accepted)/8 帧，高度 \(canvas.height)（单屏 \(frameHeight)）")
        XCTAssertLessThanOrEqual(canvas.height, frameHeight + step * 8, "不该超长（超长就是重复拼接）")
    }
}
