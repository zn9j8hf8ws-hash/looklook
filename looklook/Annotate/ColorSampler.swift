import AppKit
import CoreGraphics

/// 取色器：从截图自身的像素取值，不重新抓屏。
///
/// 两条硬规矩：
/// - 唯一坐标真值是**截图像素坐标**。屏幕点、选区偏移、多屏缩放都先换算到这里，不做反向推导。
/// - 采样前统一转到 sRGB 再读字节。Mac 截图是 Display P3，直接读原始 BGRA 会偏色。
enum ColorSampler {

    /// 一块按 sRGB 解码好的像素（行优先，RGBA 8 位）
    struct Patch {
        let width: Int
        let height: Int
        let pixels: [UInt8]
        /// 左上角在整张图里的像素坐标（已夹到图内）
        let originX: Int
        let originY: Int

        /// 左上角为原点的相对坐标
        func color(dx: Int, dy: Int) -> RGBAColor? {
            guard dx >= 0, dy >= 0, dx < width, dy < height else { return nil }
            let index = (dy * width + dx) * 4
            guard index + 3 < pixels.count else { return nil }
            let alpha = Double(pixels[index + 3]) / 255
            // 上下文是 premultipliedLast：半透明像素先把颜色除回去，取色器要的是"看到的颜色"
            let scale = alpha > 0.004 ? 1 / alpha : 0
            return RGBAColor(red: min(1, Double(pixels[index]) / 255 * scale),
                             green: min(1, Double(pixels[index + 1]) / 255 * scale),
                             blue: min(1, Double(pixels[index + 2]) / 255 * scale),
                             alpha: alpha)
        }
    }

    /// 取 `center` 周围的一块方形邻域（放大镜要用 8×8 ~ 16×16）。`size` 为奇数时正好以中心像素为轴
    static func patch(_ image: CGImage, centerX: Int, centerY: Int, size: Int = 16) -> Patch? {
        let imageWidth = image.width, imageHeight = image.height
        guard imageWidth > 0, imageHeight > 0 else { return nil }
        let side = max(1, size)
        let width = min(side, imageWidth)
        let height = min(side, imageHeight)
        let originX = min(max(centerX - side / 2, 0), imageWidth - width)
        let originY = min(max(centerY - side / 2, 0), imageHeight - height)

        guard let cropped = image.cropping(to: CGRect(x: originX, y: originY, width: width, height: height)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        return Patch(width: width, height: height, pixels: buffer, originX: originX, originY: originY)
    }

    /// 单点取色（像素坐标，超出边界夹到边上）
    static func sample(_ image: CGImage, x: Int, y: Int) -> RGBAColor? {
        let px = min(max(x, 0), max(0, image.width - 1))
        let py = min(max(y, 0), max(0, image.height - 1))
        return patch(image, centerX: px, centerY: py, size: 1)?.color(dx: 0, dy: 0)
    }
}
