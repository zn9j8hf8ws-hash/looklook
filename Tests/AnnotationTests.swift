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

    /// 粗细档位：1/5/10/15/20/30/40/50，滚轮逐档跳，越界夹住
    func testLineWidthSteps() {
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 1, up: true), 5)
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 5, up: true), 10)
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 50, up: true), 50)
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 1, up: false), 1)
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 20, up: false), 15)
        // 不在档位上的旧值先吸附
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 3, up: true), 5)
        XCTAssertEqual(AnnotationStyle.steppedWidth(from: 3, up: false), 1)
        XCTAssertEqual(AnnotationStyle.lineWidthSteps.count, 8)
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
