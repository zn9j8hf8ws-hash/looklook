import XCTest
@testable import looklook

final class ScreenGeometryTests: XCTestCase {

    func testQuartzAppKitRoundTrip() {
        let geometry = ScreenGeometry(primaryHeight: 1080)
        let appKit = CGRect(x: 100, y: 200, width: 300, height: 150)
        let quartz = geometry.quartzRect(fromAppKit: appKit)
        XCTAssertEqual(quartz.minX, 100, accuracy: 0.001)
        XCTAssertEqual(quartz.minY, 730, accuracy: 0.001)
        XCTAssertEqual(geometry.appKitRect(fromQuartz: quartz), appKit)
    }

    func testPointConversionIsSymmetric() {
        let geometry = ScreenGeometry(primaryHeight: 1440)
        let point = CGPoint(x: 320, y: 900)
        let quartz = geometry.quartzPoint(fromAppKit: point)
        XCTAssertEqual(quartz.y, 540, accuracy: 0.001)
        XCTAssertEqual(geometry.appKitPoint(fromQuartz: quartz), point)
    }

    func testNormalizedRectFromReverseDrag() {
        let rect = SelectionMath.normalized(from: CGPoint(x: 500, y: 400), to: CGPoint(x: 200, y: 100))
        XCTAssertEqual(rect, CGRect(x: 200, y: 100, width: 300, height: 300))
    }

    func testClampedRejectsTinySelection() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertNil(SelectionMath.clamped(CGRect(x: 10, y: 10, width: 0.4, height: 0.4), to: bounds))
        XCTAssertNil(SelectionMath.clamped(CGRect(x: 200, y: 200, width: 10, height: 10), to: bounds))
    }

    func testNudgeKeepsSelectionInsideBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let rect = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertEqual(SelectionMath.nudged(rect, dx: -5, dy: -5, bounds: bounds).origin, CGPoint(x: 0, y: 0))
        XCTAssertEqual(SelectionMath.nudged(rect, dx: 95, dy: 95, bounds: bounds).maxX, 100)
    }

    func testAnchorHitTest() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        XCTAssertEqual(SelectionMath.anchor(at: CGPoint(x: 100, y: 100), in: rect, tolerance: 5), .topLeft)
        XCTAssertEqual(SelectionMath.anchor(at: CGPoint(x: 200, y: 100), in: rect, tolerance: 5), .top)
        XCTAssertEqual(SelectionMath.anchor(at: CGPoint(x: 300, y: 150), in: rect, tolerance: 5), .right)
        XCTAssertNil(SelectionMath.anchor(at: CGPoint(x: 200, y: 150), in: rect, tolerance: 5))
    }

    func testResizeKeepsMinimumSize() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let resized = SelectionMath.resized(rect, anchor: .topLeft, to: CGPoint(x: 400, y: 400), bounds: bounds)
        XCTAssertGreaterThanOrEqual(resized.width, 1)
        XCTAssertGreaterThanOrEqual(resized.height, 1)
    }

    // MARK: - 合成计划

    func testCompositePlanSingleDisplayUsesPixelScale() {
        let display = DisplayGeometry(displayID: 1,
                                      quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                      pixelSize: CGSize(width: 2880, height: 1800))
        let plan = CompositePlanner.plan(selection: CGRect(x: 100, y: 100, width: 200, height: 100),
                                         displays: [display])
        XCTAssertEqual(plan?.pixelSize, CGSize(width: 400, height: 200))
        XCTAssertEqual(plan?.tiles.count, 1)
        XCTAssertEqual(plan?.tiles.first?.source, CGRect(x: 200, y: 200, width: 400, height: 200))
    }

    func testCompositePlanAcrossMixedScaleDisplays() {
        let left = DisplayGeometry(displayID: 1,
                                   quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                   pixelSize: CGSize(width: 2880, height: 1800))
        let right = DisplayGeometry(displayID: 2,
                                    quartzFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                                    pixelSize: CGSize(width: 1920, height: 1080))
        let plan = CompositePlanner.plan(selection: CGRect(x: 700, y: 100, width: 2400, height: 300),
                                         displays: [left, right])

        // 右屏覆盖面积更大（1660×300 > 740×300），以 1x 为基准
        XCTAssertEqual(plan?.pixelSize, CGSize(width: 2400, height: 300))
        XCTAssertEqual(plan?.tiles.count, 2)

        guard let tiles = plan?.tiles else {
            XCTFail("expected composite tiles")
            return
        }
        let sorted = tiles.sorted { $0.destination.minX < $1.destination.minX }
        XCTAssertEqual(sorted[0].destination, CGRect(x: 0, y: 0, width: 740, height: 300))
        XCTAssertEqual(sorted[0].source, CGRect(x: 1400, y: 200, width: 1480, height: 600))
        XCTAssertEqual(sorted[1].destination, CGRect(x: 740, y: 0, width: 1660, height: 300))
        XCTAssertEqual(sorted[1].source, CGRect(x: 0, y: 100, width: 1660, height: 300))
    }

    func testCompositePlanReturnsNilForEmptySelection() {
        let display = DisplayGeometry(displayID: 1,
                                      quartzFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
                                      pixelSize: CGSize(width: 200, height: 200))
        XCTAssertNil(CompositePlanner.plan(selection: CGRect(x: 500, y: 500, width: 10, height: 10),
                                           displays: [display]))
    }
}
