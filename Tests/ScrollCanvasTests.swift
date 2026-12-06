import XCTest
import AppKit
@testable import looklook

/// 长截图拼接的 ground truth 测试：自己造一页「长图」，按已知滚动量切帧，
/// 走真实增量拼接路径（ScrollCanvas + ScrollOffsetEstimator），再逐像素和原图比。
final class ScrollCanvasTests: XCTestCase {

    // MARK: - 造素材

    /// 一页 400×1600 的「网页」，纹理由 ScrollTestPage 统一生成（等距条纹会产生零误差的等价解）
    private func makePage(width: Int = 400, height: Int = 1600) -> CGImage {
        ScrollTestPage.render(width: width, height: height)
    }

    /// 从长图顶部起裁一块（top 为顶部起算的行号）
    private func crop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

    /// 模拟固定底栏：把每一帧底部若干行替换成同一段内容
    private func withStickyFooter(_ frame: CGImage, footer: CGImage) -> CGImage {
        let width = frame.width, height = frame.height
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(footer, in: CGRect(x: 0, y: 0, width: width, height: footer.height))
        return context.makeImage()!
    }

    /// 模拟固定表头：把每一帧顶部若干行替换成同一段内容
    private func withStickyHeader(_ frame: CGImage, header: CGImage) -> CGImage {
        let width = frame.width, height = frame.height
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(header, in: CGRect(x: 0, y: height - header.height, width: width, height: header.height))
        return context.makeImage()!
    }

    // MARK: - 偏移识别

    func testFindsDownwardScrollOffset() throws {
        let page = makePage()
        let frameHeight = 400
        let first = crop(page, top: 0, height: frameHeight)
        let second = crop(page, top: 120, height: frameHeight)

        let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: second, previous: first))
        XCTAssertEqual(estimate.offset, 120, "向下滚 120 像素")
        XCTAssertTrue(estimate.isConfident, "confidence=\(estimate.confidence)")
    }

    func testNoScrollReportsZero() throws {
        let page = makePage()
        let frame = crop(page, top: 200, height: 400)
        let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: frame, previous: frame))
        XCTAssertEqual(estimate.offset, 0)
        XCTAssertEqual(estimate.confidence, 1, accuracy: 1e-9)
    }

    /// 实机静止：两帧不逐位相等（光标/抗锯齿差一个色阶），必须仍判 0
    func testNearStaticFrameReportsZero() throws {
        let page = makePage()
        let frame = crop(page, top: 200, height: 400)
        // 整体 +1 灰度：模拟光标闪烁、抗锯齿造成的噪声级差异
        let width = frame.width, height = frame.height
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setBlendMode(.plusLighter)
        context.setFillColor(NSColor(white: 1.0 / 255.0, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let noisy = try XCTUnwrap(context.makeImage())

        let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: noisy, previous: frame))
        XCTAssertEqual(estimate.offset, 0, "噪声级差异不是滚动")
    }

    func testFindsBackwardScroll() throws {
        let page = makePage()
        let first = crop(page, top: 300, height: 400)
        let second = crop(page, top: 180, height: 400)
        let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: second, previous: first))
        XCTAssertEqual(estimate.offset, -120, "反向滚动要给负偏移")
    }

    /// 固定表头：表头占约 1/6 高度且每帧不变，不能把偏移带偏
    @MainActor func testStickyHeaderDoesNotBiasOffset() throws {
        let page = makePage()
        let frameHeight = 400
        let header = crop(page, top: 0, height: 60)
        let first = withStickyHeader(crop(page, top: 0, height: frameHeight), header: header)
        let second = withStickyHeader(crop(page, top: 140, height: frameHeight), header: header)

        let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: second, previous: first))
        XCTAssertEqual(estimate.offset, 140, accuracy: 0, "固定表头存在时仍应识别出 140")
        XCTAssertTrue(estimate.isConfident)
    }

    /// 大固定表头（占半屏）：这正是「丢最差 1/3 行」扛不住的情况
    @MainActor func testTallStickyHeaderDoesNotBiasOffset() throws {
        let page = makePage()
        let frameHeight = 400
        let headerHeight = 120
        let header = ScrollTestPage.header(width: page.width, height: headerHeight)
        let first = withStickyHeader(crop(page, top: 0, height: frameHeight), header: header)
        let second = withStickyHeader(crop(page, top: 120, height: frameHeight), header: header)

        let canvas = ScrollCanvas()
        canvas.start(with: first, scale: 1)
        canvas.add(second)
        XCTAssertEqual(canvas.leadingTrim, headerHeight, "整条固定表头应被识别出来")
        XCTAssertEqual(canvas.height, 120 + frameHeight, "长高量应等于真实滚动量 120（顶栏在最上方留一次）")
        let stitched = try XCTUnwrap(canvas.image)
        // 顶栏下方的内容必须和原图逐像素一致：偏移没被表头带偏
        let below = stitched.cropping(to: CGRect(x: 0, y: headerHeight,
                                                width: stitched.width, height: stitched.height - headerHeight))!
        let truth = crop(page, top: headerHeight, height: below.height)
        let difference = try XCTUnwrap(pixelDifference(below, truth))
        XCTAssertLessThan(difference, 0.02, "与原图平均差 \(difference)")
    }

    /// 真实场景：左右两条固定侧栏（权重超过一半）夹着中间滚动区。
    /// 这正是「框住了整个应用窗口」时发生的事，也是长截图在真机上「滚了但没反应」的根因。
    func testSidebarHeavyRegionStillFindsScroll() throws {
        let width = 400, height = 800
        let page = ScrollTestPage.render(width: width - 120, height: 1600)   // 中间滚动内容 280 宽
        let sidebar = ScrollTestPage.header(width: 60, height: height)       // 左右固定侧栏各 60 宽

        func frame(_ top: Int) -> CGImage {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let middle = page.cropping(to: CGRect(x: 0, y: top, width: width - 120, height: height))!
            context.draw(middle, in: CGRect(x: 60, y: 0, width: width - 120, height: height))
            context.draw(sidebar, in: CGRect(x: 0, y: 0, width: 60, height: height))
            context.draw(sidebar, in: CGRect(x: width - 60, y: 0, width: 60, height: height))
            return context.makeImage()!
        }

        let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: frame(120), previous: frame(0)),
                                     "两侧栏固定时也必须给出偏移，不能判成认不出")
        XCTAssertEqual(estimate.offset, 120, "只有中间列在滚，偏移仍应是 120")
        XCTAssertTrue(estimate.isConfident, "confidence=\(estimate.confidence)")
    }

    // MARK: - 固定底栏

    func testDetectsStickyFooterBand() throws {
        let page = makePage()
        let footer = ScrollTestPage.header(width: page.width, height: 40)
        let first = withStickyFooter(crop(page, top: 0, height: 440), footer: footer)
        let second = withStickyFooter(crop(page, top: 120, height: 440), footer: footer)

        let insets = ScrollEdgeBands.insets(previous: first, next: second)
        XCTAssertEqual(insets.trailing, 40, "底部 40 行每帧不变，应识别成固定栏")
        XCTAssertEqual(insets.leading, 0)
    }

    @MainActor func testStickyFooterDoesNotRepeat() throws {
        let page = makePage()
        let frameHeight = 440
        let footerHeight = 40
        let tops = [0, 120, 260, 520]
        let footer = ScrollTestPage.header(width: page.width, height: footerHeight)
        func frame(_ top: Int) -> CGImage {
            withStickyFooter(crop(page, top: top, height: frameHeight), footer: footer)
        }

        let canvas = ScrollCanvas()
        canvas.start(with: frame(tops[0]), scale: 1)
        for top in tops.dropFirst() { canvas.add(frame(top)) }

        XCTAssertEqual(canvas.footerTrim, footerHeight, "固定栏高度应被记下来")
        XCTAssertEqual(canvas.height, 520 + frameHeight - footerHeight, "高度 = 总滚动 + 一屏内容（不含固定栏）")
        let stitched = try XCTUnwrap(canvas.image)
        let truth = crop(page, top: 0, height: stitched.height)
        let difference = try XCTUnwrap(pixelDifference(stitched, truth))
        XCTAssertLessThan(difference, 0.02, "固定栏不该出现在长图里，与原图平均差 \(difference)")
    }

    // MARK: - 增量拼接

    @MainActor func testCanvasMatchesGroundTruth() throws {
        let page = makePage()
        let frameHeight = 400
        let tops = [0, 120, 260, 520]
        let canvas = ScrollCanvas()
        canvas.start(with: crop(page, top: tops[0], height: frameHeight), scale: 1)
        for top in tops.dropFirst() {
            canvas.add(crop(page, top: top, height: frameHeight))
        }

        XCTAssertEqual(canvas.height, 520 + frameHeight, "高度 = 总滚动量 + 一屏")
        let stitched = try XCTUnwrap(canvas.image)
        XCTAssertEqual(stitched.width, page.width)

        let truth = crop(page, top: 0, height: stitched.height)
        let difference = try XCTUnwrap(pixelDifference(stitched, truth))
        XCTAssertLessThan(difference, 0.02, "与原图平均差 \(difference)")
        XCTAssertFalse(canvas.hasUnmatchedFrame)
    }

    /// 往上回滚时不能把已经拼好的内容缩回去
    @MainActor func testBacktrackKeepsCapturedExtent() throws {
        let page = makePage()
        let frameHeight = 400
        let canvas = ScrollCanvas()
        canvas.start(with: crop(page, top: 0, height: frameHeight), scale: 1)
        canvas.add(crop(page, top: 200, height: frameHeight))
        let tall = canvas.height
        canvas.add(crop(page, top: 80, height: frameHeight))     // 回滚 120
        XCTAssertEqual(canvas.height, tall, "回滚不应缩短已采集的范围")
    }


    // MARK: - P3 周期性内容歧义

    /// 每张卡片结构一致、只有序号不同：相隔一整个卡片高度的偏移几乎一样好。
    private func periodicPage(width: Int = 400, height: Int = 3000, period: Int = 250) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        for y in stride(from: 0, to: height, by: period) {
            ctx.setFillColor(CGColor(gray: 0.55, alpha: 1))
            ctx.fill(CGRect(x: 20, y: CGFloat(height - y - 220), width: 360, height: 2))
            ctx.fill(CGRect(x: 20, y: CGFloat(height - y - 2), width: 360, height: 2))
            for line in stride(from: 20, to: 200, by: 16) {
                ctx.fill(CGRect(x: 30, y: CGFloat(height - y - line - 6), width: 180, height: 6))
                ctx.fill(CGRect(x: 230, y: CGFloat(height - y - line - 6), width: 120, height: 6))
            }
            let index = y / period
            ctx.setFillColor(CGColor(gray: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 360, y: CGFloat(height - y - 40), width: 6, height: CGFloat(4 + index % 9)))
        }
        return ctx.makeImage()!
    }

    /// 修复前实测：滚 282 px 会给出 -484、置信度 1.0，长图整块重复。
    @MainActor func testPeriodicContentNeverGivesWrongOffset() throws {
        let page = periodicPage()
        for step in [282, 120] {
            let previous = crop(page, top: 0, height: 600)
            let current = crop(page, top: step, height: 600)

            // 没有运动历史：宁可不结论，也不能给出一个错的偏移
            if let blind = ScrollOffsetEstimator.estimate(current: current, previous: previous) {
                XCTAssertEqual(blind.offset, step, accuracy: 2, "无历史时给出了错误偏移 \(blind.offset)")
            }
            // 有运动历史：必须按连续性选对
            let guided = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: current, previous: previous,
                                                                      expectedOffset: step))
            XCTAssertEqual(guided.offset, step, accuracy: 2, "有历史时偏移应为 \(step)")
            XCTAssertGreaterThan(guided.confidence, 0.5)
        }
    }

    // MARK: - 工具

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
