import AppKit
import CoreImage
import CoreText

/// 标注渲染器：输入「底图 + 对象列表」，输出合成图。
/// 必须是离屏可调用的——P2 的预览、双击复制、P6 录制中标注、P7 拼接预览共用同一实现。
enum AnnotationRenderer {

    /// 画布坐标（原点左上、y 向下，单位点）→ 位图坐标（原点左下、y 向上）。
    /// 画布坐标（y 向下、单位点）→ 位图坐标（y 向上、单位像素）。
    /// 必须同时做缩放：位图可能是 Retina 的 2x。
    static func flipped(_ rect: CGRect, scale: CGFloat, canvasHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX * scale,
               y: canvasHeight - rect.maxY * scale,
               width: rect.width * scale,
               height: rect.height * scale)
    }

    static func render(base: CGImage?,
                       canvasSize: CGSize,
                       objects: [AnnotationObject],
                       scale: CGFloat) -> CGImage? {
        let width = Int((canvasSize.width * scale).rounded())
        let height = Int((canvasSize.height * scale).rounded())
        guard width > 0, height > 0 else { return nil }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }

        context.interpolationQuality = .high
        if let base {
            context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        } else {
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }

        let canvasHeight = CGFloat(height)
        for object in objects {
            draw(object, in: context, base: base, scale: scale, canvasHeight: canvasHeight)
        }
        return context.makeImage()
    }

    // MARK: - 单对象

    private static func draw(_ object: AnnotationObject,
                             in context: CGContext,
                             base: CGImage?,
                             scale: CGFloat,
                             canvasHeight: CGFloat) {
        let rect = object.rect
        let lineWidth = max(1, object.style.lineWidth * scale)
        let color = object.style.color

        if object.rotation != 0 {
            let center = CGPoint(x: object.rect.midX * scale,
                                 y: canvasHeight - object.rect.midY * scale)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: -object.rotation)
            context.translateBy(x: -center.x, y: -center.y)
        }
        defer { if object.rotation != 0 { context.restoreGState() } }

        switch object.tool {
        case .rect:
            let frame = flipped(rect, scale: scale, canvasHeight: canvasHeight)
            let path = object.style.shape == .ellipse
                ? CGPath(ellipseIn: frame, transform: nil)
                : CGPath(roundedRect: frame,
                         cornerWidth: object.style.cornerRadius * scale,
                         cornerHeight: object.style.cornerRadius * scale,
                         transform: nil)
            if object.style.filled {
                context.setFillColor(cgColor(color))
                context.addPath(path)
                context.fillPath()
            } else {
                context.setStrokeColor(cgColor(color))
                context.setLineWidth(lineWidth)
                context.setLineJoin(.round)
                context.addPath(path)
                context.strokePath()
            }

        case .arrow:
            guard object.points.count >= 2 else { return }
            drawArrow(from: object.points[0],
                      to: object.points[1],
                      style: object.style,
                      in: context,
                      scale: scale,
                      canvasHeight: canvasHeight,
                      lineWidth: lineWidth)

        case .pen:
            guard object.points.count >= 1 else { return }
            let path = penPath(object.points, scale: scale, canvasHeight: canvasHeight)
            let base = object.style.color
            let penStyle = object.style.penStyle

            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch penStyle {
            case .glow:
                let underlay = AnnotationRenderSpec.glowUnderlay(width: Double(lineWidth))
                context.setStrokeColor(cgColor(base, alphaMultiplier: underlay.alpha))
                context.setLineWidth(CGFloat(underlay.width))
                context.addPath(path)
                context.strokePath()

                context.setStrokeColor(cgColor(base))
                context.setLineWidth(lineWidth)
                context.addPath(path)
                context.strokePath()

            case .dashed:
                context.setStrokeColor(cgColor(base))
                context.setLineWidth(lineWidth)
                context.setLineDash(phase: 0,
                                    lengths: AnnotationRenderSpec.dashPattern(width: Double(lineWidth)))
                context.addPath(path)
                context.strokePath()
                context.setLineDash(phase: 0, lengths: [])

            case .standard, .highlighter:
                context.setStrokeColor(cgColor(base,
                                               alphaMultiplier: AnnotationRenderSpec.penOpacity(penStyle)))
                context.setLineWidth(lineWidth * CGFloat(AnnotationRenderSpec.penWidthScale(penStyle)))
                context.addPath(path)
                context.strokePath()
            }
            context.restoreGState()

        case .mosaic:
            guard let base else { return }
            drawMosaic(rect: rect, style: object.style, base: base, in: context,
                       scale: scale, canvasHeight: canvasHeight)

        case .text:
            drawText(object, in: context, scale: scale, canvasHeight: canvasHeight)

        case .number:
            drawNumber(object, in: context, scale: scale, canvasHeight: canvasHeight, lineWidth: lineWidth)

        case .select:
            break
        }
    }

    /// 步骤编号：与预览同一套几何/配色，只换成像素坐标
    private static func drawNumber(_ object: AnnotationObject,
                                   in context: CGContext,
                                   scale: CGFloat,
                                   canvasHeight: CGFloat,
                                   lineWidth: CGFloat) {
        guard let value = object.numberValue else { return }
        let frame = flipped(object.rect, scale: scale, canvasHeight: canvasHeight)
        let radius = frame.height * CGFloat(NumberBadge.cornerRatio)
        let path: CGPath
        switch object.style.numberShape {
        case .circle, .hollowCircle:
            path = CGPath(ellipseIn: frame, transform: nil)
        case .roundedRect:
            path = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        let fill = cgColor(object.style.color)
        if object.style.numberShape == .hollowCircle {
            context.setStrokeColor(fill)
            context.setLineWidth(lineWidth)
            context.addPath(path)
            context.strokePath()
        } else {
            context.setFillColor(fill)
            context.addPath(path)
            context.fillPath()
        }

        let textColor = object.style.numberShape == .hollowCircle
            ? object.style.color
            : NumberBadge.textColor(on: object.style.color)
        let fontSize = NumberBadge.fontSize(for: object.rect) * scale
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attributed = NSAttributedString(string: "\(value)", attributes: [
            .font: font,
            .foregroundColor: NSColor(srgbRed: CGFloat(textColor.red),
                                      green: CGFloat(textColor.green),
                                      blue: CGFloat(textColor.blue), alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let textBounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        context.saveGState()
        // 位图 y 向上：平移到徽章中心后局部翻成 y 向下，再把文字中心对到原点
        context.translateBy(x: frame.midX, y: frame.midY)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = CGPoint(x: -textBounds.width / 2 - textBounds.minX,
                                       y: -textBounds.height / 2 - textBounds.minY)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func drawArrow(from start: CGPoint,
                                  to end: CGPoint,
                                  style: AnnotationStyle,
                                  in context: CGContext,
                                  scale: CGFloat,
                                  canvasHeight: CGFloat,
                                  lineWidth: CGFloat) {
        let a = CGPoint(x: start.x * scale, y: canvasHeight - start.y * scale)
        let b = CGPoint(x: end.x * scale, y: canvasHeight - end.y * scale)
        let angle = atan2(b.y - a.y, b.x - a.x)
        // 头部尺寸统一由 AnnotationRenderSpec 给出（点），这里乘 scale 换成像素
        let headLength = CGFloat(AnnotationRenderSpec.headLength(lineWidth: style.lineWidth)) * scale
        let headWidth = CGFloat(AnnotationRenderSpec.headWidth(lineWidth: style.lineWidth)) * scale
        let normal = CGPoint(x: -sin(angle), y: cos(angle))

        func point(at distance: CGFloat, from origin: CGPoint, angle: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + distance * cos(angle), y: origin.y + distance * sin(angle))
        }
        func headPoints(tip: CGPoint, direction: CGFloat) -> (CGPoint, CGPoint) {
            let left = CGPoint(x: tip.x - headLength * cos(direction) + headWidth / 2 * sin(direction),
                               y: tip.y - headLength * sin(direction) - headWidth / 2 * cos(direction))
            let right = CGPoint(x: tip.x - headLength * cos(direction) - headWidth / 2 * sin(direction),
                                y: tip.y - headLength * sin(direction) + headWidth / 2 * cos(direction))
            return (left, right)
        }
        func strokeLine(_ p1: CGPoint, _ p2: CGPoint, width: CGFloat, dash: [CGFloat]? = nil) {
            context.saveGState()
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            if let dash { context.setLineDash(phase: 0, lengths: dash) }
            context.move(to: p1)
            context.addLine(to: p2)
            context.strokePath()
            context.restoreGState()
        }

        context.setStrokeColor(cgColor(style.color))
        context.setFillColor(cgColor(style.color))
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let (left, right) = headPoints(tip: b, direction: angle)
        // 杆的终点：实心头留出一点重叠，空心头停在头部底边
        let shaftEnd = point(at: headLength * (style.arrowHead == .hollow ? 1 : 0.85),
                             from: b, angle: angle + .pi)

        switch style.shaftStyle {
        case .solid:
            strokeLine(a, shaftEnd, width: lineWidth)

        case .dashed:
            strokeLine(a, shaftEnd, width: lineWidth,
                       dash: AnnotationRenderSpec.dashPattern(width: Double(lineWidth)))

        case .double:
            let (offset, thinWidth) = AnnotationRenderSpec.doubleShaft(width: Double(lineWidth))
            for sign in [-1.0, 1.0] {
                let shift = CGPoint(x: normal.x * CGFloat(offset) * CGFloat(sign),
                                    y: normal.y * CGFloat(offset) * CGFloat(sign))
                strokeLine(CGPoint(x: a.x + shift.x, y: a.y + shift.y),
                           CGPoint(x: shaftEnd.x + shift.x, y: shaftEnd.y + shift.y),
                           width: CGFloat(thinWidth))
            }
        }

        switch style.arrowHead {
        case .solid:
            // 先填再描同一条边：填充的三角尖角很硬，描一圈圆角连接把尖和两翼磨圆
            func headPath() {
                context.move(to: b)
                context.addLine(to: left)
                context.addLine(to: right)
                context.closePath()
            }
            headPath()
            context.fillPath()
            headPath()
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.setLineWidth(max(1, lineWidth * 0.5))
            context.strokePath()

        case .hollow:
            context.move(to: b)
            context.addLine(to: left)
            context.addLine(to: right)
            context.closePath()
            context.strokePath()

        case .line:
            break
        }
    }

    private static func penPath(_ points: [CGPoint], scale: CGFloat, canvasHeight: CGFloat) -> CGPath {
        let converted = points.map { CGPoint(x: $0.x * scale, y: canvasHeight - $0.y * scale) }
        let path = CGMutablePath()
        guard let first = converted.first else { return path }
        path.move(to: first)
        guard converted.count > 2 else {
            if converted.count == 2 { path.addLine(to: converted[1]) }
            return path
        }
        for index in 1..<(converted.count - 1) {
            let current = converted[index]
            let next = converted[index + 1]
            let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
            path.addQuadCurve(to: mid, control: current)
        }
        path.addLine(to: converted[converted.count - 1])
        return path
    }

    private static func drawMosaic(rect: CGRect,
                                   style: AnnotationStyle,
                                   base: CGImage,
                                   in context: CGContext,
                                   scale: CGFloat,
                                   canvasHeight: CGFloat) {
        let target = flipped(rect, scale: scale, canvasHeight: canvasHeight)
        guard target.width >= 1, target.height >= 1 else { return }

        context.saveGState()
        context.clip(to: target)

        switch style.mosaicMode {
        case .solid:
            context.setFillColor(cgColor(style.color))
            context.fill(target)

        case .pixelate:
            let crop = CGRect(x: rect.minX * scale,
                              y: rect.minY * scale,
                              width: rect.width * scale,
                              height: rect.height * scale).integral
            let bounds = CGRect(x: 0, y: 0, width: base.width, height: base.height)
            let safeCrop = crop.intersection(bounds)
            if let cropped = base.cropping(to: safeCrop),
               let pixelated = pixelate(cropped, block: max(2, style.mosaicStrength * 30)) {
                let drawRect = CGRect(x: target.minX + (safeCrop.minX - crop.minX),
                                      y: target.maxY - (safeCrop.maxY - crop.minY),
                                      width: safeCrop.width,
                                      height: safeCrop.height)
                context.draw(pixelated, in: drawRect)
            }

        case .blur:
            let crop = CGRect(x: rect.minX * scale,
                              y: rect.minY * scale,
                              width: rect.width * scale,
                              height: rect.height * scale).integral
            let bounds = CGRect(x: 0, y: 0, width: base.width, height: base.height)
            let safeCrop = crop.intersection(bounds)
            if let cropped = base.cropping(to: safeCrop),
               let blurred = blur(cropped, radius: max(2, style.mosaicStrength * 30)) {
                let drawRect = CGRect(x: target.minX + (safeCrop.minX - crop.minX),
                                      y: target.maxY - (safeCrop.maxY - crop.minY),
                                      width: safeCrop.width,
                                      height: safeCrop.height)
                context.draw(blurred, in: drawRect)
            }
        }

        context.restoreGState()
    }

    private static func pixelate(_ image: CGImage, block: CGFloat) -> CGImage? {
        let smallWidth = max(1, Int(CGFloat(image.width) / block))
        let smallHeight = max(1, Int(CGFloat(image.height) / block))
        guard let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let small = CGContext(data: nil, width: smallWidth, height: smallHeight,
                                    bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        small.interpolationQuality = .none
        small.draw(image, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
        guard let smallImage = small.makeImage() else { return nil }

        guard let big = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        big.interpolationQuality = .none
        big.draw(smallImage, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return big.makeImage()
    }

    private static func blur(_ image: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(output, from: input.extent)
    }

    private static func drawText(_ object: AnnotationObject,
                                 in context: CGContext,
                                 scale: CGFloat,
                                 canvasHeight: CGFloat) {
        let text = object.text ?? ""
        guard !text.isEmpty else { return }
        let target = flipped(object.rect, scale: scale, canvasHeight: canvasHeight)

        if let background = object.style.textBackground {
            context.setFillColor(cgColor(background))
            context.fill(target)
        }

        // 位图 y 向上：从框顶边起，局部翻成 y 向下，交给与预览/测量同一个排版引擎
        context.saveGState()
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        TextLayoutEngine.draw(text: text,
                              style: object.style,
                              mode: object.layoutMode,
                              topLeft: .zero,
                              in: context,
                              scale: scale)
        context.restoreGState()
    }

    private static func cgColor(_ color: RGBAColor, alphaMultiplier: Double = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(color.red),
                green: CGFloat(color.green),
                blue: CGFloat(color.blue),
                alpha: CGFloat(color.alpha * alphaMultiplier))
    }
}
