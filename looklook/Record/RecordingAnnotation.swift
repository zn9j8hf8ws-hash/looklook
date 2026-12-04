import AppKit
import CoreImage

/// 录制期标注的一条：箭头或矩形，坐标是「录制区域内部的点」，原点左上、y 向下。
struct RecordingMark: Equatable {
    enum Kind: Equatable { case arrow, rect }

    var kind: Kind
    var start: CGPoint
    var end: CGPoint
    var color: NSColor
    var lineWidth: CGFloat

    var canvasRect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// 画进任意 CGContext（按 `scale` 把点放大成像素；调用方负责把坐标系翻成 y 向下）
    func draw(in context: CGContext, scale: CGFloat) {
        context.saveGState()
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(lineWidth * scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let a = CGPoint(x: start.x * scale, y: start.y * scale)
        let b = CGPoint(x: end.x * scale, y: end.y * scale)

        switch kind {
        case .rect:
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                              width: abs(b.x - a.x), height: abs(b.y - a.y))
            context.stroke(rect)

        case .arrow:
            let tail = a
            let head = b
            context.move(to: tail)
            context.addLine(to: head)
            context.strokePath()

            let angle = atan2(head.y - tail.y, head.x - tail.x)
            let length = max(12 * scale, lineWidth * scale * 4)
            let spread: CGFloat = .pi / 7
            context.move(to: head)
            context.addLine(to: CGPoint(x: head.x - length * cos(angle - spread),
                                        y: head.y - length * sin(angle - spread)))
            context.addLine(to: CGPoint(x: head.x - length * cos(angle + spread),
                                        y: head.y - length * sin(angle + spread)))
            context.closePath()
            context.fillPath()
        }
        context.restoreGState()
    }
}

/// 已提交的标注 + 它出现的时间点（录制时间轴，秒）
struct TimedMark {
    var mark: RecordingMark
    var createdAt: TimeInterval
    /// 预渲染好的整幅位图（像素尺寸与成片一致），每帧只做一次 alpha 调整再叠上去
    var image: CIImage
}

/// 录制期的标注池：覆盖层往里塞，采集队列每帧读。
///
/// 标注在屏幕上停留 `hold` 秒，再用 `fade` 秒淡出——既看得见，又不会一直糊着画面。
final class RecordingAnnotationStore {

    private let lock = NSLock()
    private var items: [TimedMark] = []
    private(set) var outputSize: CGSize = .zero
    private var scale: CGFloat = 1

    /// 停留时长（秒）与淡出时长（秒）
    var hold: TimeInterval = 3.0
    var fade: TimeInterval = 0.5

    func attach(outputSize: CGSize, regionSize: CGSize) {
        lock.lock()
        self.outputSize = outputSize
        self.scale = regionSize.width > 0 ? outputSize.width / regionSize.width : 1
        items.removeAll()
        lock.unlock()
    }

    /// 清空（例如用户点「清空」）
    func clear() {
        lock.lock()
        items.removeAll()
        lock.unlock()
    }

    /// 叠加一条；返回是否成功（还没 attach 时直接丢弃）
    @discardableResult
    func append(_ mark: RecordingMark, at time: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard outputSize.width > 1, outputSize.height > 1,
              let image = Self.rasterize(mark, size: outputSize, scale: scale) else { return false }
        items.append(TimedMark(mark: mark, createdAt: time, image: image))
        return true
    }

    /// 当前时刻仍然看得见的标注（按出现顺序）
    func visible(at time: TimeInterval) -> [(image: CIImage, alpha: Double)] {
        lock.lock()
        defer { lock.unlock() }
        items.removeAll { time - $0.createdAt > hold + fade + 0.2 }
        return items.compactMap { item in
            let age = time - item.createdAt
            guard age >= -0.2 else { return nil }
            if age <= hold { return (item.image, 1) }
            let remaining = 1 - (age - hold) / max(fade, 0.01)
            guard remaining > 0 else { return nil }
            return (item.image, max(0, min(1, remaining)))
        }
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return items.count
    }

    /// 把一条标注渲染成和成片同尺寸的透明位图
    static func rasterize(_ mark: RecordingMark, size: CGSize, scale: CGFloat) -> CIImage? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        // 画布坐标 y 向下，位图坐标 y 向上：翻一次
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        mark.draw(in: context, scale: scale)
        guard let cgImage = context.makeImage() else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
