import AppKit
import CoreGraphics

/// 增量拼接画布：每接一帧只把新露出来的那条画上去，不保留全部帧。
///
/// **借鉴两处开源实现**：
/// - ScrollSnap（https://github.com/brkgng/ScrollSnap，MIT License）的 `StitchingWorker`：
///   只追加增长部分、回滚时保留已采集范围、`refresh` 重画上一段尾部、认不出时保留锚点。
/// - screen-capture-macos（https://github.com/nasadunadu/screen-capture-macos，Apache-2.0）的
///   `LongCaptureSession.append` + `ScrollStitcher.render(segments:)`：
///   **输出不存成一整张大图，而是存成一串小条带，需要时才拼**。
///
/// 第二点是要害：早先每接一帧都重建整张画布（O(n²)），2200 宽的帧拼到十几屏就会明显卡。
/// 现在追加是 O(1)（只切一条、拷一条），整图只在收尾或预览缩略时按需渲染。
///
/// 条带上还留了「接缝纠错」的口子：每段记录自己用哪一段像素（`top` + `height`），
/// 在接缝处丢几行只是改两个数，不拷贝像素，所以调接缝可以实时预览。
@MainActor
final class ScrollCanvas {

    /// 一段条带：`image` 是抓到的原始切片，`top/height` 指定当前用它的哪一段
    struct Segment {
        let image: CGImage
        var top: Int
        var height: Int

        var available: Int { image.height - top }
    }

    private var segments: [Segment] = []
    private var composedCache: CGImage?

    private(set) var height = 0
    /// 有没有出现过「认不出滚动量」的帧（用于提示可能有缺块）
    private(set) var hasUnmatchedFrame = false

    private var previous: CGImage?
    private var position = 0
    private var lastAppendHeight = 0
    /// 已从每帧底部裁掉的固定条带（像素）。固定底栏/悬浮条只该出现一次，不该每屏重复
    private(set) var footerTrim = 0
    /// 每帧顶部不动的条带（像素）。只用于「估算偏移时先把它切掉」，否则半屏大的表头会把偏移带偏。
    /// 画布顶部**不裁**：顶栏在长图最上方留一次，是用户当时看到的真实样子；裁掉会连带丢一行内容。
    private(set) var leadingTrim = 0
    /// 静态边带只量一次：固定栏特征在一次会话里基本不变，不必每帧都算
    private var bandAttempts = 0
    /// 画布底部那条固定栏是否已经裁掉（只能裁一次，否则会一路往上啃内容）
    private var footerSettled = false
    /// 上一次的「内容区」帧：估算是拿它和当前帧的内容区比的
    private var previousContent: CGImage?
    private var scale: CGFloat = 2

    /// 拼好的整图。第一次访问时才真正合成，之后缓存到下一次改动
    var image: CGImage? {
        if let composedCache { return composedCache }
        let rendered = render(range: 0..<height)
        composedCache = rendered
        return rendered
    }

    func start(with frame: CGImage, scale: CGFloat) {
        let first = Self.detached(frame) ?? frame
        segments = [Segment(image: first, top: 0, height: first.height)]
        composedCache = nil
        previous = frame
        height = first.height
        position = 0
        lastAppendHeight = 0
        footerTrim = 0
        leadingTrim = 0
        bandAttempts = 0
        footerSettled = false
        previousContent = nil
        hasUnmatchedFrame = false
        self.scale = max(1, scale)
    }

    /// 接一帧；返回是否真的长高了
    @discardableResult
    func add(_ frame: CGImage) -> Bool {
        guard !segments.isEmpty, let anchor = previous else {
            start(with: frame, scale: scale)
            return true
        }
        // 静态边带：先量再估。顺序反过来会死锁——半屏大的固定表头会把偏移直接拽成 0（甚至判不出置信），
        // 于是永远走不到「量边带」这一步。没有边带时最多试 3 帧（约 0.2 秒）就停止测量。
        if leadingTrim == 0, footerTrim == 0, bandAttempts < 3 {
            bandAttempts += 1
            let insets = ScrollEdgeBands.insets(previous: anchor, next: frame)
            if insets.trailing >= 8, insets.trailing < frame.height / 3 {
                footerTrim = insets.trailing
            }
            if insets.leading >= 8, insets.leading < frame.height / 3 {
                leadingTrim = insets.leading
            }
            if leadingTrim > 0 || footerTrim > 0 {
                Log.capture.info("scroll static bands: leading=\(self.leadingTrim, privacy: .public) trailing=\(self.footerTrim, privacy: .public)")
            }
        }

        // 有固定栏就先切掉再估偏移：不切的话表头那些「每帧都一样」的行会把偏移往 0 拉
        var estimate = ScrollOffsetEstimator.estimate(current: cropContent(frame),
                                                      previous: previousContent ?? cropContent(anchor))
            .flatMap { $0.isConfident ? $0 : nil }
        // 顶栏如果量错了（把内容当成固定栏切掉），裁剪后的区域永远对不上。
        // 这时退回整幅重估一次，并且丢掉这个顶栏结论——否则后面每一帧都会死在同一个坑里。
        if estimate == nil, leadingTrim > 0 {
            Log.capture.info("scroll leading band rejected: retry on full frame")
            leadingTrim = 0
            previousContent = nil
            estimate = ScrollOffsetEstimator.estimate(current: frame, previous: anchor)
                .flatMap { $0.isConfident ? $0 : nil }
        }
        guard let estimate else {
            hasUnmatchedFrame = true
            return false        // 锚点不动，等下一帧追上来
        }
        previousContent = cropContent(frame)

        // 固定底栏已经拼进去的那条尾巴要裁掉，否则长图里会留一条半截的栏
        if footerTrim > 0, !footerSettled {
            if trimTail(rows: footerTrim) {
                footerSettled = true
            }
        }

        // 可见高度：底栏不参与（每屏都一样），顶栏算在内（它在长图最上方本来就只有一份，之后不会再追加）
        let visibleHeight = frame.height - footerTrim
        let nextPosition = position + estimate.offset
        let growth = nextPosition + visibleHeight - height
        // 上次追加的尾巴在视口上半部分时，允许重画（异步内容可能刚画好）
        let refresh = growth >= 0 && lastAppendHeight + growth <= visibleHeight / 2 ? lastAppendHeight : 0

        if growth > 0 || refresh > 0 {
            guard appendSegment(from: frame, growth: growth, replacing: refresh) else {
                hasUnmatchedFrame = true
                return false
            }
        }
        position = nextPosition
        lastAppendHeight = max(0, growth)
        previous = frame
        hasUnmatchedFrame = false
        return growth > 0
    }

    // MARK: - 接缝纠错

    /// 各条接缝在上边的累计高度（不含 0 与总高）
    var seamPositions: [(index: Int, y: Int)] {
        var result: [(Int, Int)] = []
        var cursor = 0
        for (index, segment) in segments.enumerated() where index < segments.count - 1 {
            cursor += segment.height
            result.append((index, cursor))
        }
        return result
    }

    /// 在接缝 `index` 处丢/还回若干行：正数 = 丢掉（下边内容上移），负数 = 还回来。
    /// 只改两段各自的取值范围，不动像素，所以能实时预览。
    @discardableResult
    func adjustSeam(_ index: Int, drop delta: Int) -> Bool {
        guard segments.indices.contains(index), segments.indices.contains(index + 1), delta != 0 else { return false }
        let lower = segments[index + 1]
        let newTop = lower.top + delta
        let newHeight = lower.height - delta
        guard newTop >= 0, newHeight > 0, newTop + newHeight <= lower.image.height else { return false }
        segments[index + 1].top = newTop
        segments[index + 1].height = newHeight
        height -= delta
        composedCache = nil
        return true
    }

    /// 某条接缝当前丢了多少行
    func droppedRows(at index: Int) -> Int {
        guard segments.indices.contains(index + 1) else { return 0 }
        return segments[index + 1].top
    }

    /// 接缝附近的一条横带（1:1 像素），给放大预览用；`panX` 是从左边裁掉的列数
    func band(around y: Int, rows: Int, width: Int, panX: Int) -> CGImage? {
        let half = max(1, rows / 2)
        let start = max(0, y - half)
        let end = min(height, start + rows)
        guard end > start else { return nil }
        return render(range: start..<end, crop: CGRect(x: panX, y: 0, width: width, height: end - start))
    }

    /// 预览缩略：把条带按比例画进一张小图。比「先拼整图再缩」省得多，用于滚动中的实时预览
    func thumbnail(width targetWidth: Int) -> CGImage? {
        guard let first = segments.first, first.image.width > 0, height > 0 else { return nil }
        let scale = Double(targetWidth) / Double(first.image.width)
        let total = max(1, Int((Double(height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: total,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var drawn = 0
        for segment in segments {
            let segmentHeight = max(1, Int((Double(segment.height) * scale).rounded()))
            let y = total - drawn - segmentHeight
            let slice = segment.image.cropping(to: CGRect(x: 0, y: segment.top, width: segment.image.width, height: segment.height))
            if let slice {
                context.draw(slice, in: CGRect(x: 0, y: y, width: targetWidth, height: segmentHeight))
            }
            drawn += segmentHeight
            if drawn >= total { break }
        }
        return context.makeImage()
    }

    // MARK: - 条带

    /// 从这一帧切出「新露出来的那条」接上去；`replacing` 是允许重画的上次尾巴
    private func appendSegment(from frame: CGImage, growth: Int, replacing: Int) -> Bool {
        guard frame.width == segments.first?.image.width else { return false }
        let stripHeight = growth + replacing
        // 追加的永远是最下面「内容区」的条带：底部固定栏那几行不参与
        let stripBottom = frame.height - footerTrim
        guard stripHeight > 0, stripHeight <= stripBottom,
              let strip = frame.cropping(to: CGRect(x: 0, y: stripBottom - stripHeight,
                                                    width: frame.width, height: stripHeight)),
              let copied = Self.detached(strip) else { return false }
        if replacing > 0, !trimTail(rows: replacing) { return false }
        segments.append(Segment(image: copied, top: 0, height: copied.height))
        height += growth
        composedCache = nil
        return true
    }

    /// 从尾部裁掉 n 行（固定条带 / 重画尾巴）；裁不动就返回 false
    @discardableResult
    private func trimTail(rows: Int) -> Bool {
        guard rows > 0, rows < height else { return false }
        var remaining = rows
        while remaining > 0, let last = segments.last {
            if remaining >= last.height, segments.count > 1 {
                segments.removeLast()
                height -= last.height
                remaining -= last.height
                continue
            }
            let keep = last.height - remaining
            guard keep > 0 else { return false }
            segments[segments.count - 1].height = keep
            height -= remaining
            remaining = 0
        }
        composedCache = nil
        return remaining == 0
    }

    /// 切出「内容区」：去掉顶部固定栏和底部固定栏，只留真正随滚动变化的部分
    private func cropContent(_ image: CGImage) -> CGImage {
        let top = leadingTrim
        let height = image.height - leadingTrim - footerTrim
        guard top > 0 || footerTrim > 0, height > 16, height <= image.height else { return image }
        return image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) ?? image
    }

    // MARK: - 合成

    /// 把 `range` 这一段按条带拼出来（借鉴 screen-capture-macos 的 `ScrollStitcher.render(segments:)`）
    private func render(range: Range<Int>, crop: CGRect? = nil) -> CGImage? {
        guard let first = segments.first else { return nil }
        let width = first.image.width
        let outputHeight = range.count
        guard outputHeight > 0,
              let context = CGContext(data: nil, width: width, height: outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        var cursor = 0                       // 这一段在整图里的顶部位置
        var consumed = 0                     // 已经画进输出的行数
        for segment in segments {
            let segmentStart = cursor
            let segmentEnd = cursor + segment.height
            cursor = segmentEnd
            guard segmentEnd > range.lowerBound, segmentStart < range.upperBound else { continue }
            let from = max(segmentStart, range.lowerBound) - segmentStart
            let to = min(segmentEnd, range.upperBound) - segmentStart
            guard to > from,
                  let slice = segment.image.cropping(to: CGRect(x: 0, y: segment.top + from,
                                                                width: width, height: to - from)) else { continue }
            // CGContext 的 y 向上：第一段在最上面
            let y = outputHeight - consumed - (to - from)
            context.draw(slice, in: CGRect(x: 0, y: y, width: width, height: to - from))
            consumed += to - from
        }
        guard let rendered = context.makeImage() else { return nil }
        guard let crop else { return rendered }
        return rendered.cropping(to: crop)
    }

    /// 拷一份独立位图：抓屏得到的 CGImage 底下是复用缓冲，直接留着会在后面被覆盖
    private static func detached(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
