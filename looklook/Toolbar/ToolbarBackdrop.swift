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

        // CGImage 的裁剪原点是左上角，quartz 是左下角，竖向要翻一次
        let pixelRect = CGRect(x: local.minX * scaleX,
                               y: (display.quartzFrame.height - local.maxY) * scaleY,
                               width: local.width * scaleX,
                               height: local.height * scaleY).integral
        let bounds = CGRect(origin: .zero, size: display.pixelSize)
        let clipped = pixelRect.intersection(bounds)
        guard clipped.width >= 1, clipped.height >= 1 else { return nil }
        return display.image.cropping(to: clipped)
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
