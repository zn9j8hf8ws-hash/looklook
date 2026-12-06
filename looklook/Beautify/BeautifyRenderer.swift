import CoreGraphics
import Foundation

/// 截图美化的唯一渲染实现：工作区预览、复制、保存都走这里，禁止第二套绘制。
/// 坐标一律用像素，尺寸由截图自身像素决定，换机器/分辨率不影响结果。
enum BeautifyRenderer {

    struct Output {
        let image: CGImage
        /// 截图在成品里的位置（像素），供预览做命中/说明
        let contentRect: CGRect
    }

    /// 目标画布尺寸：先按留白算出内容区，再按比例把画布撑到目标比例
    static func canvasSize(content: CGSize, style: BeautifyStyle) -> CGSize {
        let shortSide = min(content.width, content.height)
        let padding = shortSide * CGFloat(style.padding)
        var width = content.width + padding * 2
        var height = content.height + padding * 2
        guard let ratio = style.aspect.value else {
            return CGSize(width: ceil(width), height: ceil(height))
        }
        // 以内容区为准向外撑：宽度不够补宽，高度不够补高，绝不裁掉截图
        if width / height < ratio {
            width = height * ratio
        } else {
            height = width / ratio
        }
        return CGSize(width: ceil(width), height: ceil(height))
    }

    static func render(base: CGImage, style: BeautifyStyle) -> Output? {
        let content = CGSize(width: base.width, height: base.height)
        guard content.width > 0, content.height > 0 else { return nil }
        let canvas = canvasSize(content: content, style: style)
        guard canvas.width >= 1, canvas.height >= 1 else { return nil }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil,
                                      width: Int(canvas.width),
                                      height: Int(canvas.height),
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.clear(CGRect(origin: .zero, size: canvas))

        drawBackground(style.background, in: context, canvas: canvas)

        let origin = CGPoint(x: (canvas.width - content.width) / 2,
                             y: (canvas.height - content.height) / 2)
        let frame = CGRect(origin: origin, size: content)
        let shortSide = min(content.width, content.height)
        let radius = clampedRadius(content: content, style: style)
        let rounded = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 阴影：先铺一层同形状的黑色底，再叠截图，阴影只从边缘露出
        let shadow = shortSide * CGFloat(style.shadow)
        // 小截图（图标、小按钮）撑不起阴影：短边不到 40 px 时阴影半径比图还大，糊成一圈黑边
        if shadow > 0.5, shortSide >= 40 {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -shadow * 0.35),
                              blur: shadow * 1.6,
                              color: CGColor(gray: 0, alpha: 0.35))
            context.addPath(rounded)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fillPath()
            context.restoreGState()
        }

        context.saveGState()
        context.addPath(rounded)
        context.clip()
        context.draw(base, in: frame)
        context.restoreGState()

        guard let image = context.makeImage() else { return nil }
        return Output(image: image, contentRect: frame)
    }

    /// 圆角上限：短边的 20%。比例是按短边算的，小图会撞上"半径比图还大"，
    /// 圆角直接把整张吃成一个圆点，所以这里再夹一道绝对上限。
    static func clampedRadius(content: CGSize, style: BeautifyStyle) -> CGFloat {
        let shortSide = min(content.width, content.height)
        guard shortSide > 0 else { return 0 }
        return min(shortSide * CGFloat(style.cornerRadius), shortSide * 0.2, shortSide / 2)
    }

    private static func drawBackground(_ background: BeautifyStyle.Background,
                                       in context: CGContext,
                                       canvas: CGSize) {
        let rect = CGRect(origin: .zero, size: canvas)
        switch background {
        case .transparent:
            return
        case .solid(let color):
            context.setFillColor(cgColor(color))
            context.fill(rect)
        case .gradient(let start, let end):
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let gradient = CGGradient(colorsSpace: space,
                                            colors: [cgColor(start), cgColor(end)] as CFArray,
                                            locations: [0, 1]) else { return }
            context.saveGState()
            context.addRect(rect)
            context.clip()
            context.drawLinearGradient(gradient,
                                       start: CGPoint(x: rect.minX, y: rect.maxY),
                                       end: CGPoint(x: rect.maxX, y: rect.minY),
                                       options: [])
            context.restoreGState()
        }
    }

    private static func cgColor(_ color: RGBAColor) -> CGColor {
        CGColor(srgbRed: CGFloat(color.red),
                green: CGFloat(color.green),
                blue: CGFloat(color.blue),
                alpha: CGFloat(color.alpha))
    }
}
