import XCTest
import CoreGraphics
@testable import looklook

final class NumberBadgeTests: XCTestCase {

    private func object(_ value: Int) -> AnnotationObject {
        AnnotationObject(tool: .number,
                         rect: CGRect(x: 0, y: 0, width: 28, height: 28),
                         numberValue: value,
                         style: .default(for: .number))
    }

    func testNextValueStartsAtOneAndFollowsMax() {
        XCTAssertEqual(NumberBadge.nextValue(in: []), 1)
        XCTAssertEqual(NumberBadge.nextValue(in: [object(1), object(2)]), 3)
        // 手动改大过号，新号跟着最大值走，不会撞号
        XCTAssertEqual(NumberBadge.nextValue(in: [object(1), object(7)]), 8)
    }

    func testRenumberIsSequential() {
        let first = object(1), second = object(2), third = object(3)
        let result = NumberBadge.renumbered([first, third])
        XCTAssertEqual(result.map { $0.1 }, [1, 2])
        XCTAssertEqual(result.map { $0.0 }, [first.id, third.id])
        XCTAssertTrue(NumberBadge.renumbered([]).isEmpty)
    }

    func testRectStaysSquareAndInsideCanvas() {
        let canvas = CGSize(width: 100, height: 80)
        let inside = NumberBadge.rect(center: CGPoint(x: 50, y: 40), size: 28, canvas: canvas)
        XCTAssertEqual(inside.width, 28, accuracy: 0.001)
        XCTAssertEqual(inside.height, 28, accuracy: 0.001)
        XCTAssertEqual(inside.midX, 50, accuracy: 0.001)
        XCTAssertEqual(inside.midY, 40, accuracy: 0.001)

        let corner = NumberBadge.rect(center: CGPoint(x: 2, y: 2), size: 28, canvas: canvas)
        XCTAssertEqual(corner.minX, 0, accuracy: 0.001)
        XCTAssertEqual(corner.minY, 0, accuracy: 0.001)

        // 越界的尺寸夹回范围，不能画出一个比画布还大的徽章
        let huge = NumberBadge.rect(center: CGPoint(x: 50, y: 40), size: 10_000, canvas: canvas)
        XCTAssertEqual(huge.width, CGFloat(NumberBadge.sizeRange.upperBound), accuracy: 0.001)
    }

    func testTextColorContrastsWithBackground() {
        XCTAssertEqual(NumberBadge.textColor(on: RGBAColor(red: 1, green: 1, blue: 1)).red, 0.07, accuracy: 0.001)
        XCTAssertEqual(NumberBadge.textColor(on: RGBAColor(red: 0.1, green: 0.2, blue: 0.4)).red, 1, accuracy: 0.001)
    }

    func testDeleteAndRenumberIsOneUndoStep() {
        let document = AnnotationDocument(canvasSize: CGSize(width: 400, height: 400))
        for index in 1...3 {
            document.add(object(index))
        }
        XCTAssertEqual(document.objects.compactMap { $0.numberValue }, [1, 2, 3])

        // 模拟会话里的删除流程：开事务 → 静默删除 → 重排
        let middle = document.objects[1]
        document.beginMutation()
        document.removeSilently(middle.id)
        for (id, value) in NumberBadge.renumbered(document.objects) {
            guard var item = document.objects.first(where: { $0.id == id }) else { continue }
            item.numberValue = value
            document.update(item)
        }
        XCTAssertEqual(document.objects.compactMap { $0.numberValue }, [1, 2])

        XCTAssertTrue(document.undo())
        XCTAssertEqual(document.objects.compactMap { $0.numberValue }, [1, 2, 3], "一次撤销要把删除和重排一起还原")
    }

    func testNumberObjectNeedsValueAndHitTests() {
        var item = object(1)
        XCTAssertFalse(item.isDegenerate)
        item.numberValue = nil
        XCTAssertTrue(item.isDegenerate)
        XCTAssertTrue(object(3).hitTest(CGPoint(x: 14, y: 14), tolerance: 0))
        XCTAssertFalse(object(3).hitTest(CGPoint(x: 60, y: 60), tolerance: 2))
    }
}
