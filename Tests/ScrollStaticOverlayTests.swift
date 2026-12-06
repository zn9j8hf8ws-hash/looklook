import XCTest
import AppKit
@testable import looklook

@MainActor
final class ScrollStaticOverlayTests: XCTestCase {

    private let width = 1000
    private let viewHeight = 900
    private let step = 120

    private func make(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private func page(height: Int = 4000) -> CGImage {
        let context = make(width, height)
        context.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var seed: UInt64 = 999
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((seed >> 33) % 1000) / 1000
        }
        var y = 30
        while y < height - 40 {
            var x = 120.0
            while x < Double(width) - 120 {
                let w = 24 + next() * 80
                let d = 0.25 + next() * 0.3
                context.setFillColor(CGColor(srgbRed: d, green: d, blue: d, alpha: 1))
                context.fill(CGRect(x: x, y: CGFloat(height - y - 16), width: w, height: 16))
                x += w + 8
            }
            y += 32
        }
        return context.makeImage()!
    }

    /// 钉在屏幕上的「跳到最新」圆钮：每帧都在同一位置
    private func frame(page: CGImage, top: Int) -> CGImage {
        let context = make(width, viewHeight)
        let crop = page.cropping(to: CGRect(x: 0, y: top, width: width, height: viewHeight))!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: viewHeight))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 440, y: 10, width: 100, height: 100))
        return context.makeImage()!
    }

    private func magentaCount(_ image: CGImage) -> Int {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        var count = 0
        var index = 0
        while index < buffer.count {
            if buffer[index] > 200, buffer[index + 1] < 60, buffer[index + 2] > 200 { count += 1 }
            index += 4
        }
        return count
    }

    func testFloatingOverlayAppearsOnce() throws {
        let page = page()
        let canvas = ScrollCanvas()
        canvas.start(with: frame(page: page, top: 0), scale: 1)
        for index in 1...9 {
            XCTAssertTrue(canvas.add(frame(page: page, top: index * step)), "第 \(index) 帧应被接受")
        }
        let output = try XCTUnwrap(canvas.image)
        let one = Int(Double.pi * 60 * 60)
        let count = magentaCount(output)
        XCTAssertGreaterThan(count, one / 2, "首屏那一次应该保留")
        XCTAssertLessThan(count, Int(Double(one) * 1.6), "浮层不该在下面每一段重复出现")
    }
}
