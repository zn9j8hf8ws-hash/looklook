import CoreGraphics
import CoreImage
import Foundation

/// 点击光圈的纯几何计算：给定点击位置和经过时间，算出画在成片里的矩形与不透明度。
///
/// 单独拆出来是为了能直接单测，不用真的录一段视频。
enum ClickHighlight {

    /// 光圈从出现到消失的总时长
    static let duration: TimeInterval = 0.5
    /// 光圈半径（单位：点，按录制区域换算成像素后再乘 outSize 比例）
    static let radius: CGFloat = 26

    struct Frame {
        let scope: CGRect      // 成片像素坐标（原点左下，CIImage 坐标系）
        let alpha: CGFloat
    }

    /// - Parameters:
    ///   - point: 点击位置，quartz 全局点坐标
    ///   - region: 录制区域，quartz 全局点坐标
    ///   - outputSize: 成片像素尺寸
    ///   - elapsed: 距点击过了多久（秒）
    static func frame(point: CGPoint, region: CGRect, outputSize: CGSize, elapsed: TimeInterval) -> Frame? {
        guard elapsed >= 0, elapsed <= duration, region.width > 0, region.height > 0 else { return nil }
        let scaleX = outputSize.width / region.width
        let scaleY = outputSize.height / region.height

        // 0–0.1s 弹出放大，之后保持，最后淡出
        let scale: CGFloat
        let alpha: CGFloat
        if elapsed < 0.1 {
            let progress = CGFloat(elapsed / 0.1)
            scale = 0.7 + 0.3 * progress
            alpha = 1
        } else {
            scale = 1
            let fade = CGFloat((elapsed - 0.1) / (duration - 0.1))
            alpha = max(0, 1 - fade)
        }

        let diameterX = radius * 2 * scaleX * scale
        let diameterY = radius * 2 * scaleY * scale
        let centerX = (point.x - region.minX) * scaleX
        let centerYFromTop = (point.y - region.minY) * scaleY
        let centerY = outputSize.height - centerYFromTop     // 翻成左下原点
        let rect = CGRect(x: centerX - diameterX / 2, y: centerY - diameterY / 2,
                          width: diameterX, height: diameterY)
        guard rect.intersects(CGRect(origin: .zero, size: outputSize)) else { return nil }
        return Frame(scope: rect, alpha: alpha)
    }

    /// 把圆环按 frame 叠到背景上；抽成纯函数，方便用固定背景单测
    static func composite(ring: CGImage, over background: CIImage, frame: Frame) -> CIImage {
        let source = CIImage(cgImage: ring)
        let scale = frame.scope.width / source.extent.width
        return source
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: frame.scope.minX, y: frame.scope.minY))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: frame.alpha),
            ])
            .composited(over: background)
    }

    /// 预先画好的白色圆环（128×128），每帧只做缩放与透明合成
    static func ringImage(size: Int = 128) -> CGImage? {
        guard let context = CGContext(data: nil, width: size, height: size,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: size, height: size))
        let inset: CGFloat = 18
        let circle = CGRect(x: inset, y: inset, width: CGFloat(size) - inset * 2, height: CGFloat(size) - inset * 2)
        // 深色描边打底：白底上也能看见
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        context.setLineWidth(CGFloat(size) * 0.085)
        context.strokeEllipse(in: circle)
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(CGFloat(size) * 0.065)
        context.strokeEllipse(in: circle)
        return context.makeImage()
    }
}
