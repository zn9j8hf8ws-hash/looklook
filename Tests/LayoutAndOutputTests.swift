import CoreGraphics
import XCTest
@testable import looklook

final class ToolbarLayoutTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let size = CGSize(width: 200, height: 36)

    func testPrefersBelowSelection() {
        let frame = ToolbarLayout.frame(selection: CGRect(x: 600, y: 700, width: 100, height: 100),
                                        size: size,
                                        screens: [screen])
        XCTAssertEqual(frame.minX, 600, accuracy: 0.001)
        XCTAssertEqual(frame.minY, 808, accuracy: 0.001)
    }

    func testFlipsAboveWhenNoRoomBelow() {
        let frame = ToolbarLayout.frame(selection: CGRect(x: 600, y: 860, width: 100, height: 30),
                                        size: size,
                                        screens: [screen])
        XCTAssertEqual(frame.minY, 816, accuracy: 0.001)
    }

    func testShiftsLeftWhenOverflowingRight() {
        let frame = ToolbarLayout.frame(selection: CGRect(x: 1350, y: 100, width: 80, height: 80),
                                        size: size,
                                        screens: [screen])
        XCTAssertEqual(frame.minX, 1230, accuracy: 0.001)
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX - ToolbarLayout.margin + 0.001)
    }

    func testStaysInsideMarginForTinySelectionAtCorner() {
        let frame = ToolbarLayout.frame(selection: CGRect(x: 0, y: 0, width: 4, height: 4),
                                        size: size,
                                        screens: [screen])
        XCTAssertGreaterThanOrEqual(frame.minX, ToolbarLayout.margin - 0.001)
        XCTAssertGreaterThanOrEqual(frame.minY, ToolbarLayout.margin - 0.001)
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX - ToolbarLayout.margin + 0.001)
        XCTAssertLessThanOrEqual(frame.maxY, screen.maxY - ToolbarLayout.margin + 0.001)
    }

    func testPicksScreenContainingSelectionCenter() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let target = ToolbarLayout.targetScreen(for: CGRect(x: 2000, y: 300, width: 100, height: 100),
                                                screens: [left, right])
        XCTAssertEqual(target, right)
    }

    func testPicksLargestIntersectionForCrossScreenSelection() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let target = ToolbarLayout.targetScreen(for: CGRect(x: 1200, y: 300, width: 900, height: 100),
                                                screens: [left, right])
        XCTAssertEqual(target, right)
    }

    /// 用户 2026-12-05：工具条与二级条必须同侧；下方装不下两层时整体翻到上方
    func testToolbarFlipsAboveWhenStylePanelDoesNotFitBelow() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 选区底边离屏幕底部只剩 40pt，工具条自身放得下，加上二级条就不够
        let selection = CGRect(x: 600, y: 820, width: 200, height: 30)
        let size = CGSize(width: 420, height: 34)
        let below = ToolbarLayout.frame(selection: selection, size: size, screens: [screen])
        XCTAssertGreaterThan(below.minY, selection.maxY)      // 单放工具条：在下方

        let flipped = ToolbarLayout.frame(selection: selection, size: size, screens: [screen],
                                          reserveBelow: 60)
        XCTAssertLessThanOrEqual(flipped.maxY, selection.minY) // 留出二级条：整体到上方
    }

    func testStylePanelStaysOnSameSideAsToolbar() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 600, y: 300, width: 200, height: 100)
        let toolbar = CGRect(x: 600, y: 250, width: 420, height: 34)
        let size = CGSize(width: 320, height: 40)

        let below = StylePanelLayout.origin(size: size, anchor: toolbar, reference: toolbar,
                                            screen: screen, side: .below)
        XCTAssertLessThanOrEqual(below.y + size.height, toolbar.minY)   // 压在工具条下方，不重叠

        let aboveToolbar = CGRect(x: 600, y: 460, width: 420, height: 34)
        let above = StylePanelLayout.origin(size: size, anchor: aboveToolbar, reference: aboveToolbar,
                                            screen: screen, side: .above)
        XCTAssertGreaterThanOrEqual(above.y, aboveToolbar.maxY)         // 压在工具条上方
    }

    /// 用户固定「二级条在上方」：即使下方空间够，工具条也必须去上方
    func testFixedAboveNeverFlipsBackBelow() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 600, y: 300, width: 200, height: 100)
        let frame = ToolbarLayout.frame(selection: selection, size: CGSize(width: 420, height: 34),
                                        screens: [screen], preferred: .above)
        XCTAssertLessThanOrEqual(frame.maxY, selection.minY - ToolbarLayout.gap + 0.001)
    }

    /// 固定「下方」：即使给二级条预留的高度不够，也不像自动模式那样翻上去
    func testFixedBelowDoesNotFlipEvenWhenTight() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 600, y: 500, width: 200, height: 60)
        let size = CGSize(width: 420, height: 34)
        let automatic = ToolbarLayout.frame(selection: selection, size: size, screens: [screen],
                                            reserveBelow: 400)
        let fixed = ToolbarLayout.frame(selection: selection, size: size, screens: [screen],
                                        reserveBelow: 400, preferred: .below)
        XCTAssertLessThan(automatic.minY, selection.minY, "自动模式应翻到上方")
        XCTAssertEqual(fixed.minY, selection.maxY + ToolbarLayout.gap, accuracy: 0.001)
    }

    func testToolbarSizeCountsSeparatorsOnce() {
        let actions = ToolbarAction.defaultActions
        let computed = CaptureToolbarPanel.size(for: actions, iconSize: 28)
        XCTAssertEqual(computed.height, CaptureToolbarPanel.height, accuracy: 0.001)
        XCTAssertGreaterThan(computed.width, CGFloat(actions.count) * 24)
    }
}

@MainActor
final class SaveDirectoryTests: XCTestCase {

    func testUsesConfiguredDirectoryWhenWritable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lk-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var output = OutputSettings()
        output.quickSaveDirectory = dir.path
        XCTAssertEqual(CaptureSession.saveDirectory(output).standardizedFileURL, dir.standardizedFileURL)
    }

    func testFallsBackToDesktopWhenEmptyOrMissing() {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        var empty = OutputSettings()
        empty.quickSaveDirectory = nil
        XCTAssertEqual(CaptureSession.saveDirectory(empty), desktop)
        var missing = OutputSettings()
        missing.quickSaveDirectory = "/no/such/dir/for/looklook"
        XCTAssertEqual(CaptureSession.saveDirectory(missing), desktop)
    }
}

final class NamingTemplateTests: XCTestCase {

    func testDefaultTemplateRendering() {
        var calendar = Calendar(identifier: .gregorian)
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.timeZone = zone
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 4
        components.hour = 10
        components.minute = 30
        components.second = 5
        guard let date = calendar.date(from: components) else {
            XCTFail("cannot build date")
            return
        }
        let name = NamingTemplate.render(template: "{date}_{time}_{index}",
                                         date: date,
                                         index: 3,
                                         appName: "Safari",
                                         windowTitle: nil,
                                         timeZone: zone)
        XCTAssertEqual(name, "20261204_103005_3")
    }

    func testSanitizeRemovesPathCharacters() {
        XCTAssertEqual(NamingTemplate.sanitize("a/b:c*d"), "a-b-c-d")
        XCTAssertEqual(NamingTemplate.sanitize("  spaced  "), "spaced")
    }

    func testUnknownPlaceholderIsPreservedNotCrashed() {
        let name = NamingTemplate.render(template: "shot_{unknown}", date: Date(), index: nil,
                                         appName: nil, windowTitle: nil)
        XCTAssertTrue(name.contains("shot_"))
    }
}

final class ImageEncoderTests: XCTestCase {

    private func makeImage(width: Int = 12, height: Int = 8) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    func testPNGIsAlwaysAvailable() {
        XCTAssertTrue(ImageEncoder.availableFormats().contains(.png))
    }

    func testWriteAndVerifyRoundTrip() throws {
        let image = try XCTUnwrap(makeImage())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("looklook-test-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }

        _ = try ImageEncoder.write(image, to: url, format: .png)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(ImageEncoder.verify(url))
    }

    func testEncodeProducesNonEmptyData() throws {
        let image = try XCTUnwrap(makeImage())
        let data = try ImageEncoder.encode(image, as: .png)
        XCTAssertGreaterThan(data.count, 16)
    }
}
