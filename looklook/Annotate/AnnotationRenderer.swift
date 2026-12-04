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
            context.setStrokeColor(cgColor(color))
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(penPath(object.points, scale: scale, canvasHeight: canvasHeight))
            context.strokePath()

        case .mosaic:
            guard let base else { return }
            drawMosaic(rect: rect, style: object.style, base: base, in: context,
                       scale: scale, canvasHeight: canvasHeight)

        case .text:
            drawText(object, in: context, scale: scale, canvasHeight: canvasHeight)

        case .select:
            break
        }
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
        let headLength = max(14 * scale, lineWidth * 6)
        let headWidth = headLength * 0.62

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

        context.setStrokeColor(cgColor(style.color))
        context.setFillColor(cgColor(style.color))
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let (left, right) = headPoints(tip: b, direction: angle)

        switch style.arrowHead {
        case .solid, .double:
            let shaftEnd = point(at: headLength * 0.85, from: b, angle: angle + .pi)
            var shaftStart = a
            if style.arrowHead == .double {
                shaftStart = point(at: headLength * 0.85, from: a, angle: angle)
            }
            context.move(to: shaftStart)
            context.addLine(to: shaftEnd)
            context.strokePath()

            context.move(to: b)
            context.addLine(to: left)
            context.addLine(to: right)
            context.closePath()
            context.fillPath()

            if style.arrowHead == .double {
                let (startLeft, startRight) = headPoints(tip: a, direction: angle + .pi)
                context.move(to: a)
                context.addLine(to: startLeft)
                context.addLine(to: startRight)
                context.closePath()
                context.fillPath()
            }

        case .hollow:
            context.move(to: a)
            context.addLine(to: point(at: headLength, from: b, angle: angle + .pi))
            context.strokePath()

            context.move(to: b)
            context.addLine(to: left)
            context.addLine(to: right)
            context.closePath()
            context.strokePath()

        case .thin:
            context.move(to: a)
            context.addLine(to: b)
            context.strokePath()

            context.move(to: left)
            context.addLine(to: b)
            context.addLine(to: right)
            context.strokePath()

        case .dot:
            context.move(to: a)
            context.addLine(to: b)
            context.strokePath()

            let radius = max(3 * scale, lineWidth * 1.9)
            context.fillEllipse(in: CGRect(x: b.x - radius, y: b.y - radius,
                                           width: radius * 2, height: radius * 2))

        case .bar:
            context.move(to: a)
            context.addLine(to: b)
            context.strokePath()

            let half = headWidth * 0.5
            let barLeft = CGPoint(x: b.x + half * sin(angle), y: b.y - half * cos(angle))
            let barRight = CGPoint(x: b.x - half * sin(angle), y: b.y + half * cos(angle))
            context.setLineWidth(lineWidth * 1.2)
            context.move(to: barLeft)
            context.addLine(to: barRight)
            context.strokePath()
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

        let fontSize = object.style.fontSize * scale
        var font: NSFont
        if object.style.monospaced {
            font = NSFont.monospacedSystemFont(ofSize: fontSize,
                                               weight: object.style.bold ? .bold : .regular)
        } else {
            font = NSFont.systemFont(ofSize: fontSize, weight: object.style.bold ? .bold : .regular)
        }
        if object.style.italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }

        let paragraph = NSMutableParagraphStyle()
        switch object.style.alignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        paragraph.lineBreakMode = .byWordWrapping

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(srgbRed: CGFloat(object.style.color.red),
                                      green: CGFloat(object.style.color.green),
                                      blue: CGFloat(object.style.color.blue),
                                      alpha: CGFloat(object.style.color.alpha)),
            .paragraphStyle: paragraph
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)

        // CoreText 在 y 向上的位图上下文里直接画会上下颠倒/错位，
        // 统一翻成「左上角原点、y 向下」后用 AppKit 排版绘制，行为与覆盖层一致。
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: 0, y: canvasHeight)
        context.scaleBy(x: 1, y: -1)
        let graphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        attributed.draw(with: CGRect(x: object.rect.minX * scale,
                                     y: object.rect.minY * scale,
                                     width: max(1, object.rect.width * scale),
                                     height: max(1, object.rect.height * scale)),
                        options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    private static func cgColor(_ color: RGBAColor) -> CGColor {
        CGColor(srgbRed: CGFloat(color.red),
                green: CGFloat(color.green),
                blue: CGFloat(color.blue),
                alpha: CGFloat(color.alpha))
    }
}
