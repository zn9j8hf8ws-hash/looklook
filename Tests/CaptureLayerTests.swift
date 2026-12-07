import AppKit
import XCTest
@testable import looklook

/// 叠层截图的层级算术：层与层之间必须拉开，层内次序不能乱。
final class CaptureLayerTests: XCTestCase {

    override func tearDown() {
        CaptureLayer.depth = 0
        super.tearDown()
    }

    func testFirstLayerKeepsOldLevels() {
        CaptureLayer.depth = 0
        let base = NSWindow.Level.screenSaver.rawValue
        XCTAssertEqual(CaptureLayer.level(offset: 0).rawValue, base, "第一层覆盖层还是原来的 screenSaver")
        XCTAssertEqual(CaptureLayer.level(offset: 1).rawValue, base + 1)
        XCTAssertEqual(CaptureLayer.level(offset: 2).rawValue, base + 2)
    }

    func testSecondLayerSitsAboveWholeFirstLayer() {
        CaptureLayer.depth = 1
        let base = NSWindow.Level.screenSaver.rawValue
        XCTAssertGreaterThan(CaptureLayer.level(offset: 0).rawValue, base + 3,
                             "第二层的覆盖层必须高过第一层最高的那块（长截图 HUD +3）")
    }

    func testMaxDepthIsTwoLayers() {
        XCTAssertEqual(CaptureLayer.maxDepth, 1, "0 和 1 两层，第三层不做")
    }
}
