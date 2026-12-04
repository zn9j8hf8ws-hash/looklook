import XCTest
@testable import looklook

/// D-090 / D-094 的保险丝：20 色的值与顺序冻结，主行 8 色必须是原色的子集且保持相对顺序。
/// 任何人改色值、改顺序、偷偷删色，这里先红。
final class StylePanelPaletteTests: XCTestCase {

    private let frozen: [(Double, Double, Double)] = [
        (0.10, 0.10, 0.11), (0.56, 0.56, 0.58), (0.56, 0.11, 0.09), (1.00, 0.23, 0.19),
        (1.00, 0.58, 0.00), (1.00, 0.80, 0.00), (0.20, 0.78, 0.35), (0.20, 0.68, 0.90),
        (0.00, 0.48, 1.00), (0.69, 0.32, 0.87),
        (1.00, 1.00, 1.00), (0.82, 0.82, 0.84), (1.00, 0.70, 0.40), (1.00, 0.71, 0.76),
        (1.00, 0.90, 0.50), (1.00, 0.95, 0.80), (0.70, 0.90, 0.70), (0.70, 0.90, 0.94),
        (0.70, 0.83, 1.00), (0.85, 0.76, 0.94)
    ]

    func testAllTwentyColorsFrozen() {
        let all = StylePanel.allSwatches
        XCTAssertEqual(all.count, 20, "20 色一个不许少")
        for (index, expect) in frozen.enumerated() {
            let color = all[index]
            XCTAssertEqual(color.red, expect.0, accuracy: 0.001, "第 \(index) 色 red 被改了")
            XCTAssertEqual(color.green, expect.1, accuracy: 0.001, "第 \(index) 色 green 被改了")
            XCTAssertEqual(color.blue, expect.2, accuracy: 0.001, "第 \(index) 色 blue 被改了")
        }
    }

    func testPrimaryRowIsEightFrozenColorsInOriginalOrder() {
        let primary = StylePanel.primarySwatches
        XCTAssertEqual(primary.count, 8)
        let expect = [0, 3, 4, 5, 6, 8, 9, 10].map { frozen[$0] }
        for (index, e) in expect.enumerated() {
            XCTAssertEqual(primary[index].red, e.0, accuracy: 0.001)
            XCTAssertEqual(primary[index].green, e.1, accuracy: 0.001)
            XCTAssertEqual(primary[index].blue, e.2, accuracy: 0.001)
        }
    }

    func testPrimaryRowKeepsRelativeOrderOfFullPalette() {
        let all = StylePanel.allSwatches
        let primary = StylePanel.primarySwatches
        var cursor = 0
        for color in primary {
            let hit = all[cursor...].firstIndex(where: { $0 == color })
            XCTAssertNotNil(hit, "主行颜色必须来自原 20 色")
            cursor = (hit ?? 0) + 1
        }
    }
}
