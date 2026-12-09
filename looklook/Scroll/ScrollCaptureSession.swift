import AppKit
import CoreGraphics

/// 手动长截图的采集器：按固定节拍抓选区，认得出滚动量就接上去，认不出就等下一帧。
///
/// 节拍借鉴 ScrollSnap（MIT）：50ms 一次请求，但**同一时刻只允许一帧在飞**，
/// 抓图 + 拼接都算在这帧里，处理慢时自动降频，不会堆任务、也不会漏掉快速滚动。
@MainActor
final class ScrollCaptureSession {

    /// 输出高度上限（像素）。条带会按内存预算落盘，所以这里只拦「几百屏」这种失控情况
    static let maxOutputHeight = 200_000
    /// 抓帧间隔（秒）
    static let interval: TimeInterval = 0.07

    /// 选区，Quartz 坐标（原点左上，抓图裁剪用这个）
    private let region: CGRect
    /// 同一个选区的 AppKit 坐标（原点左下，判"鼠标在不在选区里"用这个）
    private let appKitRegion: CGRect
    private let canvas = ScrollCanvas()
    private var timer: Timer?
    private var inFlight = false
    private var started = false
    private var stopped = false

    /// 已拼接高度（像素）
    var onProgress: ((Int) -> Void)?
    /// 高度到上限等提示
    var onNotice: ((String) -> Void)?
    /// 连续认不出滚动（约 0.4 秒）：滚太快或页面没动，提示用户
    var onStall: ((Bool) -> Void)?

    private var unmatchedStreak = 0

    /// 调试用：设了 LOOKLOOK_SCROLL_DUMP=<目录> 就把每帧落盘，用来离线复现判定过程
    private let dumpDirectory = ProcessInfo.processInfo.environment["LOOKLOOK_SCROLL_DUMP"].map { URL(fileURLWithPath: $0) }
    private var dumpIndex = 0

    /// 滚轮监听（长截图期间的先验来源）。全局监听需要"输入监控"授权，
    /// 拿不到权限时它只是不回调，拼接退化为纯图像判定，不会因此出错。
    /// 收到过的滚轮事件数：为 0 说明全局监听没生效（多半是"输入监控"没授权）
    private(set) var receivedScrollEvents = 0
    private var globalScrollMonitor: Any?
    private var localScrollMonitor: Any?

    /// 非精确滚轮（普通鼠标 `scrollingDeltaY` 是行数）换算成点的倍增。
    /// 触控板已实测 1 点 ≈ 1 点内容（docs/PROGRESS.md 3.15）；这一档还没实测，先取参照实现 Snapzy 的 18。
    private static let lineScrollPoints: Double = 18

    init(region: CGRect) {
        self.region = region
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? region.maxY)
        self.appKitRegion = geometry.appKitRect(fromQuartz: region)
    }

    var outputHeight: Int { canvas.height }
    /// 接缝纠错要拿到条带画布（收尾后仍可编辑）
    var scrollCanvas: ScrollCanvas { canvas }
    /// 预览缩略（按需从条带画一张小的，避免每次预览都合成整图）
    func previewThumbnail(width: Int) -> CGImage? { canvas.thumbnail(width: width) }
    /// 一屏在像素上有多高：把「已拼 N px」换算成「几屏」
    var screenPixelHeight: CGFloat { max(1, region.height * scale) }
    /// 抓到的像素 / 点 的倍率（Retina 2x）；钉图按点尺寸开窗口时要用
    private(set) var scale: CGFloat = 2
    var isRunning: Bool { timer != nil }
    var hasUnmatchedFrame: Bool { canvas.hasUnmatchedFrame }
    /// 至少接上过一帧（否则只有一屏）
    private(set) var hasScrolled = false

    func start() {
        guard !stopped else { return }
        requestFrame()
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.requestFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        installScrollMonitor()
        Log.capture.info("scroll capture started: \(Int(self.region.width))x\(Int(self.region.height))")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        removeScrollMonitor()
        stopped = true
        Log.capture.info("scroll capture stopped: height=\(self.canvas.height, privacy: .public) unmatched=\(self.canvas.hasUnmatchedFrame, privacy: .public)")
    }



    // MARK: - 滚轮先验

    private func installScrollMonitor() {
        guard globalScrollMonitor == nil else { return }
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            Task { @MainActor in self.handleScroll(event) }
        }
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { handler($0) }
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            handler(event)
            return event
        }
        Log.capture.info("scroll monitor installed: global=\(self.globalScrollMonitor != nil, privacy: .public)")
    }

    private func removeScrollMonitor() {
        if let globalScrollMonitor { NSEvent.removeMonitor(globalScrollMonitor) }
        if let localScrollMonitor { NSEvent.removeMonitor(localScrollMonitor) }
        globalScrollMonitor = nil
        localScrollMonitor = nil
    }

    /// 只吃"指针在选区内"的滚动：用户在别处滚动不该影响这段拼接
    private func handleScroll(_ event: NSEvent) {
        guard !stopped, started, appKitRegion.contains(NSEvent.mouseLocation) else { return }
        // 向下滚内容上移，取负号让"预期位移"与画布的增长方向一致（正值 = 接在下方）
        let raw = -Double(event.scrollingDeltaY)
        let points = event.hasPreciseScrollingDeltas ? raw : raw * Self.lineScrollPoints
        receivedScrollEvents += 1
        canvas.ingestWheel(points: points)
    }

    // MARK: - 采集

    private func requestFrame() {
        guard !inFlight, !stopped else { return }
        inFlight = true
        Task { @MainActor in
            defer { inFlight = false }
            guard let (frame, scale) = await Self.capture(region: region) else { return }
            consume(frame: frame, scale: scale)
        }
    }

    private func consume(frame: CGImage, scale: CGFloat) {
        // 已经点了完成/取消：在飞的那一帧直接丢掉，别让收尾等它
        guard !stopped else { return }
        dump(frame)
        if !started {
            canvas.start(with: frame, scale: scale)
            self.scale = scale
            started = true
            onProgress?(canvas.height)
            return
        }
        let before = canvas.height
        if canvas.add(frame) {
            hasScrolled = true
            unmatchedStreak = 0
            onStall?(false)
        } else if canvas.hasUnmatchedFrame {
            unmatchedStreak += 1
            if unmatchedStreak == 8 { onStall?(true) }   // 8 × 50ms ≈ 0.4 秒
        } else {
            unmatchedStreak = 0
            onStall?(false)
        }
        if canvas.height != before {
            onProgress?(canvas.height)
        }
        if canvas.height >= Self.maxOutputHeight {
            onNotice?("长图已到上限（\(Self.maxOutputHeight) px），点「完成」收尾。")
            stop()
        }
    }

    /// 帧落盘（只在调试环境变量存在时生效）
    private func dump(_ frame: CGImage) {
        guard let directory = dumpDirectory, dumpIndex < 300 else { return }
        dumpIndex += 1
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(String(format: "frame-%03d.png", dumpIndex))
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, frame, nil)
        CGImageDestinationFinalize(destination)
    }

    /// 抓整屏再裁选区；返回像素块和该屏的缩放倍率
    static func capture(region: CGRect) async -> (CGImage, CGFloat)? {
        guard let result = try? await ScreenCapturer.captureAllDisplays(includeCursor: false) else { return nil }
        return crop(region: region, from: result).map { ($0, scaleFactor(region: region, in: result)) }
    }

    static func crop(region: CGRect, from result: CaptureResult) -> CGImage? {
        let center = CGPoint(x: region.midX, y: region.midY)
        guard let display = result.displays.first(where: { $0.quartzFrame.contains(center) })
                ?? result.displays.first else { return nil }
        let scale = display.quartzFrame.width > 0 ? display.pixelSize.width / display.quartzFrame.width : 1
        let local = CGRect(x: (region.minX - display.quartzFrame.minX) * scale,
                           y: (region.minY - display.quartzFrame.minY) * scale,
                           width: region.width * scale,
                           height: region.height * scale).integral
        let bounds = CGRect(x: 0, y: 0, width: display.pixelSize.width, height: display.pixelSize.height)
        let clipped = local.intersection(bounds)
        guard clipped.width > 1, clipped.height > 1 else { return nil }
        return display.image.cropping(to: clipped)
    }

    static func scaleFactor(region: CGRect, in result: CaptureResult) -> CGFloat {
        let center = CGPoint(x: region.midX, y: region.midY)
        guard let display = result.displays.first(where: { $0.quartzFrame.contains(center) })
                ?? result.displays.first, display.quartzFrame.width > 0 else { return 2 }
        return display.pixelSize.width / display.quartzFrame.width
    }
}
