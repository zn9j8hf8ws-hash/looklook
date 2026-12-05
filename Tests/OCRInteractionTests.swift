import XCTest
@testable import looklook

/// 文字层接管规则：默认能选字，但 ⌥ 与标注工具都要能立刻让位（D-104）
final class OCRHitPolicyTests: XCTestCase {

    private let line = CGRect(x: 0.20, y: 0.50, width: 0.40, height: 0.10)

    func testPointInsideLineIsAccepted() {
        XCTAssertTrue(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                normalizedPoint: CGPoint(x: 0.3, y: 0.55),
                                                textLayerActive: true,
                                                optionDown: false))
    }

    func testPointOutsideLineFallsThrough() {
        // 同一块选区的空白处：必须让位给拖框/移选区
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.8, y: 0.2),
                                                 textLayerActive: true,
                                                 optionDown: false))
    }

    func testOptionAlwaysYields() {
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.55),
                                                 textLayerActive: true,
                                                 optionDown: true))
    }

    func testAnnotationToolYields() {
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.55),
                                                 textLayerActive: false,
                                                 optionDown: false))
    }

    func testToleranceCoversLineEdge() {
        // 字框偏紧：线外 0.004 仍算这一行，0.02 就不算
        XCTAssertTrue(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                normalizedPoint: CGPoint(x: 0.3, y: 0.496),
                                                textLayerActive: true,
                                                optionDown: false))
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [line],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.478),
                                                 textLayerActive: true,
                                                 optionDown: false))
    }

    func testEmptyLineBoxesNeverAccept() {
        XCTAssertFalse(OCRHitPolicy.acceptsMouse(lineBoxes: [],
                                                 normalizedPoint: CGPoint(x: 0.3, y: 0.5),
                                                 textLayerActive: true,
                                                 optionDown: false))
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
