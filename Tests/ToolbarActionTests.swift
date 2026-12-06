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
        let placed = Set(CaptureToolbarPanel.inlineTools + CaptureToolbarPanel.moreActions)
        for action in ToolbarAction.defaultActions {
            XCTAssertTrue(placed.contains(action), "\(action.rawValue) 没有出现在工具条任何位置")
        }
        XCTAssertTrue(CaptureToolbarPanel.markGroup.contains(.number))
        // 2026-12-06 用户把撤销/重做/关闭/复制从条上撤掉：快捷键与双击接管，界面不该再出现
        for removed in [ToolbarAction.undo, .redo, .close, .copy] {
            XCTAssertFalse(placed.contains(removed), "\(removed.rawValue) 不该再占工具条位置")
        }
        // 一次性动作不能留成"正在使用的工具"
        for action in [ToolbarAction.scrollCapture, .record, .pin, .save, .beautify, .ocr, .colorPick] {
            XCTAssertFalse(action.isToolLike, "\(action.rawValue) 是一次性动作，不该高亮成当前工具")
        }
        XCTAssertTrue(ToolbarAction.rect.isToolLike)
        // 工具条按钮只发 onAction，会话必须能把动作映射回工具，否则点了没反应
        XCTAssertEqual(AnnotationTool.number.toolbarAction, .number)
        for tool in AnnotationTool.allCases {
            XCTAssertNotNil(tool.toolbarAction)
        }
    }

    func testScrollCaptureGlyphIsTemplateAndSized() {
        let image = ToolbarGlyph.scrollCapture(pointSize: 19)
        XCTAssertEqual(image.size.width, 19, accuracy: 0.01)
        XCTAssertEqual(image.size.height, 19, accuracy: 0.01)
        XCTAssertTrue(image.isTemplate, "自绘图要当模板用，才能跟着 tint 变色")
    }

    func testToolbarIconsShareOneWeight() {
        // 2026-12-06 参考图是稍重的线框：regular 在 19pt 下太细
        XCTAssertEqual(Theme.toolbarSymbolWeight, .medium)
        XCTAssertEqual(Theme.toolbarSymbolScale, 19.0 / 28.0, accuracy: 0.0001)
    }
}
