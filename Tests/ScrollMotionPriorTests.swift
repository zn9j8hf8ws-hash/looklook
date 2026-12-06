import XCTest
@testable import looklook

final class ScrollMotionPriorTests: XCTestCase {

    /// 先验的像素数只由"点数 × 本次采集的 pixels-per-point"决定，
    /// 换机器/换分辨率/换缩放模式都只是 scale 变化，不需要重新标定
    func testExpectedPixelsScaleWithCaptureNotWithMachine() {
        var prior = ScrollMotionPrior()
        for i in 0..<10 { prior.ingest(points: 10, at: Double(i) * 0.01) }

        XCTAssertEqual(prior.expectedPixels(scale: 1, at: 0.2), 100)
        XCTAssertEqual(prior.expectedPixels(scale: 2, at: 0.2), 200)
        XCTAssertEqual(prior.expectedPixels(scale: 3, at: 0.2), 300)
        XCTAssertEqual(prior.expectedPixels(scale: 1.5, at: 0.2), 150)
    }

    /// 手势停了就不再有先验，避免拿旧增量当成"这一帧应该走多少"
    func testPriorExpiresAfterSettle() {
        var prior = ScrollMotionPrior()
        prior.ingest(points: 120, at: 10)
        XCTAssertEqual(prior.expectedPixels(scale: 2, at: 10.1), 240)
        XCTAssertNil(prior.expectedPixels(scale: 2, at: 10.6))
    }

    /// 反向滚动必须结清上一段，不能正负抵消
    func testReversalResetsAccumulation() {
        var prior = ScrollMotionPrior()
        prior.ingest(points: 100, at: 1)
        prior.ingest(points: -100, at: 1.05)
        XCTAssertEqual(prior.accumulatedPoints, -100)
    }

    /// 微动不产生先验
    func testTinyMotionGivesNoPrior() {
        var prior = ScrollMotionPrior()
        prior.ingest(points: 8, at: 1)
        XCTAssertNil(prior.expectedPixels(scale: 2, at: 1.05))
    }
}
