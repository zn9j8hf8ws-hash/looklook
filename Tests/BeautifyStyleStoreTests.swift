import XCTest
import AppKit
@testable import looklook

final class BeautifyStyleStoreTests: XCTestCase {

    func testRoundTripsGradient() {
        let defaults = UserDefaults(suiteName: "beautify.test.roundtrip")!
        defaults.removePersistentDomain(forName: "beautify.test.roundtrip")

        var style = BeautifyStyle()
        style.background = .gradient(RGBAColor(red: 0.1, green: 0.2, blue: 0.3),
                                     RGBAColor(red: 0.9, green: 0.8, blue: 0.7))
        style.padding = 0.11
        style.cornerRadius = 0.05
        style.shadow = 0.04
        style.aspect = .story
        BeautifyStyleStore.save(style, defaults: defaults)

        let loaded = BeautifyStyleStore.load(defaults: defaults)
        XCTAssertEqual(loaded, style)
    }

    func testRoundTripsSolidAndTransparent() {
        let defaults = UserDefaults(suiteName: "beautify.test.solid")!
        defaults.removePersistentDomain(forName: "beautify.test.solid")

        var solid = BeautifyStyle()
        solid.background = .solid(RGBAColor(red: 0.2, green: 0.4, blue: 0.6))
        BeautifyStyleStore.save(solid, defaults: defaults)
        XCTAssertEqual(BeautifyStyleStore.load(defaults: defaults), solid)

        var clear = solid
        clear.background = .transparent
        BeautifyStyleStore.save(clear, defaults: defaults)
        XCTAssertEqual(BeautifyStyleStore.load(defaults: defaults), clear)
    }

    func testOutOfRangeValueIsClampedOnLoad() {
        let defaults = UserDefaults(suiteName: "beautify.test.clamp")!
        defaults.removePersistentDomain(forName: "beautify.test.clamp")

        var style = BeautifyStyle()
        style.padding = 0.15
        BeautifyStyleStore.save(style, defaults: defaults)
        // 模拟老版本写进去的超范围值
        if let data = defaults.data(forKey: "beautify.style.v1"),
           var snapshot = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            snapshot["padding"] = 9.0
            snapshot["corner"] = -3.0
            defaults.set(try? JSONSerialization.data(withJSONObject: snapshot), forKey: "beautify.style.v1")
        }
        let loaded = BeautifyStyleStore.load(defaults: defaults)
        XCTAssertEqual(loaded.padding, BeautifyStyle.paddingRange.upperBound, accuracy: 1e-9)
        XCTAssertEqual(loaded.cornerRadius, BeautifyStyle.cornerRange.lowerBound, accuracy: 1e-9)
    }

    func testMissingKeyFallsBackToDefault() {
        let defaults = UserDefaults(suiteName: "beautify.test.empty")!
        defaults.removePersistentDomain(forName: "beautify.test.empty")
        XCTAssertEqual(BeautifyStyleStore.load(defaults: defaults), BeautifyStyle())
    }
}

final class BeautifySmallImageTests: XCTestCase {

    private func baseImage(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func testTinyImageKeepsItsCorners() {
        let base = baseImage(width: 24, height: 18)
        var style = BeautifyStyle()
        style.background = .solid(RGBAColor(red: 0, green: 0, blue: 0))
        style.cornerRadius = BeautifyStyle.cornerRange.upperBound
        style.shadow = BeautifyStyle.shadowRange.upperBound
        guard let output = BeautifyRenderer.render(base: base, style: style) else {
            return XCTFail("tiny image should still render")
        }
        // 24×18 的图按 12% 圆角只有 2.16 px，四角必须还有图（不是被吃成一个圆点）
        let radius = BeautifyRenderer.clampedRadius(content: CGSize(width: 24, height: 18), style: style)
        XCTAssertEqual(radius, 2.16, accuracy: 0.001)

        let inset = radius * 0.5
        let rect = output.contentRect
        let samples = [(rect.minX + inset, rect.maxY - inset),
                       (rect.maxX - inset, rect.maxY - inset),
                       (rect.minX + inset, rect.minY + inset),
                       (rect.maxX - inset, rect.minY + inset)]
        for point in samples {
            let color = pixel(output.image, x: Int(point.0), y: Int(point.1))
            // 圆角+阴影会在边缘压暗一点，判据是"还是白的"，不是"和背景分不开"
            XCTAssertGreaterThan(color?.r ?? 0, 200, "角上应该还是截图本身，实际 \(String(describing: color))")
        }
    }

    func testRadiusNeverExceedsHalfShortSide() {
        var style = BeautifyStyle()
        style.cornerRadius = 1.0
        let radius = BeautifyRenderer.clampedRadius(content: CGSize(width: 100, height: 40), style: style)
        XCTAssertLessThanOrEqual(radius, 20)
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int, a: Int)? {
        var buffer = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1,
                                          bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.translateBy(x: CGFloat(-x), y: CGFloat(y - image.height + 1))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard ok else { return nil }
        return (Int(buffer[0]), Int(buffer[1]), Int(buffer[2]), Int(buffer[3]))
    }
}

/// 背景那一排曾经一行塞 7 个 34px 方块，右栏只有 200 宽，
/// 结果第 7 个（自定义取色）被挤出可视区——测试里对着真实窗口量一遍。
final class BeautifyBackgroundRowTests: XCTestCase {

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(allSubviews)
    }

    private func customColorButton(in view: NSView) -> NSButton? {
        allSubviews(of: view).compactMap { $0 as? NSButton }.first { $0.toolTip == "自定义底色·吸管" }
    }

    /// 点自定义方块应该进吸管模式：预览上盖一层取色视图，取完色自动撤掉
    func testClickingCustomSwatchEntersEyedropper() {
        let base: CGImage = {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            return context.makeImage()!
        }()
        let controller = BeautifyWindowController(base: base)
        guard let window = controller.window, let content = window.contentView else {
            return XCTFail("window missing")
        }
        window.setContentSize(NSSize(width: 880, height: 560))
        content.frame = CGRect(origin: .zero, size: NSSize(width: 880, height: 560))
        content.layoutSubtreeIfNeeded()
        guard let button = customColorButton(in: content) else { return XCTFail("没有自定义色方块") }
        // 这个用例会通过 remember() 真的写一笔记忆，跑完要还原，别把用户的调参结果改成测试色
        let key = "beautify.style.v1"
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }

        button.performClick(nil)
        guard let picker = allSubviews(of: content).compactMap({ $0 as? BeautifyColorPickerView }).first else {
            return XCTFail("点了自定义色方块没有进吸管模式")
        }
        // 取色后应该退出吸管模式，并且底色变成取到的颜色
        picker.onPick?(RGBAColor(red: 1, green: 0, blue: 0))
        XCTAssertTrue(allSubviews(of: content).compactMap { $0 as? BeautifyColorPickerView }.isEmpty,
                      "取完色取色层没撤")
        // 再点一次，然后用 Esc 语义的取消回调，同样要撤掉
        button.performClick(nil)
        guard let second = allSubviews(of: content).compactMap({ $0 as? BeautifyColorPickerView }).first else {
            return XCTFail("第二次没有进吸管模式")
        }
        second.onCancel?()
        XCTAssertTrue(allSubviews(of: content).compactMap { $0 as? BeautifyColorPickerView }.isEmpty,
                      "取消后取色层没撤")
    }

    func testColorWellIsInsideWindowAndVisible() {
        let base: CGImage = {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            return context.makeImage()!
        }()
        let controller = BeautifyWindowController(base: base)
        guard let window = controller.window, let content = window.contentView else {
            return XCTFail("window missing")
        }
        window.setContentSize(NSSize(width: 880, height: 560))
        content.frame = CGRect(origin: .zero, size: NSSize(width: 880, height: 560))
        content.layoutSubtreeIfNeeded()

        guard let well = customColorButton(in: content) else {
            return XCTFail("自定义色方块不在窗口里")
        }
        let frameInContent = well.convert(well.bounds, to: content)
        XCTAssertGreaterThan(well.bounds.width, 20, "自定义色方块被压成一条线")
        XCTAssertGreaterThan(well.bounds.height, 20, "自定义色方块被压成一条线")
        XCTAssertTrue(content.bounds.insetBy(dx: -1, dy: -1).contains(frameInContent),
                      "取色框跑到窗口外了：\(frameInContent) vs \(content.bounds)")
        // 右侧参数栏宽 200，留 20 内边距，取色框右边界不该越过它
        XCTAssertLessThanOrEqual(frameInContent.maxX, content.bounds.maxX - 10,
                                 "取色框贴到窗口边缘，右栏被撑破")
    }

    func testMinimumWindowStillShowsColorWell() {
        let base: CGImage = {
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            return context.makeImage()!
        }()
        let controller = BeautifyWindowController(base: base)
        guard let window = controller.window, let content = window.contentView else {
            return XCTFail("window missing")
        }
        window.setContentSize(NSSize(width: 620, height: 420))
        content.frame = CGRect(origin: .zero, size: NSSize(width: 620, height: 420))
        content.layoutSubtreeIfNeeded()
        guard let well = customColorButton(in: content) else {
            return XCTFail("自定义色方块不在窗口里")
        }
        XCTAssertGreaterThan(well.bounds.width, 20)
    }
}
