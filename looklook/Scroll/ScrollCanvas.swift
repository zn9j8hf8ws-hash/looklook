import AppKit
import CoreGraphics
import ImageIO

/// 增量拼接画布：每接一帧只把新露出来的那条画上去，不保留全部帧。
///
/// **借鉴三处开源实现**：
/// - ScrollSnap（https://github.com/brkgng/ScrollSnap，MIT License）的 `StitchingWorker`：
///   只追加增长部分、回滚时保留已采集范围、`refresh` 重画上一段尾部、认不出时保留锚点。
/// - screen-capture-macos（https://github.com/nasadunadu/screen-capture-macos，Apache-2.0）的
///   `LongCaptureSession.append` + `ScrollStitcher.render(segments:)`：
///   **输出不存成一整张大图，而是存成一串小条带，需要时才拼**。
/// - 同一项目的 `trimOutputTail`：超出上限时从尾部裁，而不是整张重建。
///
/// 第二点是要害：早先每接一帧都重建整张画布（O(n²)），2200 宽的帧拼到十几屏就会明显卡。
/// 现在追加是 O(1)（只切一条、拷一条），整图只在收尾或预览缩略时按需渲染。
///
/// 条带上留了「接缝纠错」的口子：每段记录自己用哪一段像素（`top` + `height`），
/// 在接缝处丢几行只是改两个数，不拷贝像素，所以调接缝可以实时预览。
///
/// 再往上是「超长流式」：条带总字节超过预算时，把最早的条带编码成 PNG 落到临时目录、
/// 释放位图，需要渲染时再按需读回。这样拼到十万像素也不会把内存吃穿，
/// 收尾时按段直接渲染写盘，全程不产生一张整图。
@MainActor
final class ScrollCanvas {

    /// 一段条带：`top/height` 指定当前用它的哪一段；`image` 可能已经被落到磁盘（`file`）
    struct Segment {
        var image: CGImage?
        var preview: CGImage?       // 96 宽的缩略，落盘后预览靠它，避免每次读回原图
        var file: URL?
        let width: Int
        var top: Int
        var height: Int
        var pixelHeight: Int        // 条带原始高度（`image` 释放后仍要知道上限）

        var available: Int { pixelHeight - top }
    }

    private var segments: [Segment] = []
    private var composedCache: CGImage?

    private(set) var height = 0
    /// 有没有出现过「认不出滚动量」的帧（用于提示可能有缺块）
    private(set) var hasUnmatchedFrame = false
    /// 上一帧认可的偏移，用于周期性内容下的运动连续性判断
    private var lastOffset: Int?
    /// 被重复段门禁拒掉的原始帧（最多留 4 张，方便事后分析；不参与拼接）
    /// 重复段门禁开关，见 ScrollRepeatGate 里的实测数据
    static var repeatGateEnabled = false

    /// 位移验证器开关。关掉就退回原来的打分式估算
    static var verifierEnabled = true

    /// 滚轮先验：只在验证器出现多个同样成立的位移时用来裁决，不参与其它判断
    private var prior = ScrollMotionPrior()

    /// 采到的滚轮增量（点）。缩放倍率由采集自己给出，这里只记点，换屏/换分辨率不用改调用方
    func ingestWheel(points: Double, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        prior.ingest(points: points, at: time)
    }

    private(set) var rejectedFrames: [CGImage] = []
    /// 每次拒绝的原因摘要：候选位移、追加高度、当前拼接位置
    private(set) var rejectedReasons: [String] = []

    private var previous: CGImage?
    private(set) var position = 0
    private var lastAppendHeight = 0
    /// 已从每帧底部裁掉的固定条带（像素）。固定底栏/悬浮条只该出现一次，不该每屏重复
    private(set) var footerTrim = 0
    /// 每帧顶部不动的条带（像素）。只用于「估算偏移时先把它切掉」，否则半屏大的表头会把偏移带偏。
    /// 画布顶部**不裁**：顶栏在长图最上方留一次，是用户当时看到的真实样子；裁掉会连带丢一行内容。
    private(set) var leadingTrim = 0
    /// 左右固定侧栏（像素宽）：侧栏只该在最上面那一屏出现一次，往下不能每帧重复贴一遍。
    /// 贴新条带时把这两条列带抹成旁边内容/底色的延续。
    private(set) var leftFixedColumns = 0
    private(set) var rightFixedColumns = 0
    /// 静态边带只量一次：固定栏特征在一次会话里基本不变，不必每帧都算
    private var bandAttempts = 0
    private var frameIndex = 0
    /// 画布底部那条固定栏是否已经裁掉（只能裁一次，否则会一路往上啃内容）
    private var footerSettled = false
    /// 上一次的「内容区」帧：估算是拿它和当前帧的内容区比的
    private var previousContent: CGImage?
    private var scale: CGFloat = 2

    // MARK: - 落盘

    /// 内存里最多留多少条带字节（≈512MB）。超过就把最早的段落盘，只留下最近的几段
    private let memoryBudget: Int
    private(set) var memoryBytes = 0
    private(set) var spilledBytes = 0
    private var spillDirectory: URL?
    private var spillCounter = 0
    /// 按需读回的最近几段（避免一帧里反复读同一段）
    private var loaded: [Int: CGImage] = [:]
    private let loadedLimit = 3

    init(memoryBudget: Int = 512 * 1024 * 1024) {
        self.memoryBudget = max(0, memoryBudget)
    }

    deinit {
        if let spillDirectory {
            try? FileManager.default.removeItem(at: spillDirectory)
        }
    }

    /// 拼好的整图。第一次访问时才真正合成，之后缓存到下一次改动。
    /// 超长（几万像素）时不要用它——用 `render(range:)` 分段取。
    var image: CGImage? {
        if let composedCache { return composedCache }
        let rendered = render(range: 0..<height)
        composedCache = rendered
        return rendered
    }

    func start(with frame: CGImage, scale: CGFloat) {
        let first = Self.detached(frame) ?? frame
        segments = [Self.segment(image: first)]
        composedCache = nil
        previous = frame
        height = first.height
        position = 0
        lastAppendHeight = 0
        footerTrim = 0
        leadingTrim = 0
        leftFixedColumns = 0
        rightFixedColumns = 0
        bandAttempts = 0
        footerSettled = false
        previousContent = nil
        lastOffset = nil
        hasUnmatchedFrame = false
        prior.reset()
        self.scale = max(1, scale)
        memoryBytes = Self.byteCount(first)
        spilledBytes = 0
        loaded.removeAll()
    }

    /// 接一帧；返回是否真的长高了
    @discardableResult
    func add(_ frame: CGImage) -> Bool {
        guard !segments.isEmpty, let anchor = previous else {
            start(with: frame, scale: scale)
            return true
        }
        dumpIfRequested(frame)
        // 页面到底还在滚（惯性、触控板回弹）：前后两帧基本一模一样，再贴就是复制最后一段。
        // 实测就是这么坏的——底栏和它的上方留白被一遍遍拼进长图。
        if let diff = Self.meanLumaDiff(anchor, frame), diff < 0.8 {
            return true
        }
        // 静态边带：先量再估。顺序反过来会死锁——半屏大的固定表头会把偏移直接拽成 0（甚至判不出置信），
        // 于是永远走不到「量边带」这一步。没有边带时最多试 12 帧（约 0.8 秒）就停止测量：
        // 只试 3 帧时，恰好压着底栏的临时浮层（悬停提示、工具条）会让整条底栏量不出来。
        if leadingTrim == 0, footerTrim == 0, bandAttempts < 12 {
            bandAttempts += 1
            let insets = ScrollEdgeBands.insets(previous: anchor, next: frame)
            if insets.trailing >= 8, insets.trailing < frame.height / 3 {
                footerTrim = insets.trailing
            }
            if insets.leading >= 8, insets.leading < frame.height / 3 {
                leadingTrim = insets.leading
            }
            let columns = ScrollEdgeBands.columnInsets(previous: anchor, next: frame)
            if columns.leading >= 40, columns.leading < frame.width / 3 {
                leftFixedColumns = columns.leading
            }
            if columns.trailing >= 40, columns.trailing < frame.width / 3 {
                rightFixedColumns = columns.trailing
            }
            if leadingTrim > 0 || footerTrim > 0 || leftFixedColumns > 0 || rightFixedColumns > 0 {
                Log.capture.info("scroll static bands: leading=\(self.leadingTrim, privacy: .public) trailing=\(self.footerTrim, privacy: .public) left=\(self.leftFixedColumns, privacy: .public) right=\(self.rightFixedColumns, privacy: .public)")
            }
        }

        // 第一步：整重叠区逐行验证。它给的是"位移的定义"而不是相似度，
        // 唯一解直接采信；多个解同样成立（周期性页面）才请滚轮先验裁决；
        // 两者都定不下来就拒判这一帧——锚点不动，下一帧位移更大、重叠内容更多时再判。
        var estimate: ScrollOffsetEstimator.Estimate?
        if Self.verifierEnabled {
            let expected = prior.expectedPixels(scale: scale, at: ProcessInfo.processInfo.systemUptime)
            // 固定侧栏那几列每帧都一样，留在逐行验证里就是天然的「反证」——
            // 23% 的列永远对不上，行匹配率被拖到阈值以下，整帧被拒。验证与估偏移都只在内容区做，
            // 拼图仍然用整幅宽（侧栏只保留首屏那一次）。
            switch ScrollOffsetVerifier.resolve(current: Self.dropColumns(frame, left: leftFixedColumns, right: rightFixedColumns),
                                                previous: Self.dropColumns(anchor, left: leftFixedColumns, right: rightFixedColumns),
                                                expected: expected,
                                                headerRows: leadingTrim, footerRows: footerTrim,
                                                maxOffset: frame.height - 24) {
            case .verified(let offset):
                estimate = ScrollOffsetEstimator.Estimate(offset: offset, confidence: 1, ambiguous: false)
                Log.capture.info("scroll verifier accepted offset=\(offset, privacy: .public) expected=\(expected ?? -1, privacy: .public)")
                prior.reset()
            case .ambiguous:
                Log.capture.info("scroll verifier ambiguous: expected=\(expected ?? -1, privacy: .public) pos=\(self.position, privacy: .public)")
                hasUnmatchedFrame = true
                return false
            case .none:
                break
            }
        }

        // 有固定栏就先切掉再估偏移：不切的话表头那些「每帧都一样」的行会把偏移往 0 拉
        if estimate == nil {
            estimate = ScrollOffsetEstimator.estimate(current: Self.dropColumns(cropContent(frame), left: leftFixedColumns, right: rightFixedColumns),
                                                      previous: previousContent ?? Self.dropColumns(cropContent(anchor), left: leftFixedColumns, right: rightFixedColumns),
                                                      expectedOffset: lastOffset)
                .flatMap { $0.isConfident ? $0 : nil }
        }
        // 顶栏如果量错了（把内容当成固定栏切掉），裁剪后的区域永远对不上。
        // 这时退回整幅重估一次，并且丢掉这个顶栏结论——否则后面每一帧都会死在同一个坑里。
        if estimate == nil, leadingTrim > 0 {
            Log.capture.info("scroll leading band rejected: retry on full frame")
            leadingTrim = 0
            previousContent = nil
            estimate = ScrollOffsetEstimator.estimate(current: frame, previous: anchor, expectedOffset: lastOffset)
                .flatMap { $0.isConfident ? $0 : nil }
        }
        guard let estimate else {
            Log.scroll.info("frame rejected size=\(frame.width, privacy: .public)x\(frame.height, privacy: .public) trims=\(self.leadingTrim, privacy: .public)/\(self.footerTrim, privacy: .public)")
            hasUnmatchedFrame = true
            return false        // 锚点不动，等下一帧追上来
        }
        Log.scroll.info("offset=\(estimate.offset, privacy: .public) conf=\(estimate.confidence, privacy: .public) pos=\(self.position, privacy: .public) height=\(self.height, privacy: .public) trims=\(self.leadingTrim, privacy: .public)/\(self.footerTrim, privacy: .public)")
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
        // 重画尾巴已停用（2026-12-06）。
        // 它本来想解决"图片懒加载晚了，尾巴上是占位图"，但判定"这一帧没滚动"只能靠估算器，
        // 估算器说 0、实际挪了几十像素时，它会把尾巴换成下一段内容，等后续帧再接上时同一段就出现两次
        // （知乎 105 帧回放里，40 px 的行动条重复就是这么来的）。
        // 代价是占位图不会被补画；比"整段重复"可接受。要恢复必须先有独立证据证明帧内容真的没动。
        let refresh = 0

        // 重复段门禁：追加之前先查这条新内容是不是尾部已经有。
        // 默认关闭：实测等距卡片页里「新内容」同样拿到 0.818，任何阈值都会把正常滚动拦掉，
        // 取舍待定，先只保留实现和记录。
        if Self.repeatGateEnabled, growth > 0, duplicateOfTail(frame: frame, growth: growth) {
            rejectedFrames.append(frame)
            if rejectedFrames.count > 4 { rejectedFrames.removeFirst() }
            rejectedReasons.append("duplicate strip offset=\(estimate.offset) growth=\(growth) pos=\(position)")
            if rejectedReasons.count > 16 { rejectedReasons.removeFirst() }
            Log.scroll.info("repeat gate rejected: offset=\(estimate.offset, privacy: .public) growth=\(growth, privacy: .public) pos=\(self.position, privacy: .public)")
            hasUnmatchedFrame = true
            return false
        }

        if growth > 0 || refresh > 0 {
            guard appendSegment(from: frame, growth: growth, replacing: refresh) else {
                hasUnmatchedFrame = true
                return false
            }
        }
        position = nextPosition
        lastOffset = estimate.offset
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
        guard newTop >= 0, newHeight > 0, newTop + newHeight <= lower.pixelHeight else { return false }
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

    /// 预览缩略：每段都留着一张 96 宽的缩略图，拼小图时不再读原始条带（落盘的段也很快）
    func thumbnail(width targetWidth: Int) -> CGImage? {
        guard let first = segments.first, height > 0, first.width > 0 else { return nil }
        let scale = Double(targetWidth) / Double(first.width)
        let total = max(1, Int((Double(height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: total,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var drawn = 0
        for segment in segments {
            let segmentHeight = max(1, Int((Double(segment.height) * scale).rounded()))
            let y = total - drawn - segmentHeight
            if let preview = segment.preview ?? segment.image.flatMap(Self.preview(of:)) {
                // 缩略图里这一段的可见部分（按原始比例换算）
                let ratio = Double(preview.height) / Double(max(1, segment.pixelHeight))
                let top = Int((Double(segment.top) * ratio).rounded())
                let rows = max(1, Int((Double(segment.height) * ratio).rounded()))
                if let slice = preview.cropping(to: CGRect(x: 0, y: min(top, preview.height - 1),
                                                           width: preview.width,
                                                           height: min(rows, preview.height - min(top, preview.height - 1)))) {
                    context.draw(slice, in: CGRect(x: 0, y: y, width: targetWidth, height: segmentHeight))
                }
            }
            drawn += segmentHeight
            if drawn >= total { break }
        }
        return context.makeImage()
    }

    // MARK: - 重复段门禁

    /// 把即将追加的条带（底部 `growth` 行）和已经拼好的尾部逐行比一遍。
    /// 尾部取最近几段的缩略图；命中区域必须离接缝至少一个条带距离，避免把正常重叠当成重复。
    private func duplicateOfTail(frame: CGImage, growth: Int) -> Bool {
        let stripBottom = frame.height - footerTrim
        guard growth > 0, growth < stripBottom,
              let stripImage = frame.cropping(to: CGRect(x: 0, y: stripBottom - growth,
                                                         width: frame.width, height: growth)),
              let strip = ScrollRepeatGate.slice(of: stripImage),
              let tail = tailSlice() else { return false }
        let verdict = ScrollRepeatGate.check(strip: strip, tail: tail, minimumGap: strip.rows)
        guard verdict.duplicated else { return false }
        Log.scroll.info("repeat gate hit: score=\(verdict.score, privacy: .public) tailStart=\(verdict.tailStart, privacy: .public) rows=\(verdict.rows, privacy: .public)")
        return true
    }

    /// 最近几段拼成一条 96 宽的灰度切片
    private func tailSlice() -> ScrollRepeatGate.Slice? {
        let recent: [(CGImage, Int)] = segments.suffix(6).compactMap { segment -> (CGImage, Int)? in
            guard let preview = segment.preview ?? segment.image.flatMap(Self.preview(of:)) else { return nil }
            return (preview, segment.height)
        }
        guard !recent.isEmpty else { return nil }
        let width = Self.previewWidth
        let rows = recent.reduce(0) { $0 + max(1, $1.1) }
        guard rows > 8 else { return nil }
        guard let context = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .low
        var drawn = 0
        for (preview, _) in recent.reversed() {
            let h = max(1, Int((Double(preview.height) * Double(width) / Double(preview.width)).rounded()))
            context.draw(preview, in: CGRect(x: 0, y: rows - drawn - h, width: width, height: h))
            drawn += h
            if drawn >= rows { break }
        }
        guard let data = context.data else { return nil }
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * rows))
        return ScrollRepeatGate.Slice(bytes: bytes, rows: rows, width: width)
    }

    // MARK: - 条带

    private static var previewWidth: Int { 96 }

    private static func segment(image: CGImage) -> Segment {
        Segment(image: image, preview: preview(of: image), file: nil, width: image.width, top: 0,
                height: image.height, pixelHeight: image.height)
    }

    private static func preview(of image: CGImage) -> CGImage? {
        let targetWidth = 96
        guard image.width > targetWidth, image.height > 0 else { return image }
        let height = max(1, Int((Double(image.height) * Double(targetWidth) / Double(image.width)).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: height))
        return context.makeImage() ?? image
    }

    /// 从这一帧切出「新露出来的那条」接上去；`replacing` 是允许重画的上次尾巴
    private func appendSegment(from frame: CGImage, growth: Int, replacing: Int) -> Bool {
        guard frame.width == (segments.first?.width ?? frame.width) else { return false }
        let stripHeight = growth + replacing
        // 追加的永远是最下面「内容区」的条带：底部固定栏那几行不参与
        let stripBottom = frame.height - footerTrim
        guard stripHeight > 0, stripHeight <= stripBottom,
              let strip = frame.cropping(to: CGRect(x: 0, y: stripBottom - stripHeight,
                                                    width: frame.width, height: stripHeight)),
              let raw = Self.detached(strip) else { return false }
        let copied = Self.maskFixedColumns(raw, left: leftFixedColumns, right: rightFixedColumns) ?? raw
        if replacing > 0, !trimTail(rows: replacing) { return false }
        segments.append(Self.segment(image: copied))
        memoryBytes += Self.byteCount(copied)
        // 账目按"实际贴进去的行数"加：前面已裁掉 replacing 行，条带把 growth+replacing 行都贴了回来。
        // 只加 growth 会每帧少算 replacing 行（实测重画尾巴时少 40 px，拼图里就多出一条重复带）。
        height += stripHeight
        composedCache = nil
        spillIfNeeded()
        return true
    }

    /// 调试用：`LOOKLOOK_SCROLL_DUMP=<目录>` 启动时把每一帧落盘，出问题可以离线回放。
    private func dumpIfRequested(_ frame: CGImage) {
        guard let dir = ProcessInfo.processInfo.environment["LOOKLOOK_SCROLL_DUMP"], !dir.isEmpty else { return }
        frameIndex += 1
        let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "frame-%03d.png", frameIndex))
        let rep = NSBitmapImageRep(cgImage: frame)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? data.write(to: url)
    }

    /// 两帧缩到 64×64 灰度后的平均亮度差；用来判「这一帧其实没动」
    private static func meanLumaDiff(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height else { return nil }
        let side = 64
        let space = CGColorSpaceCreateDeviceGray()
        func sample(_ image: CGImage) -> [UInt8]? {
            var data = [UInt8](repeating: 0, count: side * side)
            let ok = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                              bitsPerComponent: 8, bytesPerRow: side, space: space,
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.interpolationQuality = .low
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            return ok ? data : nil
        }
        guard let left = sample(a), let right = sample(b) else { return nil }
        var sum = 0
        for index in 0..<(side * side) {
            sum += abs(Int(left[index]) - Int(right[index]))
        }
        return Double(sum) / Double(side * side)
    }

    /// 只保留内容区宽度（去掉左右固定侧栏的列带）。用于验证与估偏移，不用于落图。
    private static func dropColumns(_ image: CGImage, left: Int, right: Int) -> CGImage {
        guard left + right > 0, image.width > left + right + 24 else { return image }
        let rect = CGRect(x: left, y: 0, width: image.width - left - right, height: image.height)
        return image.cropping(to: rect) ?? image
    }

    /// 把左右固定侧栏的列带抹掉：侧栏在最上面那一屏已经出现过一次，往下再贴原样就是重复的图标/文字。
    ///
    /// 填充色取"内容区整片的主导色"，只算一次、整条列带共用。逐行取色（哪怕取众数）都不行：
    /// 一行字正好压在列带边上时，24 列窗口里笔画比底色多，取出来就是一条一条的深色横杠。
    /// 用整片主导色相当于把侧栏抹成页面底色，白底页面看不出接缝，也不会造出新内容。
    static func maskFixedColumns(_ image: CGImage, left: Int, right: Int) -> CGImage? {
        guard left > 0 || right > 0, image.width > left + right + 1 else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        guard rep.samplesPerPixel >= 4, rep.bitsPerPixel >= 32,
              let data = rep.bitmapData else { return nil }
        let width = rep.pixelsWide, height = rep.pixelsHigh
        let rowBytes = rep.bytesPerRow
        let pixelBytes = rep.bitsPerPixel / 8
        guard let fill = dominantColor(data, width: width, height: height, rowBytes: rowBytes,
                                       pixelBytes: pixelBytes, left: left, right: right) else { return nil }

        for y in 0..<height {
            let row = data.advanced(by: y * rowBytes)
            if left > 0, left < width {
                for x in 0..<left {
                    memcpy(row.advanced(by: x * pixelBytes), fill, pixelBytes)
                }
            }
            if right > 0, right < width - left {
                for x in (width - right)..<width {
                    memcpy(row.advanced(by: x * pixelBytes), fill, pixelBytes)
                }
            }
        }
        return rep.cgImage
    }

    /// 内容区（去掉两侧列带）里出现最多的颜色；按 5 位量化统计，避免抗锯齿把直方图摊平
    private static func dominantColor(_ data: UnsafeMutablePointer<UInt8>,
                                      width: Int, height: Int, rowBytes: Int,
                                      pixelBytes: Int, left: Int, right: Int) -> [UInt8]? {
        let startX = max(0, left), endX = width - max(0, right)
        guard endX > startX else { return nil }
        var buckets: [Int: (count: Int, samples: [(UInt32, UInt8, UInt8, UInt8)])] = [:]
        var best: (key: Int, count: Int) = (0, 0)

        var y = 0
        while y < height {
            let row = data.advanced(by: y * rowBytes)
            var x = startX
            while x < endX {
                let offset = x * pixelBytes
                let r = row[offset], g = row[offset + 1], b = row[offset + 2]
                let key = (Int(r) >> 3) << 10 | (Int(g) >> 3) << 5 | (Int(b) >> 3)
                var bucket = buckets[key] ?? (0, [])
                bucket.count += 1
                if bucket.samples.count < 8 { bucket.samples.append((UInt32(offset), r, g, b)) }
                buckets[key] = bucket
                if bucket.count > best.count { best = (key, bucket.count) }
                x += 6
            }
            y += 12
        }
        guard best.count > 0, let bucket = buckets[best.key] else { return nil }
        let average = bucket.samples.reduce((0, 0, 0)) { (($0.0 + Int($1.1)), ($0.1 + Int($1.2)), ($0.2 + Int($1.3))) }
        let n = max(1, bucket.samples.count)
        return [UInt8(average.0 / n), UInt8(average.1 / n), UInt8(average.2 / n), 255]
    }

    /// 从尾部裁掉 n 行（固定条带 / 重画尾巴）；裁不动就返回 false
    @discardableResult
    private func trimTail(rows: Int) -> Bool {
        guard rows > 0, rows < height else { return false }
        var remaining = rows
        while remaining > 0, let last = segments.last {
            if remaining >= last.height, segments.count > 1 {
                if let image = last.image { memoryBytes -= Self.byteCount(image) }
                segments.removeLast()
                height -= last.height
                remaining -= last.height
                releaseFiles()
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

    // MARK: - 落盘 / 读回

    private func spillIfNeeded() {
        guard memoryBytes > memoryBudget else { return }
        // 最后两段要留给预览与接缝编辑，别刚拼完就读回
        for index in segments.indices where index < segments.count - 2 {
            guard memoryBytes > memoryBudget else { break }
            guard segments[index].image != nil else { continue }
            guard let file = spill(index: index) else { break }
            segments[index].file = file
            _ = file
        }
    }

    private func spill(index: Int) -> URL? {
        guard let image = segments[index].image else { return nil }
        guard let data = try? ImageEncoder.encode(image, as: .png) else { return nil }
        let directory = ensureSpillDirectory()
        let url = directory.appendingPathComponent(String(format: "seg-%03d.png", spillCounter))
        spillCounter += 1
        guard (try? data.write(to: url)) != nil else { return nil }
        segments[index].image = nil
        segments[index].file = url
        if segments[index].preview == nil { segments[index].preview = Self.preview(of: image) }
        memoryBytes -= Self.byteCount(image)
        spilledBytes += data.count
        Log.capture.info("scroll segment spilled: index=\(index, privacy: .public) bytes=\(data.count, privacy: .public) total=\(self.height, privacy: .public)")
        return url
    }

    private func ensureSpillDirectory() -> URL {
        if let spillDirectory { return spillDirectory }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("looklook-scroll-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        spillDirectory = url
        return url
    }

    /// 取某一段的位图：内存里有就用，没有就从临时文件读回（只缓存最近几段）
    private func image(at index: Int) -> CGImage? {
        if let image = segments[index].image { return image }
        if let cached = loaded[index] { return cached }
        guard let file = segments[index].file,
              let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        if loaded.count >= loadedLimit { loaded.removeValue(forKey: loaded.keys.min() ?? 0) }
        loaded[index] = image
        return image
    }

    /// 段被裁掉后，顺手删掉已经没用的临时文件
    private func releaseFiles() {
        let alive = Set(segments.compactMap { $0.file?.path })
        guard let directory = spillDirectory else { return }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where !alive.contains(directory.appendingPathComponent(name).path) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// 收尾后清掉临时文件（画布对象本身还可能被收尾条/编辑器引用）
    func discardSpills() {
        guard let directory = spillDirectory else { return }
        try? FileManager.default.removeItem(at: directory)
        spillDirectory = nil
        loaded.removeAll()
        for index in segments.indices { segments[index].file = nil }
    }

    // MARK: - 合成

    /// 把 `range` 这一段按条带拼出来；只读这一段涉及的条带，落的盘也只会读回这一段
    func render(range: Range<Int>, crop: CGRect? = nil) -> CGImage? {
        guard segments.indices.contains(0) else { return nil }
        let width = segments.first?.width ?? 0
        let outputHeight = range.count
        guard width > 0, outputHeight > 0,
              let context = CGContext(data: nil, width: width, height: outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        var cursor = 0                       // 这一段在整图里的顶部位置
        var consumed = 0                     // 已经画进输出的行数
        for (index, segment) in segments.enumerated() {
            let segmentStart = cursor
            let segmentEnd = cursor + segment.height
            cursor = segmentEnd
            guard segmentEnd > range.lowerBound, segmentStart < range.upperBound else { continue }
            let from = max(segmentStart, range.lowerBound) - segmentStart
            let to = min(segmentEnd, range.upperBound) - segmentStart
            guard to > from, let full = image(at: index),
                  let slice = full.cropping(to: CGRect(x: 0, y: segment.top + from,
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

    private static func byteCount(_ image: CGImage) -> Int {
        image.width * image.height * 4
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
