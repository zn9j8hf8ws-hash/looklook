import AppKit
import CoreImage

/// 工具条背后的"真玻璃"：
/// `NSVisualEffectView` 的材质会在背后再压一层很重的纱，实测在浅色界面下几乎是实心灰，
/// 透不出内容。这里改用截图会话已经冻结的画面——裁出工具条那块、做高斯模糊、直接铺在玻璃底下，
/// 通透度就完全可控了，而且画面本来就不动，不存在每帧重抓屏的开销。
enum ToolbarBackdrop {

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// - Parameters:
    ///   - quartzRect: 目标窗口在 quartz 全局坐标里的位置
    ///   - radius: 模糊半径（pt）。工具条高 54pt，取 16pt 还能看出明暗层次，再大就糊成一片
    static func blurred(from result: CaptureResult, quartzRect: CGRect, radius: CGFloat = 16) -> NSImage? {
        guard let cropped = crop(result: result, quartzRect: quartzRect),
              let filter = CIFilter(name: "CIGaussianBlur") else { return nil }

        let scale = cropped.width > 0 ? CGFloat(cropped.width) / max(quartzRect.width, 1) : 1
        let input = CIImage(cgImage: cropped)
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius * scale, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = context.createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: quartzRect.width, height: quartzRect.height))
    }

    /// 从冻结画面里裁出目标区域。多屏时取交集最大的那一块。
    static func crop(result: CaptureResult, quartzRect: CGRect) -> CGImage? {
        let candidates = result.displays.compactMap { display -> (CapturedDisplay, CGRect, CGFloat)? in
            let overlap = display.quartzFrame.intersection(quartzRect)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return nil }
            return (display, overlap, overlap.width * overlap.height)
        }
        guard let (display, _, _) = candidates.max(by: { $0.2 < $1.2 }) else { return nil }

        let local = quartzRect.offsetBy(dx: -display.quartzFrame.minX, dy: -display.quartzFrame.minY)
        let scaleX = display.pixelSize.width / display.quartzFrame.width
        let scaleY = display.pixelSize.height / display.quartzFrame.height

        // quartz 与 CGImage 裁剪都是「左上原点、y 向下」，同向，只做平移和缩放。
        // 早先这里按 y-up 多翻了一次，结果工具条取到的是屏幕上下镜像的那块内容：
        // 压在红图标上透出海水，离开红图标反而透出红晕（用户 2026-12-07 的 4 张实拍）。
        let pixelRect = CGRect(x: local.minX * scaleX,
                               y: local.minY * scaleY,
                               width: local.width * scaleX,
                               height: local.height * scaleY).integral
        let bounds = CGRect(origin: .zero, size: display.pixelSize)
        let clipped = pixelRect.intersection(bounds)
        guard clipped.width >= 1, clipped.height >= 1 else { return nil }
        return display.image.cropping(to: clipped)
    }

    /// 底片感知亮度（0–255）：压到 16×8 取均值，够判定用，也不值得为它多做一次缩放。
    /// 判定阈值与滞回在 `ToolbarTone` / `BackdropToneGate`，这里只负责量。
    static func meanLuminance(of image: NSImage) -> Double {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 255 }
        let w = 16, h = 8
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return 255 }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .low
        NSImage(cgImage: cg, size: NSSize(width: w, height: h)).draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()

        var sum = 0.0
        var count = 0.0
        for y in 0..<h {
            for x in 0..<w {
                guard let pixel = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                sum += ToolbarTone.luminance(red: Double(pixel.redComponent) * 255,
                                             green: Double(pixel.greenComponent) * 255,
                                             blue: Double(pixel.blueComponent) * 255)
                count += 1
            }
        }
        return count > 0 ? sum / count : 255
    }

    /// 预览/测试用：把一张现成图按矩形裁一块，走同一条模糊路径
    static func blurred(image: CGImage, rectInImage: CGRect, radius: CGFloat = 26) -> NSImage? {
        guard let cropped = image.cropping(to: rectInImage.integral),
              let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        let input = CIImage(cgImage: cropped)
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = context.createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: rectInImage.width, height: rectInImage.height))
    }
}
