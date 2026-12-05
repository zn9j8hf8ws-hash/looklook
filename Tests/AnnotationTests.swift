import AppKit
import XCTest
@testable import looklook

final class AnnotationDocumentTests: XCTestCase {

    private func makeDocument(size: CGSize = CGSize(width: 200, height: 100)) -> AnnotationDocument {
        AnnotationDocument(canvasSize: size)
    }

    private func makeRect(x: CGFloat = 10, y: CGFloat = 10) -> AnnotationObject {
        AnnotationObject(tool: .rect,
                         rect: CGRect(x: x, y: y, width: 40, height: 30),
                         style: AnnotationStyle.default(for: .rect))
    }

    func testAddAndUndoRedo() {
        let document = makeDocument()
        document.add(makeRect())
        XCTAssertEqual(document.objects.count, 1)
        XCTAssertTrue(document.canUndo)

        XCTAssertTrue(document.undo())
        XCTAssertEqual(document.objects.count, 0)
        XCTAssertTrue(document.canRedo)

        XCTAssertTrue(document.redo())
        XCTAssertEqual(document.objects.count, 1)
    }

    func testUndoRespectsLimit() {
        let document = AnnotationDocument(canvasSize: CGSize(width: 100, height: 100), undoLimit: 30)
        for index in 0..<45 {
            document.add(makeRect(x: CGFloat(index)))
        }
        XCTAssertEqual(document.objects.count, 45)
        XCTAssertEqual(document.undoDepth, 30)
    }

    func testMutationBatchingPushesSingleSnapshot() {
        let document = makeDocument()
        let id = document.add(makeRect())
        document.beginMutation()
        for offset in 0..<20 {
            var object = document.objects[0]
            object.rect.origin.x = CGFloat(offset)
            document.update(object)
        }
        XCTAssertEqual(document.objects[0].rect.origin.x, 19)
        document.undo()
        XCTAssertEqual(document.objects[0].id, id)
        XCTAssertEqual(document.objects[0].rect.origin.x, 10)
    }

    func testRemoveSelected() {
        let document = makeDocument()
        document.add(makeRect())
        document.select(document.objects[0].id)
        document.removeSelected()
        XCTAssertTrue(document.objects.isEmpty)
        XCTAssertFalse(document.canRedo) // 新增变更会清空重做栈
        XCTAssertTrue(document.undo())
        XCTAssertEqual(document.objects.count, 1)
    }

    func testHitTestPicksTopmost() {
        let document = makeDocument()
        let first = AnnotationObject(tool: .rect,
                                     rect: CGRect(x: 0, y: 0, width: 100, height: 100),
                                     style: AnnotationStyle.default(for: .rect))
        let second = AnnotationObject(tool: .rect,
                                      rect: CGRect(x: 20, y: 20, width: 30, height: 30),
                                      style: AnnotationStyle.default(for: .rect))
        document.add(first)
        document.add(second)

        let hit = document.object(at: CGPoint(x: 25, y: 25))
        XCTAssertEqual(hit?.id, second.id)
    }

    func testPenHitTestFollowsPath() {
        let pen = AnnotationObject(tool: .pen,
                                   rect: CGRect(x: 0, y: 0, width: 100, height: 100),
                                   points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)],
                                   style: AnnotationStyle.default(for: .pen))
        XCTAssertTrue(pen.hitTest(CGPoint(x: 50, y: 50), tolerance: 2))
        XCTAssertFalse(pen.hitTest(CGPoint(x: 50, y: 10), tolerance: 2))
    }

    func testDegenerateObjectsDetected() {
        XCTAssertTrue(AnnotationObject(tool: .text,
                                       rect: CGRect(x: 0, y: 0, width: 10, height: 10),
                                       text: "   ",
                                       style: AnnotationStyle.default(for: .text)).isDegenerate)
        XCTAssertTrue(AnnotationObject(tool: .rect,
                                       rect: CGRect(x: 0, y: 0, width: 1, height: 1),
                                       style: AnnotationStyle.default(for: .rect)).isDegenerate)
    }
}

final class AnnotationRendererTests: XCTestCase {

    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private func makeBase(width: Int = 20, height: Int = 20) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // y 向上的上下文里，(0, height-10) 是画面左上角
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: height - 10, width: 10, height: 10))
        return context.makeImage()
    }

    /// 取「从顶部数第 y 行、第 x 列」的像素
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
        var data = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &data, width: 1, height: 1,
                                      bitsPerComponent: 8, bytesPerRow: 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (-1, -1, -1)
        }
        context.translateBy(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    func testBaseOrientationIsPreserved() throws {
        let base = try XCTUnwrap(makeBase())
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: base,
                                                              canvasSize: CGSize(width: 20, height: 20),
                                                              objects: [],
                                                              scale: 1))
        let topLeft = pixel(rendered, x: 2, y: 2)
        XCTAssertGreaterThan(topLeft.r, 200)
        XCTAssertLessThan(topLeft.g, 60)

        let bottomRight = pixel(rendered, x: 15, y: 15)
        XCTAssertGreaterThan(bottomRight.g, 200)
    }

    func testFilledRectLandsAtCanvasTopLeft() throws {
        let base = try XCTUnwrap(makeBase())
        var style = AnnotationStyle.default(for: .rect)
        style.filled = true
        style.color = RGBAColor(red: 0, green: 0, blue: 1, alpha: 1)
        let object = AnnotationObject(tool: .rect,
                                      rect: CGRect(x: 0, y: 12, width: 5, height: 5),
                                      style: style)

        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: base,
                                                              canvasSize: CGSize(width: 20, height: 20),
                                                              objects: [object],
                                                              scale: 1))
        // 画布 y=12 属于下半部分；翻转错了就会跑到上半部分
        let lower = pixel(rendered, x: 2, y: 14)
        XCTAssertGreaterThan(lower.b, 200)
        XCTAssertLessThan(lower.r, 60)

        let upper = pixel(rendered, x: 2, y: 4)
        XCTAssertGreaterThan(upper.r, 200)
    }

    func testRenderRespectsScale() throws {
        let base = try XCTUnwrap(makeBase())
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: base,
                                                              canvasSize: CGSize(width: 20, height: 20),
                                                              objects: [],
                                                              scale: 2))
        XCTAssertEqual(rendered.width, 40)
        XCTAssertEqual(rendered.height, 40)
    }

    func testSolidMosaicCoversRegion() throws {
        let base = try XCTUnwrap(makeBase())
        var style = AnnotationStyle.default(for: .mosaic)
        style.mosaicMode = .solid
        style.color = RGBAColor(red: 0, green: 0.6, blue: 0, alpha: 1)
        let object = AnnotationObject(tool: .mosaic,
                                      rect: CGRect(x: 10, y: 10, width: 8, height: 8),
                                      style: style)
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: base,
                                                              canvasSize: CGSize(width: 20, height: 20),
                                                              objects: [object],
                                                              scale: 1))
        let inside = pixel(rendered, x: 14, y: 14)
        XCTAssertLessThan(inside.r, 80)
        XCTAssertGreaterThan(inside.g, 100)
    }

    /// 回归：2x 渲染时标注也要按比例放大，不能画在「点」坐标上偏到左上角。
    func testRectScalesWithRetinaScale() throws {
        let base = try XCTUnwrap(makeBase(width: 40, height: 40))
        var style = AnnotationStyle.default(for: .rect)
        style.color = RGBAColor(red: 1, green: 0, blue: 0, alpha: 1)
        style.filled = true
        let object = AnnotationObject(tool: .rect,
                                      rect: CGRect(x: 10, y: 10, width: 20, height: 20),
                                      style: style)
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: base,
                                                              canvasSize: CGSize(width: 40, height: 40),
                                                              objects: [object],
                                                              scale: 2))
        XCTAssertEqual(rendered.width, 80)
        let inside = pixel(rendered, x: 55, y: 55)
        XCTAssertGreaterThan(inside.r, 200)
        XCTAssertLessThan(inside.g, 60)
        let outside = pixel(rendered, x: 70, y: 70)
        XCTAssertGreaterThan(outside.g, 200)
    }

    /// 旋转：90° 后 20x10 的横条应该变成竖条
    func testRotationIsApplied() throws {
        var style = AnnotationStyle.default(for: .rect)
        style.color = RGBAColor(red: 1, green: 0, blue: 0, alpha: 1)
        style.filled = true
        let object = AnnotationObject(tool: .rect,
                                      rect: CGRect(x: 40, y: 45, width: 20, height: 10),
                                      style: style,
                                      rotation: .pi / 2)
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: nil,
                                                              canvasSize: CGSize(width: 100, height: 100),
                                                              objects: [object],
                                                              scale: 1))
        let vertical = pixel(rendered, x: 50, y: 58)
        XCTAssertGreaterThan(vertical.r, 200)
        XCTAssertLessThan(vertical.g, 60)
        let horizontal = pixel(rendered, x: 58, y: 50)
        XCTAssertGreaterThan(horizontal.g, 200)
    }

    /// 粗细连续等比步进：一格一小步、越粗越快、永不越界、反向立即生效
    func testLineWidthProgressiveStep() {
        // 1pt 一格只涨 0.1（等比 1.12），不会一下跳到最粗
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 1, step: 1), 1.1, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 5, step: 1), 5.6, accuracy: 0.001)
        // 20pt 段倍率 1.2
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 20, step: 1), 24, accuracy: 0.001)
        // 反向立刻变细；最细夹在 1
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 20, step: -1), 16.7, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 1, step: -1), 1, accuracy: 0.001)
        // 最粗夹在 50
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 50, step: 1), 50, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedWidth(from: 50, step: -1), 38.5, accuracy: 0.001)

        // 从 1 连滚到顶：全程单调递增，任何一格都不跨过最大值
        var width: Double = 1
        var steps = 0
        while width < AnnotationStyle.maxLineWidth, steps < 200 {
            let next = AnnotationStyle.adjustedWidth(from: width, step: 1)
            XCTAssertGreaterThan(next, width)
            XCTAssertLessThanOrEqual(next, AnnotationStyle.maxLineWidth)
            XCTAssertLessThan(next - width, AnnotationStyle.maxLineWidth * 0.4, "一格不该跳掉四成量程")
            width = next
            steps += 1
        }
        XCTAssertEqual(width, AnnotationStyle.maxLineWidth)
        XCTAssertGreaterThan(steps, 10, "1 到 50 至少十几格，不能八格到底")
    }

    /// 字号：小字半磅、中段一磅、大字两磅，两端夹住
    func testFontSizeProgressiveStep() {
        XCTAssertEqual(AnnotationStyle.adjustedFontSize(from: 12, step: 1), 12.5, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedFontSize(from: 16, step: 1), 17, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedFontSize(from: 50, step: 1), 52, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedFontSize(from: 8, step: -1), 8, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.adjustedFontSize(from: 160, step: 1), 160, accuracy: 0.001)
    }

    /// 圆点直径：1pt→最小、50pt→最大、中间单调
    func testDotDiameterMonotonic() {
        XCTAssertEqual(AnnotationStyle.dotDiameter(for: 1), 5, accuracy: 0.001)
        XCTAssertEqual(AnnotationStyle.dotDiameter(for: 50), 22, accuracy: 0.001)
        var last: CGFloat = 0
        for width in stride(from: 1.0, through: 50.0, by: 1.0) {
            let d = AnnotationStyle.dotDiameter(for: width)
            XCTAssertGreaterThanOrEqual(d, last)
            last = d
        }
    }

    /// 圆形：四角不该有颜色，中心必须有
    func testEllipseSkipsCorners() throws {
        var style = AnnotationStyle.default(for: .rect)
        style.color = RGBAColor(red: 1, green: 0, blue: 0, alpha: 1)
        style.filled = true
        style.shape = .ellipse
        let object = AnnotationObject(tool: .rect,
                                      rect: CGRect(x: 10, y: 10, width: 80, height: 80),
                                      style: style)
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: nil,
                                                              canvasSize: CGSize(width: 100, height: 100),
                                                              objects: [object],
                                                              scale: 1))
        let corner = pixel(rendered, x: 13, y: 13)
        XCTAssertGreaterThan(corner.g, 200, "圆形四角应保持透明")
        let center = pixel(rendered, x: 50, y: 50)
        XCTAssertGreaterThan(center.r, 200)
        XCTAssertLessThan(center.g, 60)
    }

    /// 旋转后命中测试要按反旋转判断
    func testHitTestFollowsRotation() throws {
        var style = AnnotationStyle.default(for: .rect)
        style.filled = true
        let object = AnnotationObject(tool: .rect,
                                      rect: CGRect(x: 40, y: 45, width: 20, height: 10),
                                      style: style,
                                      rotation: .pi / 2)
        XCTAssertTrue(object.hitTest(CGPoint(x: 50, y: 58), tolerance: 0))
        XCTAssertFalse(object.hitTest(CGPoint(x: 58, y: 50), tolerance: 0))
    }

    func testTextRendersVisiblePixels() throws {
        let base = try XCTUnwrap(makeBase())
        var style = AnnotationStyle.default(for: .text)
        style.color = RGBAColor(red: 0, green: 0, blue: 0, alpha: 1)
        style.fontSize = 12
        let object = AnnotationObject(tool: .text,
                                      rect: CGRect(x: 0, y: 0, width: 20, height: 20),
                                      text: "AB",
                                      style: style)
        let rendered = try XCTUnwrap(AnnotationRenderer.render(base: base,
                                                              canvasSize: CGSize(width: 20, height: 20),
                                                              objects: [object],
                                                              scale: 1))
        var darkPixels = 0
        for x in 0..<20 {
            for y in 10..<20 where pixel(rendered, x: x, y: y).r < 128 {
                darkPixels += 1
            }
        }
        XCTAssertGreaterThan(darkPixels, 0, "文字区域应有可见像素")
    }
}


/// 滚轮闸门：一次滑动只放一档，且能反复一下一下调（这三点都现场翻车过）
final class ScrollStepGateTests: XCTestCase {

    private func trackpad(_ gate: inout ScrollStepGate,
                          start: TimeInterval,
                          events: Int,
                          delta: CGFloat = 24) -> Int {
        var steps = 0
        for index in 0..<events {
            let now = start + Double(index) * 0.008
            let phase: NSEvent.Phase = index == 0 ? .began : .changed
            if gate.step(now: now, phase: phase, momentumPhase: [], isPrecise: true, delta: delta) != nil {
                steps += 1
            }
        }
        // 收尾帧 delta 常为 0，也必须完成复位
        _ = gate.step(now: start + Double(events) * 0.008,
                      phase: .ended, momentumPhase: [], isPrecise: true, delta: 0)
        return steps
    }

    func testOneGestureYieldsSingleStep() {
        var gate = ScrollStepGate()
        XCTAssertEqual(trackpad(&gate, start: 100, events: 40), 1)
    }

    func testRepeatedGesturesKeepStepping() {
        var gate = ScrollStepGate()
        var total = 0
        // 连着滑五次，每次都要能调一档（用户反馈“只能调节两次”就是这里挂了）
        for round in 0..<5 {
            total += trackpad(&gate, start: 200 + Double(round) * 1.5, events: 30)
        }
        XCTAssertEqual(total, 5)
    }

    func testMomentumDoesNotConsumeStep() {
        var gate = ScrollStepGate()
        XCTAssertEqual(trackpad(&gate, start: 300, events: 10), 1)
        // 惯性阶段的几十个事件：既不能调档，也不能把下一手势吃掉
        for index in 0..<40 {
            let now = 300.5 + Double(index) * 0.01
            let step = gate.step(now: now, phase: .changed, momentumPhase: .changed,
                                 isPrecise: true, delta: 20)
            XCTAssertNil(step)
        }
        XCTAssertEqual(trackpad(&gate, start: 302, events: 30), 1)
    }

    func testPhaseMissingStillStepsOnce() {
        var gate = ScrollStepGate()
        var steps = 0
        for index in 0..<30 {
            let now = 400 + Double(index) * 0.01
            if gate.step(now: now, phase: [], momentumPhase: [], isPrecise: true, delta: 30) != nil {
                steps += 1
            }
        }
        XCTAssertEqual(steps, 1)
    }

    func testStuckPhaseStillRespondsAfterCooldown() {
        var gate = ScrollStepGate()
        // 模拟设备一直发 .changed、从不发 ended：既要能继续调，也不能一滑到底
        var steps = 0
        for index in 0..<200 {   // 2 秒、每 10ms 一个事件
            let now = 600 + Double(index) * 0.01
            if gate.step(now: now, phase: .changed, momentumPhase: [],
                         isPrecise: true, delta: 20) != nil {
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 1, "相位停不下来也必须能继续调")
        XCTAssertLessThan(steps, 12, "也不能一滑到底")
    }

    func testMouseWheelStepsPerNotch() {
        var gate = ScrollStepGate()
        var steps = 0
        for index in 0..<3 {
            if gate.step(now: 500 + Double(index) * 0.02, phase: [], momentumPhase: [],
                         isPrecise: false, delta: 1) != nil {
                steps += 1
            }
        }
        XCTAssertEqual(steps, 3, "鼠标滚轮一格就是一档")
    }
}


/// 统一排版引擎：宽高必须来自 TextKit 真实布局，且三种模式行为分明
final class TextLayoutEngineTests: XCTestCase {

    private func style(size: Double = 20) -> AnnotationStyle {
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = size
        return style
    }

    func testAutoWidthGrowsAndShrinks() {
        let style = style()
        let one = TextLayoutEngine.measure(text: "1", style: style, mode: .autoWidth)
        let three = TextLayoutEngine.measure(text: "111", style: style, mode: .autoWidth)
        let six = TextLayoutEngine.measure(text: "111111", style: style, mode: .autoWidth)
        XCTAssertGreaterThan(three.width, one.width)
        XCTAssertGreaterThan(six.width, three.width)
        // 自动宽度不换行：再多也只有一行高
        XCTAssertEqual(six.height, one.height, accuracy: 1)
    }

    func testEmptyTextHasOneLineHeight() {
        let style = style()
        let empty = TextLayoutEngine.measure(text: "", style: style, mode: .autoWidth)
        let one = TextLayoutEngine.measure(text: "国", style: style, mode: .autoWidth)
        XCTAssertEqual(empty.height, one.height, accuracy: 1)
        XCTAssertLessThan(empty.width, 1)
    }

    func testFixedWidthKeepsWidthAndWraps() {
        let style = style()
        let text = "这是一段用来换行的比较长的文字"
        let auto = TextLayoutEngine.measure(text: text, style: style, mode: .autoWidth)
        let fixed = TextLayoutEngine.measure(text: text, style: style, mode: .fixedWidth(60))
        XCTAssertEqual(fixed.width, 60, accuracy: 0.5, "定宽模式宽度必须就是设定值")
        XCTAssertGreaterThan(fixed.height, auto.height, "定宽后必须换行变高")
        XCTAssertGreaterThan(auto.width, 60, "自动模式应当是一整行")
    }

    func testNewlineAddsALine() {
        let style = style()
        let single = TextLayoutEngine.measure(text: "abc", style: style, mode: .autoWidth)
        let double = TextLayoutEngine.measure(text: "abc\ndef", style: style, mode: .autoWidth)
        XCTAssertEqual(double.height, single.height * 2, accuracy: 2)
    }

    func testStyleChangeChangesSize() {
        let small = style(size: 14)
        let big = style(size: 28)
        let a = TextLayoutEngine.measure(text: "文字", style: small, mode: .autoWidth)
        let b = TextLayoutEngine.measure(text: "文字", style: big, mode: .autoWidth)
        XCTAssertGreaterThan(b.width, a.width)
        XCTAssertGreaterThan(b.height, a.height)
    }

    func testBoldIsWiderThanRegular() {
        var regular = style()
        regular.bold = false
        var bold = style()
        bold.bold = true
        let a = TextLayoutEngine.measure(text: "mmmm", style: regular, mode: .autoWidth)
        let b = TextLayoutEngine.measure(text: "mmmm", style: bold, mode: .autoWidth)
        XCTAssertGreaterThanOrEqual(b.width, a.width)
    }

    func testOverwriteModeKeepsText() {
        // 切换模式不能动文字内容，也不该因为换模式把文字挤没
        var object = AnnotationObject(tool: .text,
                                      rect: .zero,
                                      text: "切换模式",
                                      style: style(),
                                      layoutMode: .autoWidth)
        let autoSize = TextLayoutEngine.measure(text: object.text ?? "", style: object.style, mode: object.layoutMode)
        object.rect.size = autoSize
        object.layoutMode = .fixedWidth(40)
        let fixedSize = TextLayoutEngine.measure(text: object.text ?? "", style: object.style, mode: object.layoutMode)
        XCTAssertEqual(object.text, "切换模式")
        XCTAssertEqual(fixedSize.width, 40, accuracy: 0.5)
        XCTAssertGreaterThan(fixedSize.height, autoSize.height)
    }
}


/// 编辑器（真实 NSTextView）与统一排版引擎必须给出同一份尺寸。
/// 这条如果红了，说明「看到的」和「算出来的」又分家了。
final class TextEditorLayoutParityTests: XCTestCase {

    private func makeEditor(text: String, style: AnnotationStyle, mode: TextLayoutMode) -> NSTextView {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.isRichText = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = CGSize(width: mode.fixedWidth ?? 1_000_000, height: 1_000_000)
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textStorage?.setAttributedString(NSAttributedString(string: text,
                                                                 attributes: TextMetrics.attributes(for: style)))
        view.typingAttributes = TextMetrics.attributes(for: style)
        if let container = view.textContainer, let manager = view.layoutManager {
            manager.ensureLayout(for: container)
        }
        return view
    }

    private func usedSize(_ view: NSTextView) -> CGSize {
        guard let container = view.textContainer, let manager = view.layoutManager else { return .zero }
        var used = manager.usedRect(for: container)
        if manager.extraLineFragmentTextContainer != nil {
            used = used.union(manager.extraLineFragmentRect)
        }
        return CGSize(width: ceil(used.width), height: ceil(used.height))
    }

    func testAutoWidthParity() {
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = 22
        let text = "中英混排 abc 123"
        let engine = TextLayoutEngine.measure(text: text, style: style, mode: .autoWidth)
        let editor = makeEditor(text: text, style: style, mode: .autoWidth)
        let actual = usedSize(editor)
        XCTAssertEqual(actual.width, engine.width, accuracy: 1.5)
        XCTAssertEqual(actual.height, engine.height, accuracy: 1.5)
    }

    func testFixedWidthParity() {
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = 18
        let text = "固定宽度之后这段文字必须换行才能放下"
        let engine = TextLayoutEngine.measure(text: text, style: style, mode: .fixedWidth(80))
        let editor = makeEditor(text: text, style: style, mode: .fixedWidth(80))
        let actual = usedSize(editor)
        XCTAssertEqual(engine.width, 80, accuracy: 0.5)
        XCTAssertEqual(actual.height, engine.height, accuracy: 1.5, "换行行数必须一致")
    }

    func testMultilineParity() {
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = 20
        let text = "第一行\n第二行"
        let engine = TextLayoutEngine.measure(text: text, style: style, mode: .autoWidth)
        let editor = makeEditor(text: text, style: style, mode: .autoWidth)
        XCTAssertEqual(usedSize(editor).height, engine.height, accuracy: 1.5)
    }
}
