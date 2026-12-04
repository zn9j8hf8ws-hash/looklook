import AppKit
import CoreGraphics

/// 手动长截图的采集器：按固定节拍抓选区，认得出滚动量就接上去，认不出就等下一帧。
///
/// 节拍借鉴 ScrollSnap（MIT）：50ms 一次请求，但**同一时刻只允许一帧在飞**，
/// 抓图 + 拼接都算在这帧里，处理慢时自动降频，不会堆任务、也不会漏掉快速滚动。
@MainActor
final class ScrollCaptureSession {

    /// 输出高度上限（像素）。再长就停，避免一次性分配超大位图
    static let maxOutputHeight = 24000
    /// 抓帧间隔（秒）
    static let interval: TimeInterval = 0.07

    private let region: CGRect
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

    init(region: CGRect) {
        self.region = region
    }

    var outputHeight: Int { canvas.height }
    /// 接缝纠错要拿到条带画布（收尾后仍可编辑）
    var scrollCanvas: ScrollCanvas { canvas }
    /// 预览缩略（按需从条带画一张小的，避免每次预览都合成整图）
    func previewThumbnail(width: Int) -> CGImage? { canvas.thumbnail(width: width) }
    /// 一屏在像素上有多高：把「已拼 N px」换算成「几屏」
    var screenPixelHeight: CGFloat { max(1, region.height * scale) }
    /// 抓到的像素 / 点 的倍率（Retina 2x）；贴图按点尺寸开窗口时要用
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
        Log.capture.info("scroll capture started: \(Int(self.region.width))x\(Int(self.region.height))")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        stopped = true
        Log.capture.info("scroll capture stopped: height=\(self.canvas.height, privacy: .public) unmatched=\(self.canvas.hasUnmatchedFrame, privacy: .public)")
    }

    func compose() -> CGImage? { canvas.image }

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
