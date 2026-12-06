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

            // 与 AnnotationRenderer 共用 AnnotationRenderSpec，保证「设置里看到的就是画出来的」
            let penStyle = object.style.penStyle
            let base = nsColor(object.style.color)
            switch penStyle {
            case .glow:
                let underlay = AnnotationRenderSpec.glowUnderlay(width: Double(lineWidth))
                base.withAlphaComponent(base.alphaComponent * CGFloat(underlay.alpha)).setStroke()
                path.lineWidth = CGFloat(underlay.width)
                path.stroke()

                base.setStroke()
                path.lineWidth = lineWidth
                path.stroke()

            case .dashed:
                base.setStroke()
                path.lineWidth = lineWidth
                applyDash(path, AnnotationRenderSpec.dashPattern(width: Double(lineWidth)))
                path.stroke()

            case .standard, .highlighter:
                base.withAlphaComponent(base.alphaComponent
                                        * CGFloat(AnnotationRenderSpec.penOpacity(penStyle))).setStroke()
                path.lineWidth = lineWidth * CGFloat(AnnotationRenderSpec.penWidthScale(penStyle))
                path.stroke()
            }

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

        case .number:
            drawNumber(object, in: rect, lineWidth: lineWidth)

        case .select:
            break
        }
    }

    /// 步骤编号：底色块 + 居中数字，数字黑白由底色亮度决定
    private static func drawNumber(_ object: AnnotationObject, in rect: CGRect, lineWidth: CGFloat) {
        guard let value = object.numberValue else { return }
        let fill = nsColor(object.style.color)
        let path: NSBezierPath
        switch object.style.numberShape {
        case .circle, .hollowCircle:
            path = NSBezierPath(ovalIn: rect)
        case .roundedRect:
            let radius = rect.height * CGFloat(NumberBadge.cornerRatio)
            path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        }
        if object.style.numberShape == .hollowCircle {
            fill.setStroke()
            path.lineWidth = lineWidth
            path.stroke()
        } else {
            fill.setFill()
            path.fill()
        }

        let textColor = object.style.numberShape == .hollowCircle
            ? object.style.color
            : NumberBadge.textColor(on: object.style.color)
        let fontSize = NumberBadge.fontSize(for: rect)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: nsColor(textColor),
            .paragraphStyle: paragraph
        ]
        let text = "\(value)"
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(in: CGRect(x: rect.minX, y: rect.midY - size.height / 2,
                                           width: rect.width, height: size.height),
                                withAttributes: attributes)
    }

    // MARK: - 具体绘制

    private static func drawArrow(from a: CGPoint, to b: CGPoint, style: AnnotationStyle, lineWidth: CGFloat) {
        let color = nsColor(style.color)
        let angle = atan2(b.y - a.y, b.x - a.x)
        let headLength = CGFloat(AnnotationRenderSpec.headLength(lineWidth: style.lineWidth))
        let headWidth = CGFloat(AnnotationRenderSpec.headWidth(lineWidth: style.lineWidth))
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

        color.setStroke()
        color.setFill()

        let (left, right) = headPoints(tip: b, direction: angle)

        func strokeLine(_ p1: CGPoint, _ p2: CGPoint, width: CGFloat, dash: [CGFloat]? = nil) {
            let path = NSBezierPath()
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: p1)
            path.line(to: p2)
            if let dash { applyDash(path, dash) }
            path.stroke()
        }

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
            // 填充 + 同一条边描圆角，磨掉硬三角的尖
            let head = NSBezierPath()
            head.lineJoinStyle = .round
            head.lineCapStyle = .round
            head.move(to: b)
            head.line(to: left)
            head.line(to: right)
            head.close()
            head.fill()
            head.lineWidth = max(1, lineWidth * 0.5)
            head.stroke()

        case .hollow:
            let head = NSBezierPath()
            head.lineWidth = lineWidth
            head.lineCapStyle = .round
            head.lineJoinStyle = .round
            head.move(to: b)
            head.line(to: left)
            head.line(to: right)
            head.close()
            head.stroke()

        case .line:
            break
        }
    }

    /// NSBezierPath 的虚线接口要裸指针，包一层省得每处都写 withUnsafeBufferPointer
    private static func applyDash(_ path: NSBezierPath, _ pattern: [CGFloat]) {
        pattern.withUnsafeBufferPointer { buffer in
            path.setLineDash(buffer.baseAddress, count: buffer.count, phase: 0)
        }
    }

    private static func drawText(_ object: AnnotationObject, in rect: CGRect) {
        let text = object.text ?? ""
        guard !text.isEmpty else { return }
        if let background = object.style.textBackground {
            nsColor(background).setFill()
            rect.fill()
        }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // 视图 y 向上，局部翻成「顶边原点、y 向下」交给统一排版，和导出走同一条路径
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        TextLayoutEngine.draw(text: text,
                              style: object.style,
                              mode: object.layoutMode,
                              topLeft: .zero,
                              in: context)
        context.restoreGState()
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
