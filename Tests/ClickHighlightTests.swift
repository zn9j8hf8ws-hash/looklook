import CoreImage
import XCTest
@testable import looklook

final class ClickHighlightTests: XCTestCase {

    private let region = CGRect(x: 100, y: 200, width: 100, height: 100)
    private let output = CGSize(width: 200, height: 200)

    func testCenterClickMapsToCenter() {
        let frame = ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                         outputSize: output, elapsed: 0.2)
        XCTAssertNotNil(frame)
        XCTAssertEqual(frame!.scope.midX, 100, accuracy: 0.5)
        XCTAssertEqual(frame!.scope.midY, 100, accuracy: 0.5)
    }

    func testDiameterScalesWithOutput() {
        // 半径 26pt，2 倍像素 → 直径 104
        let frame = ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                         outputSize: output, elapsed: 0.2)
        XCTAssertEqual(frame!.scope.width, 104, accuracy: 0.5)
        XCTAssertEqual(frame!.scope.height, 104, accuracy: 0.5)
    }

    func testTopOfRegionMapsToTopOfFrame() {
        // quartz 的 y 向下，CIImage 的 y 向上：区域顶部的点击应落在成片上方
        let frame = ClickHighlight.frame(point: CGPoint(x: 150, y: 210), region: region,
                                         outputSize: output, elapsed: 0.2)
        XCTAssertEqual(frame!.scope.midY, 180, accuracy: 0.5)
    }

    func testAppearScaleThenHoldThenFade() {
        let start = ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                         outputSize: output, elapsed: 0)
        let hold = ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                        outputSize: output, elapsed: 0.2)
        let end = ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                       outputSize: output, elapsed: 0.5)
        XCTAssertEqual(start!.alpha, 1, accuracy: 0.001)
        XCTAssertLessThan(start!.scope.width, hold!.scope.width)
        XCTAssertEqual(end!.alpha, 0, accuracy: 0.001)
    }

    func testOutOfTimeWindowReturnsNil() {
        XCTAssertNil(ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                          outputSize: output, elapsed: 0.6))
        XCTAssertNil(ClickHighlight.frame(point: CGPoint(x: 150, y: 250), region: region,
                                          outputSize: output, elapsed: -0.1))
    }

    func testClickOutsideRegionReturnsNil() {
        XCTAssertNil(ClickHighlight.frame(point: CGPoint(x: 20, y: 20), region: region,
                                          outputSize: output, elapsed: 0.2))
    }

    func testCompositeDrawsRingOnFlatBackground() {
        // 固定灰底上合成，取同一行两个点：环上应该有明显变化，圆心附近应保持底色
        let size = 200
        guard let ring = ClickHighlight.ringImage() else { return XCTFail("ring nil") }
        let background = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
        let frame = ClickHighlight.Frame(scope: CGRect(x: 50, y: 50, width: 100, height: 100), alpha: 1)
        let composed = ClickHighlight.composite(ring: ring, over: background, frame: frame)

        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cg = CIContext().createCGImage(composed, from: CGRect(x: 0, y: 0, width: size, height: size)) else {
            return XCTFail("render failed")
        }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))

        func value(x: Int, y: Int) -> Int {
            Int(pixels[(y * size + x) * 4])
        }
        let center = value(x: 100, y: 100)
        // 环在 100px 框里半径约 33–43，白色描边落在 35 左右
        let onRing = (33...43).map { abs(value(x: 100 + $0, y: 100) - center) }.max() ?? 0
        XCTAssertLessThan(abs(center - 128), 12, "圆心应接近底色")
        XCTAssertGreaterThan(onRing, 60, "环上应明显区别于底色")
    }

    func testRingImageIsNotBlank() {
        guard let ring = ClickHighlight.ringImage() else { return XCTFail("ring image nil") }
        XCTAssertEqual(ring.width, 128)
        XCTAssertEqual(ring.height, 128)
    }
}
