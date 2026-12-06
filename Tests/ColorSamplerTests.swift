import XCTest
import AppKit
@testable import looklook

final class ColorSamplerTests: XCTestCase {

    private func image(width: Int, height: Int, color: CGColor, space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func testSamplesKnownColor() throws {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let color = CGColor(colorSpace: srgb, components: [0.2, 0.4, 0.8, 1])!
        let image = image(width: 4, height: 4, color: color)
        let sampled = try XCTUnwrap(ColorSampler.sample(image, x: 2, y: 2))
        XCTAssertEqual(sampled.hexString, "#3366CC")
    }

    /// Display P3 的纯红，转 sRGB 后不再是 #FF0000（这正是"直接读字节会偏色"的证据）
    func testWideGamutIsConvertedToSRGB() throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let image = image(width: 2, height: 2,
                          color: CGColor(colorSpace: p3, components: [1, 0, 0, 1])!, space: p3)
        let color = try XCTUnwrap(ColorSampler.sample(image, x: 0, y: 0))
        XCTAssertEqual(color.red, 1.0, accuracy: 0.03)
        XCTAssertLessThan(color.green, 0.2, "P3 红转 sRGB 会带出一点绿，不该是纯 0 的原始字节")
        XCTAssertLessThan(color.blue, 0.2)
    }

    func testPatchOriginAndClamping() throws {
        // 左半黑右半白，取中心在边界上的 4 宽邻域
        let context = CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 4, y: 0, width: 4, height: 4))
        let image = context.makeImage()!

        let patch = try XCTUnwrap(ColorSampler.patch(image, centerX: 4, centerY: 2, size: 4))
        XCTAssertEqual(patch.originX, 2)
        XCTAssertEqual(patch.width, 4)
        XCTAssertEqual(patch.color(dx: 0, dy: 0)?.hexString, "#000000")
        XCTAssertEqual(patch.color(dx: 3, dy: 3)?.hexString, "#FFFFFF")

        // 贴边取色要把原点夹回图内，不能返回越界的原图坐标
        let edge = try XCTUnwrap(ColorSampler.patch(image, centerX: 0, centerY: 0, size: 4))
        XCTAssertEqual(edge.originX, 0)
        XCTAssertEqual(edge.originY, 0)
        XCTAssertEqual(edge.width, 4)
        XCTAssertEqual(edge.height, 4)
    }

    func testOutOfBoundsSampleClamps() throws {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let image = image(width: 2, height: 2, color: CGColor(colorSpace: srgb, components: [1, 0, 0, 1])!)
        let color = try XCTUnwrap(ColorSampler.sample(image, x: 99, y: -5))
        XCTAssertEqual(color.hexString, "#FF0000")
    }
}

final class RecentColorsTests: XCTestCase {

    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "test.recentColors")!
        defaults.removePersistentDomain(forName: "test.recentColors")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "test.recentColors")
        super.tearDown()
    }

    func testDedupeAndOrder() {
        let store = RecentColors(defaults: defaults)
        XCTAssertTrue(store.colors().isEmpty)

        let red = RGBAColor(hex: "#FF0000")!
        let blue = RGBAColor(hex: "#0000FF")!
        store.remember(red)
        store.remember(blue)
        XCTAssertEqual(store.colors().map(\.hexString), ["#0000FF", "#FF0000"])

        store.remember(red)
        XCTAssertEqual(store.colors().map(\.hexString), ["#FF0000", "#0000FF"], "重复颜色要置顶而不是再插一条")
    }

    func testLimit() {
        let store = RecentColors(defaults: defaults)
        for index in 0..<12 {
            store.remember(RGBAColor(red: Double(index) / 12, green: 0, blue: 0, alpha: 1))
        }
        XCTAssertEqual(store.colors().count, RecentColors.limit)
    }
}
