import XCTest
@testable import looklook

/// D-090：边界对比度按底片明暗分档，装饰发丝线不再套功能控件的 3:1 门槛。
final class ContrastCriteriaTests: XCTestCase {

    func testDarkBackdropStillRequiresThreeToOne() {
        let band = ToolbarContrastSelfTest.borderCriterion(forBackdropLuminance: 0)
        XCTAssertEqual(band.lower, 3.0)
        XCTAssertNil(band.upper, "深底越清楚越好，不该有上界")
        XCTAssertTrue(band.contains(3.0))
        XCTAssertTrue(band.contains(18.76), "黑底实测 18.76 必须通过")
        XCTAssertFalse(band.contains(2.9))
    }

    func testNearWhiteBackdropAllowsSubtleButVisibleLine() {
        let band = ToolbarContrastSelfTest.borderCriterion(forBackdropLuminance: 255)
        XCTAssertEqual(band.upper, 1.6)
        XCTAssertTrue(band.contains(1.22), "白底实测 1.22 应判通过")
        XCTAssertFalse(band.contains(1.05), "低于 1.15 等于看不见")
        XCTAssertFalse(band.contains(2.0), "超过 1.6 说明被调成了黑框")
    }

    func testMidBackdropHasNoUpperBound() {
        // 彩色底片（约 L=138）：背景变暗，亮边对比度天然升高，不应被上界误杀
        let band = ToolbarContrastSelfTest.borderCriterion(forBackdropLuminance: 138)
        XCTAssertNil(band.upper, "中间档不设上界，否则会误杀彩色底")
        XCTAssertTrue(band.contains(3.67), "彩色底实测 3.67 应判通过")
        XCTAssertFalse(band.contains(1.0))
    }
}
