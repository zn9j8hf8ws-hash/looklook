import XCTest
import AppKit
@testable import looklook

@MainActor
final class ScrollFixedFooterTests: XCTestCase {

    private let width = 1200
    private let viewHeight = 900
    private let step = 120
    private let footerHeight = 300

    private func make(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private func page(height: Int = 4000) -> CGImage {
        let context = make(width, height)
        context.setFillColor(CGColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var seed: UInt64 = 12345
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((seed >> 33) % 1000) / 1000
        }
        var y = 40
        while y < height - 60 {
            var x = 200.0
            while x < Double(width) - 200 {
                let w = 20 + next() * 90
                let d = 0.2 + next() * 0.4
                context.setFillColor(CGColor(srgbRed: d, green: d, blue: d, alpha: 1))
                context.fill(CGRect(x: x, y: CGFloat(height - y - 18), width: w, height: 18))
                x += w + 8
            }
            y += 34
        }
        return context.makeImage()!
    }

    /// 底部那条固定输入框（白色圆角大块 + 两排按钮）
    private func footer() -> CGImage {
        let context = make(width, footerHeight)
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: footerHeight))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 120, y: 60, width: width - 240, height: 200))
        context.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.65, alpha: 1))
        context.fill(CGRect(x: 160, y: 200, width: 500, height: 22))
        context.fill(CGRect(x: 160, y: 110, width: 120, height: 26))
        context.fill(CGRect(x: 340, y: 110, width: 90, height: 26))
        context.fill(CGRect(x: width - 260, y: 110, width: 180, height: 26))
        return context.makeImage()!
    }

    private func frame(page: CGImage, top: Int, overlay: Bool = false) -> CGImage {
        let context = make(width, viewHeight)
        let crop = page.cropping(to: CGRect(x: 0, y: top, width: width, height: viewHeight))!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: viewHeight))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: footerHeight))
        context.draw(footer(), in: CGRect(x: 0, y: 0, width: width, height: footerHeight))
        if overlay {
            // 悬停提示：只在头两帧出现，横在位图底栏的下沿
            context.setFillColor(CGColor(srgbRed: 0.35, green: 0.35, blue: 0.4, alpha: 1))
            context.fill(CGRect(x: 300, y: 40, width: 160, height: 44))
        }
        return context.makeImage()!
    }

    func testFooterTrimmedDespiteTransientOverlay() throws {
        let page = page()
        let canvas = ScrollCanvas()
        canvas.start(with: frame(page: page, top: 0, overlay: true), scale: 1)
        for index in 1..<20 {
            XCTAssertTrue(canvas.add(frame(page: page, top: index * step, overlay: index <= 1)),
                          "第 \(index) 帧应被接受")
        }
        let output = try XCTUnwrap(canvas.image)
        XCTAssertEqual(output.height, viewHeight + 19 * step, "底栏被裁干净后，高度应正好等于滚动距离")
    }

    /// 页面到底之后用户还在滚：每一帧都和上一帧一样，绝不能把最后一段一遍遍贴上去
    func testRepeatedFrameDoesNotGrowCanvas() throws {
        let page = page()
        let canvas = ScrollCanvas()
        canvas.start(with: frame(page: page, top: 0), scale: 1)
        for index in 1...5 {
            XCTAssertTrue(canvas.add(frame(page: page, top: index * step)))
        }
        let settled = try XCTUnwrap(canvas.image).height
        let last = frame(page: page, top: 5 * step)
        for _ in 0..<6 {
            XCTAssertTrue(canvas.add(last), "同一帧重复送进来应被当作「没动」")
        }
        XCTAssertEqual(try XCTUnwrap(canvas.image).height, settled, "画面没动时不该再长高")
    }
}
