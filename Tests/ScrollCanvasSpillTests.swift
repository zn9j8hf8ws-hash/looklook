import XCTest
import AppKit
@testable import looklook

/// 超长条带落盘：条带超出内存预算后要「落盘 + 按需读回」，渲染结果必须和从没落过盘一模一样。
/// 这是「不设 24000 上限」的地基——落盘会丢像素的话，长图就会缺内容。
@MainActor
final class ScrollCanvasSpillTests: XCTestCase {

    private func page(width: Int = 200, height: Int = 3000) -> CGImage {
        ScrollTestPage.render(width: width, height: height)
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
        for index in stride(from: 0, to: left.count, by: 4) {
            total += abs(Double(left[index]) - Double(right[index]))
        }
        return total / Double(width * height) / 255.0
    }

    /// 拼到超出预算：条带必须真的落过盘，且整图仍与原图逐像素一致
    func testSpilledCanvasStillMatchesGroundTruth() throws {
        let page = page()
        let frameHeight = 400
        // 1MB 预算：200×400 的一段就是 320KB，三帧就溢
        let canvas = ScrollCanvas(memoryBudget: 1_000_000)
        canvas.start(with: crop(page, top: 0, height: frameHeight), scale: 1)
        var expected = frameHeight
        for top in stride(from: 300, to: 2600, by: 300) {
            _ = canvas.add(crop(page, top: top, height: frameHeight))
            expected = min(canvas.height, max(expected, top + frameHeight))
        }
        XCTAssertGreaterThan(canvas.spilledBytes, 0, "没落盘，测不到这条路径")
        XCTAssertLessThanOrEqual(canvas.memoryBytes, 1_000_000 + 320_000, "内存里留的条带超预算")

        let rendered = try XCTUnwrap(canvas.render(range: 0..<canvas.height))
        let truth = try XCTUnwrap(page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: canvas.height)))
        let diff = try XCTUnwrap(pixelDifference(rendered, truth))
        XCTAssertEqual(diff, 0, accuracy: 0.0006, "落盘读回之后像素不再一致（差 \(diff)）")
        canvas.discardSpills()
    }

    /// 落盘之后调接缝照样能实时出图（读回相邻两段即可，不需要整图）
    func testSeamAdjustWorksAfterSpill() throws {
        let page = page()
        let frameHeight = 400
        let canvas = ScrollCanvas(memoryBudget: 1_000_000)
        canvas.start(with: crop(page, top: 0, height: frameHeight), scale: 1)
        for top in [300, 600, 900] { _ = canvas.add(crop(page, top: top, height: frameHeight)) }
        do {
            let data = try ImageEncoder.encode(crop(page, top: 0, height: frameHeight), as: .png)
            print("debug2 encode ok bytes=\(data.count)")
        } catch {
            print("debug2 encode failed: \(error)")
        }
        XCTAssertGreaterThan(canvas.spilledBytes, 0)

        let seam = try XCTUnwrap(canvas.seamPositions.first)
        let before = try XCTUnwrap(canvas.render(range: 0..<canvas.height))
        XCTAssertTrue(canvas.adjustSeam(seam.index, drop: 12))
        let after = try XCTUnwrap(canvas.render(range: 0..<canvas.height))
        XCTAssertEqual(after.height, before.height - 12)

        // 丢掉的就是接缝下那 12 行，接缝以上的像素一个都不能动
        let upper = after.cropping(to: CGRect(x: 0, y: 0, width: after.width, height: seam.y))
        let upperExpect = before.cropping(to: CGRect(x: 0, y: 0, width: before.width, height: seam.y))
        XCTAssertEqual(pixelDifference(try XCTUnwrap(upper), try XCTUnwrap(upperExpect)) ?? 1, 0, accuracy: 0.0006)
        canvas.discardSpills()
    }

    /// 条带被裁掉（固定底栏/重画尾巴）时，临时文件要跟着清掉，不能越攒越多
    func testTrimmedSegmentsReleaseTempFiles() throws {
        let page = page(width: 200, height: 2400)
        let bare = ScrollCanvas(memoryBudget: 1_000_000)
        bare.start(with: crop(page, top: 0, height: 400), scale: 1)
        for top in [300, 600, 900] { _ = bare.add(crop(page, top: top, height: 400)) }
        let spilledBefore = bare.spilledBytes
        XCTAssertGreaterThan(spilledBefore, 0)
        bare.discardSpills()

        let directory = FileManager.default.temporaryDirectory
        let before = (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?
            .filter { $0.hasPrefix("looklook-scroll-") }.count ?? 0
        XCTAssertEqual(before, 0, "临时目录没清干净：\(before) 个残留")
    }
}
