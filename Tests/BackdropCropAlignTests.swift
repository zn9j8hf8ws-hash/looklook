import XCTest
import AppKit
@testable import looklook

/// 底片裁剪的坐标对齐：quartz 是「左上原点、y 向下」，CGImage 裁剪也是「左上原点、y 向下」，
/// 两者同向，所以只该做平移与缩放，不能再翻一次。
final class BackdropCropAlignTests: XCTestCase {

    private let red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)
    private let blue = CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)
    private let green = CGColor(srgbRed: 0.1, green: 0.8, blue: 0.2, alpha: 1)

    /// 上红、中蓝、下绿的横条图，每条约 1/3 高
    private func bandsImage(width: Int = 2000, height: Int = 1000) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // CGContext 原点在左下：先画绿，再画蓝，最后画红，画出来就是上红下绿
        let third = CGFloat(height) / 3
        ctx.setFillColor(green)
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: third))
        ctx.setFillColor(blue)
        ctx.fill(CGRect(x: 0, y: third, width: CGFloat(width), height: third))
        ctx.setFillColor(red)
        ctx.fill(CGRect(x: 0, y: third * 2, width: CGFloat(width), height: third))
        return ctx.makeImage()!
    }

    private func display(quartzFrame: CGRect, scale: CGFloat = 2) -> CapturedDisplay {
        CapturedDisplay(displayID: 1,
                        quartzFrame: quartzFrame,
                        pixelSize: CGSize(width: quartzFrame.width * scale, height: quartzFrame.height * scale),
                        image: bandsImage(width: Int(quartzFrame.width * scale), height: Int(quartzFrame.height * scale)))
    }

    private func meanColor(_ image: CGImage) -> (r: Double, g: Double, b: Double) {
        let w = 4, h = 4
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        let gctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gctx
        NSImage(cgImage: image, size: NSSize(width: w, height: h)).draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        var sum = (0.0, 0.0, 0.0)
        for y in 0..<h {
            for x in 0..<w {
                let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                sum.0 += c.redComponent; sum.1 += c.greenComponent; sum.2 += c.blueComponent
            }
        }
        let n = Double(w * h)
        return (sum.0 / n, sum.1 / n, sum.2 / n)
    }

    /// 屏幕上方（quartz y 小）对应图像上方，不能上下颠倒
    func testCropKeepsVerticalDirection() {
        let result = CaptureResult(displays: [display(quartzFrame: CGRect(x: 0, y: 0, width: 1000, height: 500))],
                             windows: [],
                             geometry: ScreenGeometry(primaryHeight: 500))
        // 顶部 1/3：红
        guard let top = ToolbarBackdrop.crop(result: result, quartzRect: CGRect(x: 100, y: 50, width: 200, height: 54)) else {
            return XCTFail("顶部裁剪失败")
        }
        let topColor = meanColor(top)
        XCTAssertGreaterThan(topColor.r, 0.7, "屏幕顶部应该裁到红色，实际 (\(topColor))")
        XCTAssertLessThan(topColor.b, 0.4)

        // 底部 1/3：绿
        guard let bottom = ToolbarBackdrop.crop(result: result, quartzRect: CGRect(x: 100, y: 420, width: 200, height: 54)) else {
            return XCTFail("底部裁剪失败")
        }
        let bottomColor = meanColor(bottom)
        XCTAssertGreaterThan(bottomColor.g, 0.6, "屏幕底部应该裁到绿色，实际 (\(bottomColor))")
        XCTAssertLessThan(bottomColor.r, 0.4)
    }

    /// 显示器原点不在 (0,0) 时，横向也要按显示器原点平移
    func testCropHandlesNonZeroDisplayOrigin() {
        let result = CaptureResult(displays: [display(quartzFrame: CGRect(x: 1440, y: 0, width: 1000, height: 500))],
                             windows: [],
                             geometry: ScreenGeometry(primaryHeight: 500))
        guard let image = ToolbarBackdrop.crop(result: result, quartzRect: CGRect(x: 1540, y: 50, width: 200, height: 54)) else {
            return XCTFail("副屏裁剪失败")
        }
        let color = meanColor(image)
        XCTAssertGreaterThan(color.r, 0.7, "副屏顶部应仍是红色，实际 (\(color))")
    }

    /// Retina 缩放：裁剪框的像素尺寸要按 backingScaleFactor 放大，长宽比不变
    func testCropScalesWithBackingFactor() {
        let result = CaptureResult(displays: [display(quartzFrame: CGRect(x: 0, y: 0, width: 1000, height: 500), scale: 2)],
                             windows: [],
                             geometry: ScreenGeometry(primaryHeight: 500))
        guard let image = ToolbarBackdrop.crop(result: result, quartzRect: CGRect(x: 100, y: 100, width: 200, height: 54)) else {
            return XCTFail("裁剪失败")
        }
        XCTAssertEqual(image.width, 400, accuracy: 1)
        XCTAssertEqual(image.height, 108, accuracy: 1)
    }
}
