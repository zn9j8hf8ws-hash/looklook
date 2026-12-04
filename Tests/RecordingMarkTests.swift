import AppKit
import XCTest
@testable import looklook

final class RecordingMarkTests: XCTestCase {

    private func mark(_ kind: RecordingMark.Kind = .rect) -> RecordingMark {
        RecordingMark(kind: kind, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 60),
                      color: .systemRed, lineWidth: 4)
    }

    func testRasterizeMatchesOutputSize() {
        let image = RecordingAnnotationStore.rasterize(mark(), size: CGSize(width: 320, height: 200), scale: 2)
        XCTAssertNotNil(image)
        XCTAssertEqual(image?.extent, CGRect(x: 0, y: 0, width: 320, height: 200))
    }

    func testRasterizePutsPixelsInsideMark() {
        guard let image = RecordingAnnotationStore.rasterize(mark(), size: CGSize(width: 320, height: 200), scale: 2),
              let cg = CIContext().createCGImage(image, from: image.extent) else {
            return XCTFail("rasterize failed")
        }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return XCTFail("context failed")
        }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        func alpha(atX x: Int, y: Int) -> Int { Int(data[(y * width + x) * 4 + 3]) }

        // 矩形左边框（画布 x=10 → 像素 20）应有像素；矩形内部应为空
        let borderColumn = (0..<height).map { alpha(atX: 20, y: $0) }.max() ?? 0
        let insideAlpha = alpha(atX: 120, y: 100)
        XCTAssertGreaterThan(borderColumn, 200, "左边框应该画出来")
        XCTAssertEqual(insideAlpha, 0, "矩形内部不该被填充")
    }

    func testArrowHeadSitsAtEndPoint() {
        let arrow = RecordingMark(kind: .arrow, start: CGPoint(x: 40, y: 60), end: CGPoint(x: 200, y: 60),
                                  color: .systemRed, lineWidth: 3)
        guard let image = RecordingAnnotationStore.rasterize(arrow, size: CGSize(width: 240, height: 120), scale: 1),
              let cg = CIContext().createCGImage(image, from: image.extent) else {
            return XCTFail("rasterize failed")
        }
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return XCTFail("context failed")
        }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        // 位图 y 向上：画布 y=60 对应像素 y=120-60=60（对称，不用换算）
        func alphaArea(cx: Int, cy: Int, radius: Int) -> Int {
            var total = 0
            for y in max(0, cy - radius)...min(height - 1, cy + radius) {
                for x in max(0, cx - radius)...min(width - 1, cx + radius) {
                    total += Int(data[(y * width + x) * 4 + 3])
                }
            }
            return total
        }
        let nearHead = alphaArea(cx: 200, cy: 60, radius: 10)
        let nearTail = alphaArea(cx: 40, cy: 60, radius: 6)
        XCTAssertGreaterThan(nearHead, nearTail * 2, "箭头头部应该在 end 点，且比尾部厚")
    }

    func testVisibleWindowHoldsThenFades() {
        let store = RecordingAnnotationStore()
        store.attach(outputSize: CGSize(width: 200, height: 100), regionSize: CGSize(width: 100, height: 50))
        XCTAssertTrue(store.append(mark(), at: 1.0))

        XCTAssertEqual(store.visible(at: 1.5).count, 1)
        XCTAssertEqual(store.visible(at: 1.5).first?.alpha ?? 0, 1, accuracy: 0.001)

        let fading = store.visible(at: 4.25)
        XCTAssertEqual(fading.count, 1)
        XCTAssertEqual(fading.first?.alpha ?? 1, 0.5, accuracy: 0.06)

        XCTAssertTrue(store.visible(at: 4.8).isEmpty)
        XCTAssertTrue(store.visible(at: 6.0).isEmpty)
    }

    func testClearDropsEverything() {
        let store = RecordingAnnotationStore()
        store.attach(outputSize: CGSize(width: 100, height: 100), regionSize: CGSize(width: 50, height: 50))
        store.append(mark(), at: 0)
        XCTAssertEqual(store.count, 1)
        store.clear()
        XCTAssertEqual(store.count, 0)
    }

    func testAppendBeforeAttachIsRejected() {
        let store = RecordingAnnotationStore()
        XCTAssertFalse(store.append(mark(), at: 0))
        XCTAssertEqual(store.count, 0)
    }

    /// 回归：录制真正开始时，show(text:) 之后必须还能看到「标注」
    @MainActor func testHUDShowsAnnotateWhenCaptureStarts() {
        let hud = RecordingHUD()
        // 启动那一刻：倒计时刚藏起来，紧接着要露出
        hud.hideControls()
        hud.show(text: "00:00", detail: "正在启动…")
        XCTAssertFalse(hud.controlsVisible, "hideControls 之后应还没露出")

        hud.showControls()
        XCTAssertTrue(hud.controlsVisible, "开始录制后标注/暂停必须可见")

        // 计时刷新改文案不能把按钮再藏回去（这就是之前的 bug）
        hud.show(text: "00:01", detail: "正在启动…")
        hud.update(elapsed: 1, paused: false)
        XCTAssertTrue(hud.controlsVisible)
    }

    /// 回归：倒计时阶段只留停止/丢弃
    @MainActor func testHUDHidesControlsDuringCountdown() {
        let hud = RecordingHUD()
        hud.showControls()
        hud.show(text: "3", detail: "3 秒后开始录制")
        hud.hideControls()
        XCTAssertFalse(hud.controlsVisible)
    }

    /// 成片位图的方向：内容必须落在 start→end 这条对角线上，上下镜像后的位置必须是空的
    func testRasterizeKeepsOrientation() throws {
        let mark = RecordingMark(kind: .arrow,
                                 start: CGPoint(x: 20, y: 20), end: CGPoint(x: 180, y: 160),
                                 color: .systemRed, lineWidth: 4)
        let size = CGSize(width: 200, height: 200)
        let image = try XCTUnwrap(RecordingAnnotationStore.rasterize(mark, size: size, scale: 1))

        let width = 200, height = 200
        var data = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(image, toBitmap: &data, rowBytes: width * 4,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())

        func redCount(cx: Int, cy: Int, radius: Int = 10) -> Int {
            var count = 0
            for y in max(0, cy - radius)...min(height - 1, cy + radius) {
                for x in max(0, cx - radius)...min(width - 1, cx + radius) {
                    let index = (y * width + x) * 4
                    if data[index] > 150, data[index + 1] < 110, data[index + 2] < 110 { count += 1 }
                }
            }
            return count
        }

        XCTAssertGreaterThan(redCount(cx: 180, cy: 160), 0, "终点附近应有标注")
        XCTAssertGreaterThan(redCount(cx: 20, cy: 20), 0, "起点附近应有标注")
        // 上下镜像后的两个位置必须是空的：y=160 镜像到 y=40，y=20 镜像到 y=180
        XCTAssertEqual(redCount(cx: 180, cy: 40), 0, "标注被上下镜像了")
        XCTAssertEqual(redCount(cx: 20, cy: 180), 0, "标注被上下镜像了")
    }
}
