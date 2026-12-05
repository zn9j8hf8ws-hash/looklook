import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

/// 一段区域录屏的采集与写盘：ScreenCaptureKit 取帧、AVAssetWriter 编码 H.264。
///
/// 画面与两路音频：系统声音走 SCStream，麦克风走独立 AVCaptureSession，各写一条轨。
/// 时间轴约定：对外吐出的时长永远是「有效录制时长」，暂停区间直接压缩掉。
final class RecordingSession: NSObject, SCStreamOutput, SCStreamDelegate {

    enum State {
        case idle, recording, paused, finishing
    }

    struct Options: Equatable {
        var showCursor = true
        var clickHighlight = true
        /// 采集帧率 15 / 30 / 60，默认 30（与改版前一致）
        var frameRate: Int = 30
    }

    struct AudioSetup: Equatable {
        var system = true
        var microphone = false

        static let silent = AudioSetup(system: false, microphone: false)
    }

    struct Result {
        let url: URL
        let duration: TimeInterval
        let pixelSize: CGSize
        let frames: Int
        let pauseCount: Int
        let systemAudioFrames: Int
        let micAudioFrames: Int
    }

    private(set) var state: State = .idle

    private let region: CGRect          // quartz 全局点坐标
    private let display: SCDisplay
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let outputURL: URL
    private let queue = DispatchQueue(label: "com.looklook.record.frames")
    private let audioQueue = DispatchQueue(label: "com.looklook.record.audio")

    private var startPTS: CMTime?
    private var pausedAccumulated: CMTime = .zero
    private var pauseStartedAt: CMTime?
    private var frameCount = 0
    private var pauseCount = 0
    private var lastPTS: CMTime = .zero

    private let audio: AudioSetup
    private var systemAudioInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?
    private let microphone = MicrophoneCapture()
    private var systemAudioFrames = 0
    private var micAudioFrames = 0

    private let options: Options
    private let clickMonitor = ClickMonitor()
    private var clicks: [(time: CMTime, point: CGPoint)] = []
    private let clicksLock = NSLock()

    private var onFinished: ((Result?) -> Void)?
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var cropRect: CGRect?
    private var outSize: CGSize = .zero
    /// 录制期标注：覆盖层往里塞，这里逐帧叠到画面上
    let annotations = RecordingAnnotationStore()
    private var displayFrame: CGRect = .zero

    var scale: CGFloat = 2

    init(region: CGRect, display: SCDisplay, outputURL: URL,
         audio: AudioSetup = AudioSetup(), options: Options = Options()) {
        self.region = region
        self.display = display
        self.outputURL = outputURL
        self.audio = audio
        self.options = options
        super.init()
    }

    // MARK: - 开始

    func start(excluding windowIDs: [CGWindowID]) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        // H.264 要求偶数边长，奇数列直接砍 1 像素
        let width = max(2, Int((region.width * scale).rounded()) & ~1)
        let height = max(2, Int((region.height * scale).rounded()) & ~1)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(2_000_000, width * height * 6),
                AVVideoMaxKeyFrameIntervalKey: 60,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecorderError.writerUnavailable }
        writer.add(input)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ])
        self.adaptor = adaptor
        // 麦克风要先配好，才知道它几声道
        var micChannels = 0
        if audio.microphone {
            do {
                micChannels = try microphone.prepare()
            } catch {
                Log.capture.error("microphone unavailable: \(error.localizedDescription, privacy: .public)")
            }
        }
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVEncoderBitRateKey: 128_000,
        ]
        if audio.system {
            var settings = audioSettings
            settings[AVNumberOfChannelsKey] = 2
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            audioInput.expectsMediaDataInRealTime = true
            if writer.canAdd(audioInput) { writer.add(audioInput); systemAudioInput = audioInput }
        }
        if micChannels > 0 {
            var settings = audioSettings
            settings[AVNumberOfChannelsKey] = micChannels
            let micInput = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            micInput.expectsMediaDataInRealTime = true
            if writer.canAdd(micInput) { writer.add(micInput); micAudioInput = micInput }
        }

        guard writer.startWriting() else {
            throw RecorderError.underlying(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.input = input


        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == self.display.displayID }) else {
            throw RecorderError.displayUnavailable
        }
        let excluded = content.windows.filter { windowIDs.contains(CGWindowID($0.windowID)) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)

        let configuration = SCStreamConfiguration()
        // 整屏采集再自己裁：sourceRect 的点/像素单位在不同系统上不一致，会让录到的区域偏位
        configuration.width = Int((display.frame.width * scale).rounded())
        configuration.height = Int((display.frame.height * scale).rounded())
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, options.frameRate)))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.queueDepth = 5
        configuration.showsCursor = options.showCursor
        configuration.capturesAudio = audio.system
        configuration.sampleRate = 48000
        configuration.channelCount = 2
        self.displayFrame = display.frame
        outSize = CGSize(width: width, height: height)
        annotations.attach(outputSize: outSize, regionSize: region.size)

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if audio.system {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream

        if micChannels > 0 {
            microphone.onBuffer = { [weak self] buffer in
                self?.appendAudio(buffer, isMic: true)
            }
            microphone.start()
        }
        startClickMonitoring()
        state = .recording
    }

    // MARK: - 暂停 / 恢复 / 结束

    /// 点击高亮要「辅助功能」授权，没有就只录画面和指针
    private func startClickMonitoring() {
        guard options.clickHighlight else { return }
        guard ClickMonitor.isTrusted else {
            Log.capture.info("click highlight skipped: no accessibility permission")
            return
        }
        clickMonitor.start { [weak self] click in
            self?.recordClick(hostTime: click.time, point: click.point)
        }
    }

    /// 把点击时刻换算到成片时间轴，暂停期间和录制区外的点击直接丢
    private func recordClick(hostTime: CMTime, point: CGPoint) {
        guard state == .recording, let startPTS else { return }
        guard region.contains(point) else { return }
        let adjusted = CMTimeSubtract(CMTimeSubtract(hostTime, startPTS), pausedAccumulated)
        if CMTimeCompare(adjusted, .zero) < 0 { return }
        clicksLock.lock()
        clicks.append((adjusted, point))
        clicksLock.unlock()
    }

    /// 自检用：不依赖辅助功能授权，直接塞一个点击
    func injectClick(at point: CGPoint, after delay: TimeInterval) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            self.recordClick(hostTime: now, point: point)
        }
    }

    func pause() {
        guard state == .recording else { return }
        state = .paused
        pauseStartedAt = CMClockGetTime(CMClockGetHostTimeClock())
        pauseCount += 1
    }

    func resume() {
        guard state == .paused, let startedAt = pauseStartedAt else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        pausedAccumulated = CMTimeAdd(pausedAccumulated, CMTimeSubtract(now, startedAt))
        pauseStartedAt = nil
        state = .recording
    }

    /// 结束并封盘；回调回到主线程，`nil` 表示失败
    func finish(completion: @escaping (Result?) -> Void) {
        guard state == .recording || state == .paused else { return }
        if state == .paused { resume() }
        state = .finishing
        onFinished = completion
        let duration = CMTimeGetSeconds(lastPTS)
        let frames = frameCount
        let size = CGSize(width: (region.width * scale).rounded(), height: (region.height * scale).rounded())

        Task.detached { [weak self] in
            guard let self else { return }
            Log.capture.info("record finish: stopping stream")
            self.microphone.stop()
            self.clickMonitor.stop()
            try? await self.stream?.stopCapture()
            Log.capture.info("record finish: stream stopped, frames=\(self.frameCount, privacy: .public)")
            self.input?.markAsFinished()
            self.systemAudioInput?.markAsFinished()
            self.micAudioInput?.markAsFinished()
            self.writer?.finishWriting {
                let status = self.writer?.status
                Log.capture.info("record finish: status=\(status?.rawValue ?? -1, privacy: .public) duration=\(duration, privacy: .public)")
                let ok = status == .completed && duration > 0.05
                DispatchQueue.main.async {
                    self.onFinished?(ok ? Result(url: self.outputURL, duration: duration,
                                                 pixelSize: size, frames: frames,
                                                 pauseCount: self.pauseCount,
                                                 systemAudioFrames: self.systemAudioFrames,
                                                 micAudioFrames: self.micAudioFrames) : nil)
                }
            }
        }
    }

    func cancel() {
        microphone.stop()
        clickMonitor.stop()
        Task {
            try? await stream?.stopCapture()
            writer?.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            appendAudio(sampleBuffer, isMic: false)
            return
        }
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer) else { return }
        guard let input, state != .paused, state != .finishing else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if startPTS == nil { startPTS = pts }
        guard let startPTS else { return }
        var adjusted = CMTimeSubtract(CMTimeSubtract(pts, startPTS), pausedAccumulated)
        if CMTimeCompare(adjusted, .zero) < 0 { adjusted = .zero }

        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard input.isReadyForMoreMediaData, let pool = adaptor?.pixelBufferPool else { return }
        if cropRect == nil {
            cropRect = Self.cropRect(region: region, displayFrame: displayFrame,
                                     sourceWidth: CVPixelBufferGetWidth(source),
                                     sourceHeight: CVPixelBufferGetHeight(source))
        }
        guard let cropRect else { return }

        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) == kCVReturnSuccess,
              let destination else { return }

        let sourceImage = CIImage(cvPixelBuffer: source)
        let cropped = sourceImage.cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))
        let composed = overlayMarks(on: overlayClicks(on: cropped, at: adjusted), at: adjusted)
        ciContext.render(composed, to: destination,
                         bounds: CGRect(origin: .zero, size: outSize),
                         colorSpace: CGColorSpaceCreateDeviceRGB())

        if adaptor?.append(destination, withPresentationTime: adjusted) == true {
            frameCount += 1
            lastPTS = adjusted
        } else {
            Log.capture.error("record append failed: \(String(describing: (self.writer?.error as NSError?)?.userInfo), privacy: .public)")
        }
    }

    /// 把还在显示期内的标注叠到帧上（停留 3 秒，再 0.5 秒淡出）
    private func overlayMarks(on image: CIImage, at time: CMTime) -> CIImage {
        let visible = annotations.visible(at: CMTimeGetSeconds(time))
        guard !visible.isEmpty else { return image }
        var result = image
        for item in visible {
            let layer = item.alpha >= 0.999 ? item.image : item.image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: item.alpha, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: item.alpha, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: item.alpha, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: item.alpha)
            ])
            result = layer.composited(over: result)
        }
        return result
    }

    /// 当前录制时刻（秒）——标注用它盖时间戳
    var currentRecordTime: TimeInterval {
        guard let startPTS else { return 0 }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        return max(0, CMTimeGetSeconds(CMTimeSubtract(CMTimeSubtract(now, startPTS), pausedAccumulated)))
    }

    /// 两路音频共用：同样按 startPTS 对齐、暂停期间丢帧
    private func appendAudio(_ sampleBuffer: CMSampleBuffer, isMic: Bool) {
        guard state != .paused, state != .finishing else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer), CMSampleBufferIsValid(sampleBuffer) else { return }
        guard let startPTS else { return }
        let input = isMic ? micAudioInput : systemAudioInput
        guard let input, input.isReadyForMoreMediaData else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let adjusted = CMTimeSubtract(CMTimeSubtract(pts, startPTS), pausedAccumulated)
        if CMTimeCompare(adjusted, .zero) < 0 { return }
        guard let shifted = Self.retimed(sampleBuffer, by: CMTimeSubtract(adjusted, pts)) else { return }
        if input.append(shifted) {
            if isMic { micAudioFrames += 1 } else { systemAudioFrames += 1 }
        } else {
            Log.capture.error("audio append failed mic=\(isMic, privacy: .public) \(String(describing: (self.writer?.error as NSError?)?.userInfo), privacy: .public)")
        }
    }

    /// 把 0.5 秒内的点击光圈叠到这一帧上
    private func overlayClicks(on image: CIImage, at time: CMTime) -> CIImage {
        guard options.clickHighlight else { return image }
        clicksLock.lock()
        clicks.removeAll { CMTimeGetSeconds(CMTimeSubtract(time, $0.time)) > ClickHighlight.duration + 0.1 }
        let active = clicks
        clicksLock.unlock()
        guard !active.isEmpty else { return image }

        var result = image
        let ringCG = ClickHighlight.ringImage()
        for click in active {
            let elapsed = CMTimeGetSeconds(CMTimeSubtract(time, click.time))
            guard let frame = ClickHighlight.frame(point: click.point, region: region,
                                                   outputSize: outSize, elapsed: elapsed),
                  let ringCG else { continue }
            result = ClickHighlight.composite(ring: ringCG, over: result, frame: frame)
        }
        return result
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.capture.error("record stream stopped: \(error.localizedDescription, privacy: .public)")
    }

    /// quartz 选区 → 采集帧像素坐标（CIImage 原点在左下）
    static func cropRect(region: CGRect, displayFrame: CGRect, sourceWidth: Int, sourceHeight: Int) -> CGRect {
        guard displayFrame.width > 0 else { return .zero }
        let factor = CGFloat(sourceWidth) / displayFrame.width
        let top = (region.minY - displayFrame.minY) * factor
        let height = region.height * factor
        return CGRect(x: (region.minX - displayFrame.minX) * factor,
                      y: CGFloat(sourceHeight) - top - height,
                      width: region.width * factor,
                      height: height)
    }

    /// 复制 sample buffer，按 offset 平移时间戳；数据本身不动
    private static func retimed(_ buffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count = 0
        CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timings,
                                                     entriesNeededOut: &count) == noErr else { return nil }
        for index in timings.indices {
            timings[index].presentationTimeStamp = CMTimeAdd(timings[index].presentationTimeStamp, offset)
        }
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
                                                    sampleBuffer: buffer,
                                                    sampleTimingEntryCount: count,
                                                    sampleTimingArray: &timings,
                                                    sampleBufferOut: &out) == noErr else { return nil }
        return out
    }
}

enum RecorderError: LocalizedError {
    case displayUnavailable
    case writerUnavailable
    case noPermission
    case microphoneUnavailable
    case underlying(String)

    var errorDescription: String? {
        switch self {
        case .displayUnavailable: return "找不到要录制的显示器。"
        case .writerUnavailable: return "无法创建录制文件。"
        case .noPermission: return "没有屏幕录制权限。"
        case .microphoneUnavailable: return "找不到可用的麦克风。"
        case let .underlying(reason): return "录制失败：\(reason)"
        }
    }
}
