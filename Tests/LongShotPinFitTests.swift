import XCTest
import CoreGraphics
@testable import looklook

final class LongShotPinFitTests: XCTestCase {

    func testTallImageFitsVisibleHeight() {
        // 640×2300 像素 @2x → 320×1150 点；屏幕可见 1440×790 点，必须按高度缩
        let size = LongShotPinFit.pointSize(pixelSize: CGSize(width: 640, height: 2300),
                                            scale: 2,
                                            visible: CGSize(width: 1440, height: 790))
        XCTAssertLessThanOrEqual(size.height, 790 * 0.9)
        XCTAssertEqual(size.width / size.height, 320.0 / 1150.0, accuracy: 0.01, "等比")
    }

    func testSmallImageKeepsNaturalSize() {
        let size = LongShotPinFit.pointSize(pixelSize: CGSize(width: 400, height: 300),
                                            scale: 2,
                                            visible: CGSize(width: 1440, height: 790))
        XCTAssertEqual(size.width, 200)
        XCTAssertEqual(size.height, 150)
    }

    func testRetinaScaleIsRespected() {
        let retina = LongShotPinFit.pointSize(pixelSize: CGSize(width: 800, height: 600), scale: 2,
                                              visible: CGSize(width: 5000, height: 5000))
        let standard = LongShotPinFit.pointSize(pixelSize: CGSize(width: 800, height: 600), scale: 1,
                                                visible: CGSize(width: 5000, height: 5000))
        XCTAssertEqual(retina.width * 2, standard.width)
    }
}
