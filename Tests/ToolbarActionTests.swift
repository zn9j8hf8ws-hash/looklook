import XCTest
@testable import looklook

final class ToolbarActionTests: XCTestCase {

    func testRecordButtonIsClickable() {
        XCTAssertTrue(ToolbarAction.record.isImplementedInCurrentStage)
    }

    func testScrollCaptureButtonIsClickable() {
        XCTAssertTrue(ToolbarAction.scrollCapture.isImplementedInCurrentStage)
    }

    func testUnfinishedActionsStayGrey() {
        // 荧光笔、橡皮擦仍未做（用户已明确不做），按钮保持置灰
        XCTAssertFalse(ToolbarAction.highlighter.isImplementedInCurrentStage)
        XCTAssertFalse(ToolbarAction.eraser.isImplementedInCurrentStage)
    }

    func testDefaultToolbarContainsRecord() {
        XCTAssertTrue(ToolbarAction.defaultActions.contains(.record))
    }
}
