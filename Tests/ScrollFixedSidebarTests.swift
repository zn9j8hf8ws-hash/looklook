import XCTest
import AppKit
@testable import looklook

@MainActor
final class ScrollFixedSidebarTests: XCTestCase {

    private func page(width: Int = 600, height: Int = 1400) -> CGImage {
        let context = makeContext(width: width, height: height)
        context.setFillColor(CGColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 伪文字：每行长短不一的色块 + 偶发标题条，保证每行都是唯一指纹
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((seed >> 33) % 1000) / 1000
        }
        var y = 16
        while y < height - 20 {
            if next() < 0.12 {
                context.setFillColor(CGColor(srgbRed: 0.15, green: 0.16, blue: 0.22, alpha: 1))
                context.fill(CGRect(x: 70, y: CGFloat(height - y - 18), width: CGFloat(120 + next() * 200), height: 18))
                y += 38
                continue
            }
            var x = 70.0
            while x < Double(width) - 90 {
                let w = 12 + next() * 46
                let dark = 0.25 + next() * 0.35
                context.setFillColor(CGColor(srgbRed: dark, green: dark, blue: dark + 0.05, alpha: 1))
                context.fill(CGRect(x: x, y: CGFloat(height - y - 11), width: w, height: 11))
                x += w + 6
            }
            y += 22 + Int(next() * 8)
        }
        return context.makeImage()!
    }

    private func frame(page: CGImage, top: Int, height: Int = 500) -> CGImage {
        let context = makeContext(width: page.width, height: height)
        let crop = page.cropping(to: CGRect(x: 0, y: top, width: page.width, height: height))!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: page.width, height: height))
        // 固定侧栏：每帧都在同一屏幕位置，图块也一样
        context.setFillColor(CGColor(srgbRed: 0.16, green: 0.20, blue: 0.30, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 60, height: height))
        context.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.98, alpha: 1))
        context.fill(CGRect(x: 14, y: height - 120, width: 32, height: 40))
        return context.makeImage()!
    }

    private func makeContext(width: Int, height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    /// 把整张图读成 RGBA 字节，坐标按左上角原点
    private func pixels(_ image: CGImage) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                                    bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buffer
    }

    private func rgb(_ buffer: [UInt8], width: Int, x: Int, y: Int) -> (Int, Int, Int) {
        let index = (y * width + x) * 4
        return (Int(buffer[index]), Int(buffer[index + 1]), Int(buffer[index + 2]))
    }

    func testFixedSidebarIsMaskedBelowFirstViewport() throws {
        let page = page()
        let canvas = ScrollCanvas()
        canvas.start(with: frame(page: page, top: 0), scale: 1)
        for step in 1...9 {
            XCTAssertTrue(canvas.add(frame(page: page, top: step * 100)), "第 \(step) 帧应被接受")
        }
        let output = try XCTUnwrap(canvas.image)
        XCTAssertGreaterThanOrEqual(output.height, 1200)
        let buffer = pixels(output)

        // 首屏的侧栏图块保留
        let glyph = rgb(buffer, width: output.width, x: 30, y: 100)
        XCTAssertGreaterThan(glyph.0, 200, "首屏侧栏图块应保留")

        // 往下：整条左侧列带都不能再出现侧栏的深蓝色
        var dark = 0, total = 0
        for y in stride(from: 600, to: min(output.height, 1300), by: 7) {
            for x in 0..<50 {
                let pixel = rgb(buffer, width: output.width, x: x, y: y)
                total += 1
                if abs(pixel.0 - 41) < 14, abs(pixel.1 - 51) < 14, abs(pixel.2 - 77) < 14 { dark += 1 }
            }
        }
        XCTAssertLessThan(Double(dark) / Double(total), 0.03, "侧栏不该在下面重复出现")
    }

    func testMaskCopiesPageBackgroundNotFirstColumn() throws {
        let context = makeContext(width: 100, height: 10)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 10, y: 0, width: 90, height: 10))
        // 内侧第 0 列压着文字，第 1 列起是页面底色
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 10, y: 0, width: 1, height: 10))

        let source = context.makeImage()!
        let masked = try XCTUnwrap(ScrollCanvas.maskFixedColumns(source, left: 10, right: 0))
        let buffer = pixels(masked)
        let left = rgb(buffer, width: 100, x: 3, y: 5)
        XCTAssertEqual(left.0, 0)
        XCTAssertEqual(left.1, 0)
        XCTAssertEqual(left.2, 255, "应取众数底色，而不是紧贴边界的绿色文字列")
    }
}
