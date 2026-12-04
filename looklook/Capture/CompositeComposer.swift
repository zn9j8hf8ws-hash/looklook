import CoreGraphics

/// 把原图与（未来的）标注层合成一张最终图像。
/// P1 只有原图；P2 起 `annotations` 参数接收离屏渲染层，接口不变。
enum CompositeComposer {

    static func compose(selection: CGRect,
                        displays: [CapturedDisplay],
                        colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        -> CGImage? {
        guard let plan = CompositePlanner.plan(selection: selection,
                                               displays: displays.map(\.geometry)) else { return nil }

        let width = Int(plan.pixelSize.width)
        let height = Int(plan.pixelSize.height)
        guard width > 0, height > 0 else { return nil }

        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }

        context.interpolationQuality = .high
        for tile in plan.tiles {
            guard let display = displays.first(where: { $0.displayID == tile.displayID }) else { continue }
            let bounds = CGRect(x: 0, y: 0, width: display.image.width, height: display.image.height)
            let cropRect = tile.source.integral.intersection(bounds)
            guard !cropRect.isNull, cropRect.width >= 1, cropRect.height >= 1,
                  let cropped = display.image.cropping(to: cropRect) else { continue }
            context.draw(cropped, in: tile.destination)
        }

        return context.makeImage()
    }
}
