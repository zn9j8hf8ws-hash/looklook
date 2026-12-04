import AppKit

/// 标注链路的无界面自检：构造样例对象 → 渲染 → 落盘 → 采样像素核对。
/// 用于 P2 证据（L1/L2），不依赖鼠标与界面。
enum AnnotationSelfTest {

    static func run(directory: String) -> Int32 {
        let canvas = CGSize(width: 600, height: 400)
        let scale: CGFloat = 2
        let width = Int(canvas.width * scale)
        let height = Int(canvas.height * scale)

        guard let base = makeBase(width: width, height: height) else {
            print("annotate-selftest: FAIL cannot build base image")
            return 1
        }

        var rectStyle = AnnotationStyle.default(for: .rect)
        rectStyle.color = RGBAColor(red: 1, green: 0.23, blue: 0.19)
        let rectObject = AnnotationObject(tool: .rect,
                                          rect: CGRect(x: 20, y: 20, width: 200, height: 80),
                                          style: rectStyle)

        let arrowObject = AnnotationObject(tool: .arrow,
                                           rect: CGRect(x: 40, y: 200, width: 260, height: 100),
                                           points: [CGPoint(x: 40, y: 300), CGPoint(x: 300, y: 200)],
                                           style: AnnotationStyle.default(for: .arrow))

        var penPoints: [CGPoint] = []
        for step in 0...40 {
            let x = 40 + CGFloat(step) * 5
            let y = 160 + sin(CGFloat(step) / 6) * 18
            penPoints.append(CGPoint(x: x, y: y))
        }
        let penObject = AnnotationObject(tool: .pen,
                                         rect: CGRect(x: 40, y: 140, width: 200, height: 40),
                                         points: penPoints,
                                         style: AnnotationStyle.default(for: .pen))

        var mosaicStyle = AnnotationStyle.default(for: .mosaic)
        mosaicStyle.mosaicMode = .pixelate
        mosaicStyle.mosaicStrength = 0.8
        let mosaicObject = AnnotationObject(tool: .mosaic,
                                            rect: CGRect(x: 350, y: 30, width: 200, height: 120),
                                            style: mosaicStyle)

        var textStyle = AnnotationStyle.default(for: .text)
        textStyle.fontSize = 28
        textStyle.color = RGBAColor(red: 0.1, green: 0.1, blue: 0.12)
        // 矩形尺寸直接取 TextMetrics，这是编辑框/预览/导出共用的唯一测量，
        // 顺便验证「墨迹左上角 == 框左上角」，也就是输入完文字不该跳位置。
        let textSample = "looklook 标注"
        let textSize = TextLayoutEngine.measure(text: textSample, style: textStyle, mode: .autoWidth)
        let textOrigin = CGPoint(x: 330, y: 300)
        let textObject = AnnotationObject(tool: .text,
                                          rect: CGRect(origin: textOrigin, size: textSize),
                                          text: textSample,
                                          style: textStyle)

        // 撤销/重做回归
        let document = AnnotationDocument(canvasSize: canvas)
        for object in [rectObject, arrowObject, penObject, mosaicObject, textObject] {
            document.add(object)
        }
        let addedCount = document.objects.count
        _ = document.undo()
        let afterUndo = document.objects.count
        _ = document.redo()
        let afterRedo = document.objects.count
        let undoOK = addedCount == 5 && afterUndo == 4 && afterRedo == 5

        guard let rendered = AnnotationRenderer.render(base: base,
                                                       canvasSize: canvas,
                                                       objects: document.objects,
                                                       scale: scale) else {
            print("annotate-selftest: FAIL render returned nil")
            return 1
        }

        func color(_ image: CGImage, canvasX x: Int, canvasY y: Int) -> (Int, Int, Int) {
            let px = min(image.width - 1, max(0, Int(CGFloat(x) * scale)))
            let py = min(image.height - 1, max(0, Int(CGFloat(y) * scale)))
            return sample(image, x: px, y: py)
        }

        // 矩形上边框应为红色
        let rectPixel = color(rendered, canvasX: 120, canvasY: 20)
        let rectOK = rectPixel.0 > 170 && rectPixel.1 < 130

        // 箭头头部附近应被着色
        let arrowPixel = color(rendered, canvasX: 296, canvasY: 201)
        let arrowOK = arrowPixel.0 > 140 && arrowPixel.2 < 170

        // 画笔轨迹上应被着色
        let penPixel = color(rendered, canvasX: 100, canvasY: 176)
        let penOK = penPixel.0 > 150 && penPixel.1 < 130

        // 文字区域应有深色像素
        var textHits = 0
        for x in stride(from: 330, to: 570, by: 2) {
            for y in stride(from: 300, to: 350, by: 2) {
                let c = color(rendered, canvasX: x, canvasY: y)
                if c.0 < 120 && c.1 < 120 { textHits += 1 }
            }
        }
        let textOK = textHits > 100

        // 1) 墨迹必须落在框内（顶部留白是字体 ascent，不是错位）
        // 2) 把框拉高两倍再渲染一次，墨迹位置必须一模一样 —— 文字不许随框高跳动
        func inkOrigin(of object: AnnotationObject) -> (Int, Int)? {
            guard let image = AnnotationRenderer.render(base: base, canvasSize: canvas,
                                                        objects: [object], scale: scale) else { return nil }
            var minX = Int.max, minY = Int.max
            for x in stride(from: Int(textOrigin.x) - 8, to: Int(textOrigin.x + textSize.width) + 8, by: 1) {
                for y in stride(from: Int(textOrigin.y) - 12, to: Int(textOrigin.y + textSize.height) + 12, by: 1) {
                    let c = colorOf(image, canvasX: x, canvasY: y, scale: scale)
                    if c.0 < 120 && c.1 < 120 {
                        minX = min(minX, x); minY = min(minY, y)
                    }
                }
            }
            return minX == Int.max ? nil : (minX, minY)
        }
        var tallerText = textObject
        tallerText.rect.size.height = textSize.height * 2

        let ink = inkOrigin(of: textObject)
        let inkTaller = inkOrigin(of: tallerText)
        var inkAligned = false
        var inkStable = false
        if let ink, let inkTaller {
            let insetX = ink.0 - Int(textOrigin.x)
            let insetY = ink.1 - Int(textOrigin.y)
            inkAligned = insetX >= 0 && insetX <= 4 && insetY >= 0 && insetY <= 8
                && ink.0 < Int(textOrigin.x + textSize.width) + 4
                && ink.1 < Int(textOrigin.y + textSize.height)
            inkStable = ink.0 == inkTaller.0 && ink.1 == inkTaller.1
        }

        // 马赛克区域的平均色应与原图明显不同
        var mosaicDiff = 0
        var samples = 0
        for x in stride(from: 360, to: 540, by: 8) {
            for y in stride(from: 40, to: 140, by: 8) {
                let a = color(rendered, canvasX: x, canvasY: y)
                let b = color(base, canvasX: x, canvasY: y)
                samples += 1
                if abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2) > 20 { mosaicDiff += 1 }
            }
        }
        let mosaicOK = samples > 0 && Double(mosaicDiff) / Double(samples) > 0.6

        // 箭头头部变体：常规 / 空心 / 直线，三种都要画得出来
        var arrowObjects: [AnnotationObject] = []
        for (index, head) in ArrowHead.allCases.enumerated() {
            var headStyle = AnnotationStyle.default(for: .arrow)
            headStyle.arrowHead = head
            headStyle.lineWidth = 3
            let x0 = CGFloat(index) * 80 + 12
            let points = [CGPoint(x: x0, y: 45), CGPoint(x: x0 + 56, y: 45)]
            arrowObjects.append(AnnotationObject(tool: .arrow,
                                                 rect: CGRect(x: x0, y: 20, width: 56, height: 50),
                                                 points: points,
                                                 style: headStyle))
        }
        let headCanvas = CGSize(width: 480, height: 90)
        let headImage = AnnotationRenderer.render(base: nil, canvasSize: headCanvas,
                                                  objects: arrowObjects, scale: CGFloat(scale))
        var headCounts: [Int] = []
        var headAllOK = headImage != nil
        if let headImage {
            for index in 0..<ArrowHead.allCases.count {
                var hits = 0
                let startX = index * 80 + 2
                for x in startX..<(startX + 76) {
                    for y in 20..<70 {
                        let c = colorOf(headImage, canvasX: x, canvasY: y, scale: scale)
                        if c.0 > 150 && c.1 < 130 { hits += 1 }
                    }
                }
                headCounts.append(hits)
                if hits < 30 { headAllOK = false }
            }
        }

        // 预览 vs 导出：同一段文字两条路径画出来，墨迹包围盒必须一致（用户要求的验收标准）
        func inkBox(_ image: CGImage) -> (Int, Int, Int, Int)? {
            var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
            for x in 0..<image.width {
                for y in 0..<image.height {
                    let c = sample(image, x: x, y: y)
                    if c.0 < 120 && c.1 < 120 {
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                    }
                }
            }
            return minX == Int.max ? nil : (minX, minY, maxX, maxY)
        }

        var previewImage: CGImage?
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                      pixelsWide: Int(canvas.width),
                                      pixelsHigh: Int(canvas.height),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
           let graphics = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let ctx = graphics.cgContext
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: canvas))
            AnnotationPreviewDrawer.draw(textObject,
                                         in: ctx,
                                         canvasOrigin: CGPoint(x: 0, y: canvas.height),
                                         sourceImage: nil,
                                         sourceScale: 1)
            NSGraphicsContext.restoreGraphicsState()
            previewImage = rep.cgImage
        }
        let exportOneX = AnnotationRenderer.render(base: base,
                                                   canvasSize: canvas,
                                                   objects: [textObject],
                                                   scale: 1)
        var previewMatchesExport = false
        var previewBox = "none"
        if let previewImage, let exportOneX, let a = inkBox(previewImage), let b = inkBox(exportOneX) {
            previewMatchesExport = abs(a.0 - b.0) <= 1 && abs(a.1 - b.1) <= 1
                && abs(a.2 - b.2) <= 2 && abs(a.3 - b.3) <= 2
            previewBox = "\(a) vs \(b)"
        }

        let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let outputURL = directoryURL.appendingPathComponent("annotate-selftest.png")
        let writeOK: Bool
        if let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, rendered, nil)
            writeOK = CGImageDestinationFinalize(destination)
        } else {
            writeOK = false
        }

        print("annotate-selftest: render \(rendered.width)x\(rendered.height)")
        print("annotate-selftest: objects added=\(addedCount) afterUndo=\(afterUndo) afterRedo=\(afterRedo) -> \(undoOK ? "ok" : "fail")")
        print("annotate-selftest: rect pixel=\(rectPixel) -> \(rectOK ? "ok" : "fail")")
        print("annotate-selftest: arrow pixel=\(arrowPixel) -> \(arrowOK ? "ok" : "fail")")
        print("annotate-selftest: pen pixel=\(penPixel) -> \(penOK ? "ok" : "fail")")
        print("annotate-selftest: text dark pixels=\(textHits) -> \(textOK ? "ok" : "fail")")
        let inkText = ink.map { "\($0.0),\($0.1)" } ?? "none"
        print("annotate-selftest: text ink origin=\(inkText) box=\(Int(textOrigin.x)),\(Int(textOrigin.y)) -> \(inkAligned ? "ok" : "fail")")
        print("annotate-selftest: preview vs export ink \(previewBox) -> \(previewMatchesExport ? "ok" : "fail")")
        print("annotate-selftest: text ink stable when box taller -> \(inkStable ? "ok" : "fail")")
        print("annotate-selftest: mosaic changed \(mosaicDiff)/\(samples) -> \(mosaicOK ? "ok" : "fail")")
        if let headImage,
           let headDestination = CGImageDestinationCreateWithURL(
                directoryURL.appendingPathComponent("annotate-arrowheads.png") as CFURL,
                "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(headDestination, headImage, nil)
            _ = CGImageDestinationFinalize(headDestination)
        }
        print("annotate-selftest: arrowheads \(headCounts) -> \(headAllOK ? "ok" : "fail")")
        print("annotate-selftest: wrote \(outputURL.path) -> \(writeOK ? "ok" : "fail")")
        let allOK = undoOK && rectOK && arrowOK && penOK && textOK && inkAligned && inkStable
            && previewMatchesExport && mosaicOK && writeOK && headAllOK
        print("annotate-selftest: \(allOK ? "PASS" : "FAIL")")
        return allOK ? 0 : 1
    }

    // MARK: - 工具

    private static func makeBase(width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 细密条纹：马赛克是否生效可以直观看出来
        context.setFillColor(NSColor(calibratedRed: 0.55, green: 0.62, blue: 0.72, alpha: 1).cgColor)
        var index = 0
        for y in stride(from: 0, to: height, by: 4) {
            if index % 2 == 0 {
                context.fill(CGRect(x: 0, y: y, width: width, height: 2))
            }
            index += 1
        }
        return context.makeImage()
    }

    private static func colorOf(_ image: CGImage, canvasX x: Int, canvasY y: Int, scale: CGFloat) -> (Int, Int, Int) {
        let px = min(image.width - 1, max(0, Int(CGFloat(x) * scale)))
        let py = min(image.height - 1, max(0, Int(CGFloat(y) * scale)))
        return sample(image, x: px, y: py)
    }

    /// 取「从左上角数第 y 行、第 x 列」的像素：靠 1x1 上下文平移采样，避免整幅倒置出错。
    private static func sample(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int) {
        var data = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &data, width: 1, height: 1,
                                      bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return (-1, -1, -1)
        }
        context.translateBy(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }
}
