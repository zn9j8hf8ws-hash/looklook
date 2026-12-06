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

        // 工具条只画 inlineTools，defaultActions 里的动作必须三处都有落点，
        // 否则新工具会像 2026-12-06 的编号一样"代码加了、界面没有"
        let placed = Set(CaptureToolbarPanel.inlineTools + CaptureToolbarPanel.inlineResults + CaptureToolbarPanel.moreActions)
        for action in ToolbarAction.defaultActions {
            XCTAssertTrue(placed.contains(action), "\(action.rawValue) 没有出现在工具条任何位置")
        }
        XCTAssertTrue(CaptureToolbarPanel.inlineTools.contains(.number))
        // 工具条按钮只发 onAction，会话必须能把动作映射回工具，否则点了没反应
        XCTAssertEqual(AnnotationTool.number.toolbarAction, .number)
        for tool in AnnotationTool.allCases {
            XCTAssertNotNil(tool.toolbarAction)
        }
    }
}
