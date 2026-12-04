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
    static let interval: TimeInterval = 0.05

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

    init(region: CGRect) {
        self.region = region
    }

    var outputHeight: Int { canvas.height }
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
        if !started {
            canvas.start(with: frame, scale: scale)
            started = true
            onProgress?(canvas.height)
            return
        }
        let before = canvas.height
        if canvas.add(frame) { hasScrolled = true }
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
