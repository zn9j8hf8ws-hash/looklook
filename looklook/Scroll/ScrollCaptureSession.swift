import AppKit
import CoreGraphics

/// 手动长截图的采集器：按固定节拍抓选区，认出滚动量就接上去，认不出就跳过。
///
/// 只在「偏移被高置信度识别」时前进，所以静止阅读不会白攒帧，重复纹理也不会拼错。
@MainActor
final class ScrollCaptureSession {

    /// 输出高度上限（像素）。再长就停，避免一次性分配超大位图
    static let maxOutputHeight = 24000
    /// 少于这个像素的位移当抖动，直接忽略
    static let minimumOffset = 6

    private let region: CGRect
    private var timer: Timer?
    private var isCapturing = false
    private var frames: [CGImage] = []
    private var offsets: [Int] = []
    private var lastGray: ScrollStitcher.GrayImage?
    private var accumulated = 0
    private var stopped = false

    /// 已拼接的像素高度（含一屏）
    var onProgress: ((Int) -> Void)?
    /// 达到高度上限等情况
    var onNotice: ((String) -> Void)?

    init(region: CGRect) {
        self.region = region
    }

    var frameCount: Int { frames.count }
    var outputHeight: Int { frames.isEmpty ? 0 : accumulated + (frames.first?.height ?? 0) }
    var isRunning: Bool { timer != nil }

    func start() {
        guard !stopped else { return }
        captureOnce()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.captureOnce() }
        }
        Log.capture.info("scroll capture started: \(Int(self.region.width))x\(Int(self.region.height))")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        stopped = true
        Log.capture.info("scroll capture stopped: frames=\(self.frames.count, privacy: .public) height=\(self.outputHeight, privacy: .public)")
    }

    /// 收尾时把累积的帧拼成一张
    func compose() -> CGImage? {
        guard !frames.isEmpty else { return nil }
        if frames.count == 1 { return frames[0] }
        return ScrollStitcher.stitch(frames: frames, offsets: offsets, maxHeight: Self.maxOutputHeight)
    }

    // MARK: - 采集

    private func captureOnce() {
        guard !isCapturing, !stopped else { return }
        isCapturing = true
        Task { @MainActor in
            defer { isCapturing = false }
            do {
                let result = try await ScreenCapturer.captureAllDisplays(includeCursor: false)
                guard let frame = Self.crop(region: region, from: result),
                      let gray = ScrollStitcher.grayImage(from: frame) else { return }
                consume(frame: frame, gray: gray)
            } catch {
                Log.capture.error("scroll capture frame failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func consume(frame: CGImage, gray: ScrollStitcher.GrayImage) {
        guard let previous = lastGray else {
            frames = [frame]
            offsets = []
            lastGray = gray
            onProgress?(frame.height)
            return
        }
        guard let match = ScrollStitcher.match(previous: previous, next: gray), match.isConfident else {
            // 静止、动画、重复纹理：这一帧不要，等下一次
            return
        }
        guard abs(match.offset) >= Self.minimumOffset else { return }

        let nextHeight = outputHeight + max(0, match.offset)
        if match.offset > 0, nextHeight > Self.maxOutputHeight {
            onNotice?("长图已到上限（\(Self.maxOutputHeight) px），可以点「完成」收尾。")
            stop()
            return
        }
        frames.append(frame)
        offsets.append(match.offset)
        accumulated = min(Self.maxOutputHeight, accumulated + match.offset)
        lastGray = gray
        onProgress?(outputHeight)
    }

    /// 从整屏图里裁出选区（像素坐标，顶部起算）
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
}
