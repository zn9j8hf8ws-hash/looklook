import AppKit

/// 覆盖层上的实时预览绘制。导出/复制走 `AnnotationRenderer`（离屏、按像素），
/// 这里只服务于屏幕预览：同一套样式模型，按视图坐标（y 向上）画。
enum AnnotationPreviewDrawer {

    static func draw(_ object: AnnotationObject,
                     in context: CGContext,
                     canvasOrigin: CGPoint,
                     sourceImage: CGImage?,
                     sourceScale: CGFloat) {
        let rect = viewRect(object.rect, canvasOrigin: canvasOrigin)
        let lineWidth = max(1, object.style.lineWidth)
        let color = nsColor(object.style.color)

        if object.rotation != 0 {
            let center = viewPoint(object.center, canvasOrigin: canvasOrigin)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: -object.rotation)
            context.translateBy(x: -center.x, y: -center.y)
        }
        defer { if object.rotation != 0 { context.restoreGState() } }

        switch object.tool {
        case .rect:
            let path = object.style.shape == .ellipse
                ? NSBezierPath(ovalIn: rect)
                : NSBezierPath(roundedRect: rect,
                               xRadius: object.style.cornerRadius,
                               yRadius: object.style.cornerRadius)
            if object.style.filled {
                color.setFill()
                path.fill()
            } else {
                color.setStroke()
                path.lineWidth = lineWidth
                path.lineJoinStyle = .round
                path.stroke()
            }

        case .arrow:
            guard object.points.count >= 2 else { return }
            drawArrow(from: viewPoint(object.points[0], canvasOrigin: canvasOrigin),
                      to: viewPoint(object.points[1], canvasOrigin: canvasOrigin),
                      style: object.style,
                      lineWidth: lineWidth)

        case .pen:
            guard object.points.count >= 1 else { return }
            let path = NSBezierPath()
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let points = object.points.map { viewPoint($0, canvasOrigin: canvasOrigin) }
            path.move(to: points[0])
            if points.count > 2 {
                for index in 1..<(points.count - 1) {
                    let mid = CGPoint(x: (points[index].x + points[index + 1].x) / 2,
                                      y: (points[index].y + points[index + 1].y) / 2)
                    path.curve(to: mid,
                               controlPoint1: points[index],
                               controlPoint2: points[index])
                }
            }
            path.line(to: points[points.count - 1])
            color.setStroke()
            path.stroke()

        case .mosaic:
            context.saveGState()
            context.clip(to: rect)
            switch object.style.mosaicMode {
            case .solid:
                color.setFill()
                rect.fill()
            case .pixelate, .blur:
                guard let sourceImage else { return }
                let crop = CGRect(x: rect.minX * sourceScale,
                                  y: (CGFloat(sourceImage.height) - rect.maxY * sourceScale),
                                  width: rect.width * sourceScale,
                                  height: rect.height * sourceScale).integral
                let bounds = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
                let safe = crop.intersection(bounds)
                guard !safe.isNull, let cropped = sourceImage.cropping(to: safe) else { return }
                context.interpolationQuality = .none
                if object.style.mosaicMode == .pixelate,
                   let pixelated = pixelate(cropped, block: max(2, object.style.mosaicStrength * 30)) {
                    context.draw(pixelated, in: rect)
                } else if let blurred = blur(cropped, radius: max(2, object.style.mosaicStrength * 30)) {
                    context.draw(blurred, in: rect)
                }
            }
            context.restoreGState()

        case .text:
            drawText(object, in: rect)

        case .select:
            break
        }
    }

    // MARK: - 具体绘制

    private static func drawArrow(from a: CGPoint, to b: CGPoint, style: AnnotationStyle, lineWidth: CGFloat) {
        let color = nsColor(style.color)
        let angle = atan2(b.y - a.y, b.x - a.x)
        let headLength = max(12, lineWidth * 6)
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

        color.setStroke()
        color.setFill()

        let (left, right) = headPoints(tip: b, direction: angle)

        func stroke(_ points: [CGPoint], width: CGFloat = lineWidth, close: Bool = false) {
            guard let first = points.first else { return }
            let path = NSBezierPath()
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: first)
            for point in points.dropFirst() { path.line(to: point) }
            if close { path.close() }
            path.stroke()
        }

        switch style.arrowHead {
        case .solid, .double:
            let shaftEnd = point(at: headLength * 0.85, from: b, angle: angle + .pi)
            let shaftStart = style.arrowHead == .double
                ? point(at: headLength * 0.85, from: a, angle: angle)
                : a
            stroke([shaftStart, shaftEnd])

            let head = NSBezierPath()
            head.move(to: b)
            head.line(to: left)
            head.line(to: right)
            head.close()
            head.fill()

            if style.arrowHead == .double {
                let (startLeft, startRight) = headPoints(tip: a, direction: angle + .pi)
                let startHead = NSBezierPath()
                startHead.move(to: a)
                startHead.line(to: startLeft)
                startHead.line(to: startRight)
                startHead.close()
                startHead.fill()
            }

        case .hollow:
            stroke([a, point(at: headLength, from: b, angle: angle + .pi)])
            stroke([b, left, right], close: true)

        case .thin:
            stroke([a, b])
            stroke([left, b, right])

        case .dot:
            stroke([a, b])
            let radius = max(3, lineWidth * 1.9)
            NSBezierPath(ovalIn: CGRect(x: b.x - radius, y: b.y - radius,
                                        width: radius * 2, height: radius * 2)).fill()

        case .bar:
            stroke([a, b])
            let half = headWidth * 0.5
            stroke([CGPoint(x: b.x + half * sin(angle), y: b.y - half * cos(angle)),
                    CGPoint(x: b.x - half * sin(angle), y: b.y + half * cos(angle))],
                   width: lineWidth * 1.2)
        }
    }

    private static func drawText(_ object: AnnotationObject, in rect: CGRect) {
        let text = object.text ?? ""
        guard !text.isEmpty else { return }
        if let background = object.style.textBackground {
            nsColor(background).setFill()
            rect.fill()
        }
        let weight: NSFont.Weight = object.style.bold ? .bold : .regular
        var font: NSFont
        if object.style.monospaced {
            font = NSFont.monospacedSystemFont(ofSize: object.style.fontSize, weight: weight)
        } else if let name = object.style.fontName, let custom = NSFont(name: name, size: object.style.fontSize) {
            font = NSFontManager.shared.convert(custom, toHaveTrait: object.style.bold ? .boldFontMask : [])
        } else {
            font = NSFont.systemFont(ofSize: object.style.fontSize, weight: weight)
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
            .foregroundColor: nsColor(object.style.color),
            .paragraphStyle: paragraph
        ]
        (text as NSString).draw(in: rect, withAttributes: attributes)
    }

    private static func pixelate(_ image: CGImage, block: CGFloat) -> CGImage? {
        let smallWidth = max(1, Int(CGFloat(image.width) / block))
        let smallHeight = max(1, Int(CGFloat(image.height) / block))
        let space = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let small = CGContext(data: nil, width: smallWidth, height: smallHeight,
                                    bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        small.interpolationQuality = .none
        small.draw(image, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
        guard let smallImage = small.makeImage(),
              let big = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        big.interpolationQuality = .none
        big.draw(smallImage, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return big.makeImage()
    }

    private static func blur(_ image: CGImage, radius: CGFloat) -> CGImage? {
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        let input = CIImage(cgImage: image)
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }

    // MARK: - 坐标

    static func viewRect(_ canvasRect: CGRect, canvasOrigin: CGPoint) -> CGRect {
        CGRect(x: canvasOrigin.x + canvasRect.minX,
               y: canvasOrigin.y - canvasRect.maxY,
               width: canvasRect.width,
               height: canvasRect.height)
    }

    static func viewPoint(_ canvasPoint: CGPoint, canvasOrigin: CGPoint) -> CGPoint {
        CGPoint(x: canvasOrigin.x + canvasPoint.x, y: canvasOrigin.y - canvasPoint.y)
    }

    private static func nsColor(_ color: RGBAColor) -> NSColor {
        NSColor(srgbRed: CGFloat(color.red),
                green: CGFloat(color.green),
                blue: CGFloat(color.blue),
                alpha: CGFloat(color.alpha))
    }
}
