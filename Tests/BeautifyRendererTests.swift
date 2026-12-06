import XCTest
import AppKit
@testable import looklook

final class BeautifyRendererTests: XCTestCase {

    private func baseImage(width: Int, height: Int, color: CGColor) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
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

    func testOriginalAspectAddsSymmetricPadding() {
        let base = baseImage(width: 400, height: 200, color: CGColor(gray: 1, alpha: 1))
        var style = BeautifyStyle()
        style.aspect = .original
        style.padding = 0.1
        let size = BeautifyRenderer.canvasSize(content: CGSize(width: 400, height: 200), style: style)
        XCTAssertEqual(size.width, 440, accuracy: 0.5)
        XCTAssertEqual(size.height, 240, accuracy: 0.5)
    }

    func testRatioNeverCropsContent() {
        let base = baseImage(width: 400, height: 200, color: CGColor(gray: 1, alpha: 1))
        for aspect in BeautifyStyle.Aspect.allCases {
            var style = BeautifyStyle()
            style.aspect = aspect
            style.padding = 0.05
            let size = BeautifyRenderer.canvasSize(content: CGSize(width: 400, height: 200), style: style)
            XCTAssertGreaterThanOrEqual(size.width, 400)
            XCTAssertGreaterThanOrEqual(size.height, 200)
            if let ratio = aspect.value {
                XCTAssertEqual(size.width / size.height, ratio, accuracy: 0.01, "比例不对：\(aspect)")
            }
        }
    }

    func testTransparentBackgroundLeavesCornersClear() throws {
        let base = baseImage(width: 100, height: 100, color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        var style = BeautifyStyle()
        style.background = .transparent
        style.padding = 0.2
        style.shadow = 0
        let output = try XCTUnwrap(BeautifyRenderer.render(base: base, style: style))
        let corner = try XCTUnwrap(pixel(output.image, x: 1, y: 1))
        XCTAssertEqual(corner.a, 0, "透明背景四角必须是透明")
        let center = try XCTUnwrap(pixel(output.image, x: output.image.width / 2, y: output.image.height / 2))
        XCTAssertGreaterThan(center.r, 200)
        XCTAssertLessThan(center.g, 40)
    }

    func testSolidBackgroundFillsCanvasAndContentIsCentered() throws {
        let base = baseImage(width: 100, height: 100, color: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        var style = BeautifyStyle()
        style.background = .solid(RGBAColor(red: 0.1, green: 0.8, blue: 0.2))
        style.padding = 0.1
        style.shadow = 0
        style.cornerRadius = 0
        let output = try XCTUnwrap(BeautifyRenderer.render(base: base, style: style))
        let corner = try XCTUnwrap(pixel(output.image, x: 2, y: 2))
        XCTAssertEqual(corner.g, 204, accuracy: 6)

        let rect = output.contentRect
        XCTAssertEqual(rect.midX, CGFloat(output.image.width) / 2, accuracy: 0.5)
        XCTAssertEqual(rect.midY, CGFloat(output.image.height) / 2, accuracy: 0.5)
        let inside = try XCTUnwrap(pixel(output.image, x: Int(rect.midX), y: Int(rect.midY)))
        XCTAssertGreaterThan(inside.b, 200)
    }

    func testOutputIsStableForSameInput() throws {
        let base = baseImage(width: 120, height: 80, color: CGColor(gray: 0.5, alpha: 1))
        let style = BeautifyStyle()
        let first = try XCTUnwrap(BeautifyRenderer.render(base: base, style: style))
        let second = try XCTUnwrap(BeautifyRenderer.render(base: base, style: style))
        XCTAssertEqual(first.image.width, second.image.width)
        XCTAssertEqual(first.image.height, second.image.height)

        if ProcessInfo.processInfo.environment["LOOKLOOK_BEAUTIFY_DUMP"] != nil {
            let rep = NSBitmapImageRep(cgImage: first.image)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/beautify-sample.png"))
            }
        }
    }
}
