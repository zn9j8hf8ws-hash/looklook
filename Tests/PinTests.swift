import XCTest
import AppKit
@testable import looklook

/// 贴图几何：缩放/透明度夹取、落点夹进屏幕、多张错开
final class PinGeometryTests: XCTestCase {

    func testScaleStepsAndClamps() {
        XCTAssertEqual(PinGeometry.scaled(1, steps: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(PinGeometry.scaled(1, steps: 1), 1.1, accuracy: 0.0001)
        XCTAssertGreaterThan(PinGeometry.scaled(1, steps: 1), 1)
        XCTAssertLessThan(PinGeometry.scaled(1, steps: -1), 1)
        XCTAssertEqual(PinGeometry.scaled(1, steps: 1000), PinGeometry.maxScale, accuracy: 0.001)
        XCTAssertEqual(PinGeometry.scaled(1, steps: -1000), PinGeometry.minScale, accuracy: 0.001)
    }

    func testOpacityNeverGoesInvisible() {
        XCTAssertEqual(PinGeometry.opacity(1, steps: -1000), 0.2, accuracy: 0.001)
        XCTAssertEqual(PinGeometry.opacity(0.5, steps: 1000), 1, accuracy: 0.001)
    }

    /// 一次大滑动不能一步冲到底：单事件最多一档，累计 40pt 才一档
    func testZoomGateTakesManySmallStepsForOneGesture() {
        var gate = PinZoomGate()
        var steps = 0
        // 触控板一次手势：60 个事件、每个 delta 10（真实场景常见量级）
        for i in 0..<60 {
            let phase: NSEvent.Phase = i == 0 ? .began : []
            steps += gate.steps(now: Double(i) * 0.008, phase: phase,
                                momentumPhase: [], isPrecise: true, delta: 10)
            XCTAssertLessThanOrEqual(steps, 15, "一次手势不能瞬间到顶")
        }
        // 累计 600pt / 40pt 一档 = 15 档
        XCTAssertEqual(steps, 15)
    }

    /// 单个巨大 delta 也只走一档
    func testZoomGateCapsOneEventToOneStep() {
        var gate = PinZoomGate()
        XCTAssertEqual(gate.steps(now: 1, phase: [], momentumPhase: [], isPrecise: true, delta: 5000), 1)
    }

    /// 惯性阶段不缩放
    func testZoomGateIgnoresMomentum() {
        var gate = PinZoomGate()
        XCTAssertEqual(gate.steps(now: 1, phase: [], momentumPhase: .changed, isPrecise: true, delta: 400), 0)
    }

    /// 鼠标滚轮一格一档，慢慢滚能停住
    func testMouseWheelOneNotchOneStep() {
        var gate = PinZoomGate()
        XCTAssertEqual(gate.steps(now: 1, phase: [], momentumPhase: [], isPrecise: false, delta: 1), 1)
        XCTAssertEqual(gate.steps(now: 1.1, phase: [], momentumPhase: [], isPrecise: false, delta: 1), 1)
        XCTAssertEqual(gate.steps(now: 1.2, phase: [], momentumPhase: [], isPrecise: false, delta: -1), -1)
    }

    func testOriginStaysInsideVisibleFrame() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 200, height: 100)
        let nearCorner = PinGeometry.origin(centeredAt: CGPoint(x: 10, y: 10), size: size, in: visible)
        XCTAssertGreaterThanOrEqual(nearCorner.x, visible.minX)
        XCTAssertGreaterThanOrEqual(nearCorner.y, visible.minY)
        XCTAssertLessThanOrEqual(nearCorner.x + size.width, visible.maxX)

        let farCorner = PinGeometry.origin(centeredAt: CGPoint(x: 5000, y: 5000), size: size, in: visible)
        XCTAssertLessThanOrEqual(farCorner.x + size.width, visible.maxX)
        XCTAssertLessThanOrEqual(farCorner.y + size.height, visible.maxY)
    }

    func testCascadeOffsetsDoNotOverlapExactly() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 200, height: 100)
        let base = CGPoint(x: 400, y: 400)
        let a = PinGeometry.cascaded(base, index: 0, size: size, in: visible)
        let b = PinGeometry.cascaded(base, index: 1, size: size, in: visible)
        XCTAssertNotEqual(a, b)
        XCTAssertLessThanOrEqual(b.x + size.width, visible.maxX)
    }
}

/// 多贴图生命周期：五张共存、关闭一张不影响其他、穿透开关可恢复
@MainActor
final class PinManagerTests: XCTestCase {

    private func makeImage(width: Int = 120, height: Int = 80) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    func testFivePinsCoexistAndCloseIndependently() throws {
        let manager = PinManager.shared
        manager.closeAll()
        let image = try XCTUnwrap(makeImage())
        let size = CGSize(width: 120, height: 80)

        var created: [PinWindow] = []
        for _ in 0..<5 {
            let pin = try XCTUnwrap(manager.pin(image: image, pointSize: size, at: CGPoint(x: 500, y: 500)))
            created.append(pin)
        }
        XCTAssertEqual(manager.count, 5, "五张贴图必须同时存在")

        // 每张都有自己的 id，且都能独立缩放
        XCTAssertEqual(Set(created.map { $0.pinID }).count, 5)
        let scaled = created[0]
        scaled.applyScale(2)
        XCTAssertEqual(scaled.scale, 2, accuracy: 0.001)
        XCTAssertEqual(scaled.frame.width, size.width * 2, accuracy: 0.5)
        XCTAssertEqual(manager.count, 5, "缩放一张不影响数量")

        // 关闭一张，其余还在
        manager.close(created[2])
        XCTAssertEqual(manager.count, 4)
        XCTAssertFalse(manager.pins.contains { $0 === created[2] })

        // 穿透开关作用于全部，且可以恢复
        manager.toggleClickThrough()
        XCTAssertTrue(manager.isClickThrough)
        XCTAssertTrue(manager.pins.allSatisfy { $0.ignoresMouseEvents })
        manager.toggleClickThrough()
        XCTAssertFalse(manager.isClickThrough)
        XCTAssertTrue(manager.pins.allSatisfy { !$0.ignoresMouseEvents })

        manager.closeAll()
        XCTAssertEqual(manager.count, 0)
    }

    func testPinLocalImageFileAndResetScale() throws {
        let manager = PinManager.shared
        manager.closeAll()

        // 造一张 200×100 的 PNG 落到临时目录
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor.systemRed.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pin-test-\(UUID().uuidString).png")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let created = manager.pinImageFiles([url], at: CGPoint(x: 500, y: 500))
        XCTAssertEqual(created, 1)
        let pin = try XCTUnwrap(manager.pins.first)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        XCTAssertEqual(pin.baseSize.width, 200 / scale, accuracy: 0.5, "像素要按屏幕倍率换成点")
        XCTAssertEqual(pin.baseSize.height, 100 / scale, accuracy: 0.5)

        pin.applyScale(2)
        manager.resetAllScales()
        XCTAssertEqual(pin.scale, 1, accuracy: 0.001)

        // 非图片文件不产生贴图，也不能崩
        let txt = FileManager.default.temporaryDirectory.appendingPathComponent("pin-test-\(UUID().uuidString).txt")
        try "not an image".write(to: txt, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: txt) }
        XCTAssertEqual(manager.pinImageFiles([txt]), 0)

        manager.closeAll()
        XCTAssertEqual(manager.count, 0)
    }

    func testTextPinUsesTextContentAndZoomsByFont() throws {
        let manager = PinManager.shared
        manager.closeAll()
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = 14
        let pin = try XCTUnwrap(manager.pin(text: "文字贴图\n第二行", style: style, at: CGPoint(x: 600, y: 600)))
        guard case let .text(text, _) = pin.content else {
            return XCTFail("文字贴图的内容必须是 .text，不能是位图")
        }
        XCTAssertEqual(text, "文字贴图\n第二行")
        let before = pin.frame.width
        pin.applyScale(2)
        XCTAssertEqual(pin.scale, 2, accuracy: 0.001)
        XCTAssertGreaterThan(pin.frame.width, before, "字号放大后窗口要跟着变宽")
        manager.closeAll()
        XCTAssertEqual(manager.count, 0)
    }

    func testInvalidSizeIsRejected() throws {
        let image = try XCTUnwrap(makeImage())
        let manager = PinManager.shared
        manager.closeAll()
        XCTAssertNil(manager.pin(image: image, pointSize: CGSize.zero))
        XCTAssertEqual(manager.count, 0)
    }
}
