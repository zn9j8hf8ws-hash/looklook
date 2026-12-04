import XCTest
@testable import looklook

final class ToolbarActionTests: XCTestCase {

    func testRecordButtonIsClickable() {
        XCTAssertTrue(ToolbarAction.record.isImplementedInCurrentStage)
    }

    func testUnfinishedActionsStayGrey() {
        // 长截图、荧光笔、橡皮擦仍未做，按钮保持置灰
        XCTAssertFalse(ToolbarAction.scrollCapture.isImplementedInCurrentStage)
        XCTAssertFalse(ToolbarAction.highlighter.isImplementedInCurrentStage)
        XCTAssertFalse(ToolbarAction.eraser.isImplementedInCurrentStage)
    }

    func testDefaultToolbarContainsRecord() {
        XCTAssertTrue(ToolbarAction.defaultActions.contains(.record))
    }
}
