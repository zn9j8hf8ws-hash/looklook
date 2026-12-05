import XCTest
@testable import looklook

/// 文字层接管规则：普通模式一律不接，OCR 模式只接文字行（2026-12-05 ⌥ 切换模式）
final class OCRHitPolicyTests: XCTestCase {

    private let line = CGRect(x: 0.20, y: 0.50, width: 0.40, height: 0.10)

    func testPointInsideLineIsAcceptedInTextMode() {
        XCTAssertTrue(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                normalizedPoint: CGPoint(x: 0.3, y: 0.55),
                                                textLayerActive: true))
    }

    func testPointOutsideLineFallsThrough() {
        // 同一块选区的空白处：文字层不接，交给上层
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.8, y: 0.2),
                                                 textLayerActive: true))
    }

    func testNormalModeNeverTakesMouse() {
        // 普通截图模式：即使点正落在文字行上，也不许抢鼠标
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.55),
                                                 textLayerActive: false))
    }

    func testToleranceCoversLineEdge() {
        // 字框偏紧：线外 0.004 仍算这一行，0.02 就不算
        XCTAssertTrue(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                normalizedPoint: CGPoint(x: 0.3, y: 0.496),
                                                textLayerActive: true))
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.478),
                                                 textLayerActive: true))
    }

    func testEmptyLineBoxesNeverAccept() {
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.5),
                                                 textLayerActive: true))
    }
}

/// ⌥ 切换的前置条件：标注工具、拖动中、无选区都不许切
final class OCRModeSwitchTests: XCTestCase {

    func testIdleSelectWithSelectionCanToggle() {
        XCTAssertTrue(OCRModeSwitch.canToggle(toolIsSelect: true, isIdle: true, hasSelection: true))
    }

    func testAnnotationToolBlocksToggle() {
        XCTAssertFalse(OCRModeSwitch.canToggle(toolIsSelect: false, isIdle: true, hasSelection: true))
    }

    func testDraggingBlocksToggle() {
        XCTAssertFalse(OCRModeSwitch.canToggle(toolIsSelect: true, isIdle: false, hasSelection: true))
    }

    func testNoSelectionBlocksToggle() {
        XCTAssertFalse(OCRModeSwitch.canToggle(toolIsSelect: true, isIdle: true, hasSelection: false))
    }
}

/// ⌥ 点按识别：一次按下 + 一次松开 = 恰好一次切换
final class OptionTapDetectorTests: XCTestCase {

    func testSingleTapTogglesExactlyOnce() {
        var detector = OptionTapDetector()
        XCTAssertFalse(detector.optionChanged(isDown: true), "按下不该切")
        XCTAssertTrue(detector.optionChanged(isDown: false), "松开切一次")
        XCTAssertFalse(detector.optionChanged(isDown: false), "重复释放不能再切")
    }

    func testCombinationKeyDoesNotToggle() {
        var detector = OptionTapDetector()
        _ = detector.optionChanged(isDown: true)
        detector.cancelPending()                     // 期间按了别的键 / 点了鼠标
        XCTAssertFalse(detector.optionChanged(isDown: false))
    }

    func testTwentyTapsToggleTwentyTimes() {
        var detector = OptionTapDetector()
        var toggles = 0
        for _ in 0..<20 {
            if detector.optionChanged(isDown: true) { toggles += 1 }
            if detector.optionChanged(isDown: false) { toggles += 1 }
        }
        XCTAssertEqual(toggles, 20)
    }

    func testStrayReleaseNeverToggles() {
        var detector = OptionTapDetector()
        XCTAssertFalse(detector.optionChanged(isDown: false))
        XCTAssertFalse(detector.optionChanged(isDown: false))
    }
}

/// 翻译的纯逻辑：语言判定与错误分支，不碰系统会话
final class OCRTranslationTests: XCTestCase {

    func testDetectEnglish() {
        let language = OCRTranslator.detectSource("This is a quick translation check for the capture tool.")
        XCTAssertEqual(language?.languageCode?.identifier, "en")
    }

    func testDetectChinese() {
        let language = OCRTranslator.detectSource("这是一段用来测试语言识别是否正常工作的中文文字。")
        XCTAssertEqual(language?.languageCode?.identifier, "zh")
    }

    func testPreferredTargetIsStable() {
        let target = OCRTranslator.preferredTarget()
        XCTAssertFalse(target.maximalIdentifier.isEmpty)
    }

    func testEmptyTextIsRejected() async {
        do {
            _ = try await OCRTranslator.translate("   \n ")
            XCTFail("空文本不该走翻译")
        } catch let error as OCRTranslationError {
            guard case .empty = error else { return XCTFail("应报 empty，实际 \(error)") }
        } catch {
            XCTFail("意外的错误类型：\(error)")
        }
    }
}
