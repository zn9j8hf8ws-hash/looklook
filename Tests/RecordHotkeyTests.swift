import XCTest
@testable import looklook

/// ⌥R 的语义：录制中就是停止键，空闲才是开始键；倒计时/封盘中不响应。
final class RecordHotkeyTests: XCTestCase {

    @MainActor func testIdleStartsRecording() {
        XCTAssertEqual(RecordingController.hotkeyAction(isRecording: false, isBusy: false), .begin)
    }

    @MainActor func testRecordingStops() {
        XCTAssertEqual(RecordingController.hotkeyAction(isRecording: true, isBusy: false), .stop)
    }

    @MainActor func testBusyIsIgnored() {
        XCTAssertNil(RecordingController.hotkeyAction(isRecording: false, isBusy: true))
    }

    /// 极端情况：session 还在但已经进入封盘（isBusy 仍为真）——停止键不该再触发一次
    @MainActor func testStopWinsOverBusy() {
        XCTAssertEqual(RecordingController.hotkeyAction(isRecording: true, isBusy: true), .stop)
    }
}
