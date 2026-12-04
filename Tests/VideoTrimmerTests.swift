import AVFoundation
import XCTest
@testable import looklook

final class VideoTrimmerTests: XCTestCase {

    func testValidRange() {
        let range = VideoTrimmer.clampedRange(start: 1, end: 3, duration: 5)
        XCTAssertEqual(range!.start.seconds, 1, accuracy: 0.01)
        XCTAssertEqual(range!.duration.seconds, 2, accuracy: 0.01)
    }

    func testRangeClampedToDuration() {
        let range = VideoTrimmer.clampedRange(start: -1, end: 9, duration: 4)
        XCTAssertEqual(range!.start.seconds, 0, accuracy: 0.01)
        XCTAssertEqual(range!.duration.seconds, 4, accuracy: 0.01)
    }

    func testTooShortReturnsNil() {
        XCTAssertNil(VideoTrimmer.clampedRange(start: 2, end: 2.1, duration: 5))
    }

    func testZeroDurationReturnsNil() {
        XCTAssertNil(VideoTrimmer.clampedRange(start: 0, end: 0, duration: 0))
    }

    func testTimeFormat() {
        XCTAssertEqual(TrimWindow.format(0), "00:00.0")
        XCTAssertEqual(TrimWindow.format(65.4), "01:05.4")
        XCTAssertEqual(TrimWindow.format(.nan), "00:00.0")
    }
}
