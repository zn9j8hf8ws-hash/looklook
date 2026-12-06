import XCTest
import AppKit
import ImageIO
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

    /// 从上往下裁（CGImage 的 y 是从下往上数的，测试里按人眼习惯取图）
    private func cropFromTop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        let y = max(0, image.height - top - height)
        return image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: min(height, image.height - y)))!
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


    // MARK: - P3 周期性内容失败样本集

    private enum PageStyle {
        case equalCards          // 等高卡片，仅序号不同
        case varyingCards        // 高度交替的卡片
        case tableRows           // 表格行，文字略有不同
        case messageStream       // 消息流：头像 + 两行文字
    }

    private func samplePage(_ style: PageStyle, width: Int = 400, height: Int = 3000) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))

        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % 1000)
        }
        func bar(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ gray: Double) {
            ctx.setFillColor(CGColor(gray: gray, alpha: 1))
            ctx.fill(CGRect(x: CGFloat(x), y: CGFloat(height - y - h), width: CGFloat(w), height: CGFloat(h)))
        }

        var y = 20
        var index = 0
        while y < height - 260 {
            switch style {
            case .equalCards, .varyingCards:
                let cardHeight = style == .varyingCards ? (index % 2 == 0 ? 220 : 300) : 250
                bar(20, y, 360, 2, 0.55)
                for line in stride(from: y + 20, to: y + cardHeight - 40, by: 16) {
                    bar(30, line, 180, 6, 0.35)
                    bar(230, line, 120, 6, 0.35)
                }
                bar(360, y + 24, 6, 4 + index % 9, 0.2)
                bar(20, y + cardHeight - 2, 360, 2, 0.55)
                y += cardHeight
            case .tableRows:
                bar(20, y, 360, 1, 0.7)
                bar(30, y + 8, 70, 6, 0.3)
                bar(110, y + 8, 120 + next() % 40, 6, 0.3)
                bar(260, y + 8, 60, 6, 0.3)
                y += 34
            case .messageStream:
                bar(30, y + 8, 28, 28, 0.75)
                bar(70, y + 10, 60 + index % 30, 6, 0.25)
                bar(70, y + 26, 200 + next() % 80, 6, 0.45)
                bar(20, y + 62, 360, 1, 0.9)
                y += 72
            }
            index += 1
        }
        return ctx.makeImage()!
    }

    /// 真实浏览器渲染出来的页面（1100 × 12000，由无头 Edge 生成，含真实文字抗锯齿）
    private func render(_ name: String) -> CGImage? {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = base.appendingPathComponent("Tests/Fixtures/scroll/renders/\(name).png")
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 验收口径：
    /// - 不能误拼接：凡是「被接受」的结果，位移必须是真值（±2 px）；
    /// - 不能虚假自信：存在歧义时置信度必须 < 0.5，且 `ambiguous` 为真。
    /// 注：正好滚整数个周期的位移（如等高卡片滚 500 px）在像素上与原位完全等价，
    /// 这类情况目前由 `meanDifference` 静止判定拦成「没动」，单独记在 PROGRESS 的已知限制里。
    @MainActor func testPeriodicSamplesNeverStitchWrongContent() throws {
        let styles: [PageStyle] = [.equalCards, .varyingCards, .tableRows, .messageStream]
        for style in styles {
            let page = samplePage(style)
            for step in [120, 282, -180] {
                for guided in [false, true] {
                    let previous = crop(page, top: 900, height: 600)
                    let current = crop(page, top: 900 + step, height: 600)
                    let estimate = ScrollOffsetEstimator.estimate(
                        current: current, previous: previous,
                        expectedOffset: guided ? step : nil)
                    guard let estimate else { continue }
                    if estimate.ambiguous {
                        XCTAssertLessThan(estimate.confidence, 0.5,
                                          "\(style) step=\(step) guided=\(guided) 歧义却给了 \(estimate.confidence) 的置信度")
                    }
                    if estimate.isConfident {
                        XCTAssertEqual(estimate.offset, step, accuracy: 2,
                                       "\(style) step=\(step) guided=\(guided) 接受了错误位移 \(estimate.offset)")
                    }
                }
            }
        }
    }

    /// 真实渲染的渐变/半透明页：各种位移都必须算对且可信（不能为了防周期内容把正常页面误拒）
    @MainActor func testRealRenderedPageMatches() throws {
        let page = try XCTUnwrap(render("translucent-nav-full"), "缺少渲染样本")
        for step in [120, 282, 500, -180] {
            let previous = crop(page, top: 3000, height: 600)
            let current = crop(page, top: 3000 + step, height: 600)
            let estimate = try XCTUnwrap(ScrollOffsetEstimator.estimate(current: current, previous: previous),
                                         "真实页 step=\(step) 不应拒绝")
            XCTAssertEqual(estimate.offset, step, accuracy: 2, "真实页 step=\(step) 偏移错")
            XCTAssertTrue(estimate.isConfident, "真实页 step=\(step) 置信度 \(estimate.confidence)")
        }
    }

    /// 等高卡片列表：正好整数周期的位移在像素上不可分辨，当前实现会判成「没动」。
    /// 这条用例把它固定成已知限制，等滚轮先验落地后再改成「必须算对」。
    @MainActor func testCardListExactPeriodIsKnownLimitation() throws {
        let page = try XCTUnwrap(render("card-list-full"), "缺少渲染样本")
        XCTExpectFailure("等高卡片正好整周期滚动时，像素无法区分「滚了 282」和「没动」", strict: false) {
            let previous = crop(page, top: 3000, height: 600)
            let current = crop(page, top: 3000 + 282, height: 600)
            let estimate = try? XCTUnwrap(ScrollOffsetEstimator.estimate(current: current, previous: previous))
            XCTAssertEqual(estimate?.offset ?? -1, 282, accuracy: 2)
        }
    }

    /// 门禁本身：尾部已有的内容必须判重复，新内容不能误判
    @MainActor func testRepeatGateDetectsOnlyRealDuplicates() throws {
        let page = try XCTUnwrap(render("translucent-nav-full"), "缺少渲染样本")
        let tail = try XCTUnwrap(ScrollRepeatGate.slice(of: crop(page, top: 0, height: 900)))
        let duplicate = try XCTUnwrap(ScrollRepeatGate.slice(of: crop(page, top: 200, height: 200)))
        let fresh = try XCTUnwrap(ScrollRepeatGate.slice(of: crop(page, top: 5000, height: 200)))

        let hit = ScrollRepeatGate.check(strip: duplicate, tail: tail, minimumGap: duplicate.rows)
        XCTAssertTrue(hit.duplicated, "重复内容没拦住，score=\(hit.score)")
        XCTAssertGreaterThan(hit.score, ScrollRepeatGate.duplicateThreshold)

        print("GATE hit=\(hit.score) miss=\(ScrollRepeatGate.check(strip: fresh, tail: tail, minimumGap: fresh.rows).score)")
        let miss = ScrollRepeatGate.check(strip: fresh, tail: tail, minimumGap: fresh.rows)
        XCTAssertFalse(miss.duplicated, "新内容被误判成重复，score=\(miss.score)")
    }

    /// 门禁的已知边界：等高等距的卡片列表里，随便一段新内容都和尾部「很像」，
    /// 因此这条门禁不能当硬拦截用，只能作为「疑似」信号。这条测试把这个事实钉住。
    @MainActor func testRepeatGateCannotSeparatePeriodicLayout() throws {
        let page = try XCTUnwrap(render("card-list-full"), "缺少渲染样本")
        let tail = try XCTUnwrap(ScrollRepeatGate.slice(of: crop(page, top: 0, height: 900)))
        let duplicate = try XCTUnwrap(ScrollRepeatGate.slice(of: crop(page, top: 200, height: 200)))
        let fresh = try XCTUnwrap(ScrollRepeatGate.slice(of: crop(page, top: 5000, height: 200)))

        let hit = ScrollRepeatGate.check(strip: duplicate, tail: tail, minimumGap: duplicate.rows)
        let miss = ScrollRepeatGate.check(strip: fresh, tail: tail, minimumGap: fresh.rows)
        print("PERIODIC dup=\(hit.score) fresh=\(miss.score)")
        XCTAssertGreaterThan(fresh.rows == 0 ? 0 : miss.score, 0.8,
                             "周期性页面里新内容也高分，说明门禁分不开：dup=\(hit.score) fresh=\(miss.score)")
    }

    /// 不等步长（含几十像素的小步）：每一屏只追加真正新增的那几行，
    /// 不能因为"尾巴还在视口上半部分"就把已经贴过的一整块再贴一遍（知乎整卡重复的来源）
    @MainActor func testUnevenSmallStepsDoNotDuplicate() throws {
        let page = try XCTUnwrap(render("translucent-nav-full"), "缺少渲染样本")
        let frameHeight = 700
        let canvas = ScrollCanvas()
        canvas.start(with: page.cropping(to: CGRect(x: 0, y: 600, width: page.width, height: frameHeight))!, scale: 1)

        var top = 600
        for step in [0, 320, 40, 24, 36, 300, 30] {
            top += step
            _ = canvas.add(page.cropping(to: CGRect(x: 0, y: top, width: page.width, height: frameHeight))!)
        }

        let stitched = try XCTUnwrap(canvas.image)
        let truth = page.cropping(to: CGRect(x: 0, y: 600, width: page.width, height: stitched.height))!
        let difference = try XCTUnwrap(pixelDifference(stitched, truth))
        print("不等步长差 \(difference)")
        XCTAssertLessThan(difference, 0.004, "小步拼接与原图差 \(difference)（重复/错位会明显变大）")
    }

    /// 真实页 + 固定半透明导航（模拟浏览器 sticky header），整条链路走 ScrollCanvas
    @MainActor func testFixedTranslucentNavThroughCanvas() throws {
        let page = try XCTUnwrap(render("translucent-nav-full"), "缺少渲染样本")
        let frameHeight = 700
        func frame(top: Int) -> CGImage {
            let ctx = CGContext(data: nil, width: page.width, height: frameHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(crop(page, top: top, height: frameHeight),
                     in: CGRect(x: 0, y: 0, width: page.width, height: frameHeight))
            // 固定导航：半透明白 + 一条底边，内容会透出来（真实页面就是这样）
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.72))
            ctx.fill(CGRect(x: 0, y: CGFloat(frameHeight - 64), width: CGFloat(page.width), height: 64))
            ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
            ctx.fill(CGRect(x: 0, y: CGFloat(frameHeight - 65), width: CGFloat(page.width), height: 1))
            return ctx.makeImage()!
        }

        let canvas = ScrollCanvas()
        canvas.start(with: frame(top: 600), scale: 1)
        var top = 600
        for _ in 0..<8 {
            top += 282
            canvas.add(frame(top: top))
        }
        let stitched = try XCTUnwrap(canvas.image)
        let truth = crop(page, top: 600, height: stitched.height)
        let difference = try XCTUnwrap(pixelDifference(stitched, truth))
        XCTAssertLessThan(difference, 0.02, "固定导航页拼接与原图差 \(difference)")
        XCTAssertTrue(canvas.rejectedFrames.isEmpty, "正常滚动被门禁误拒 \(canvas.rejectedReasons)")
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
