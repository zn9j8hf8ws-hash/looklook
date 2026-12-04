import AppKit
import ScreenCaptureKit

/// 录屏流程编排：选区域 → 倒计时 → 采集 → HUD 控制 → 存盘。
///
/// 第一切片只做画面与暂停；音频、标注、裁剪、GIF 在后续增量里接。
@MainActor
final class RecordingController {

    static let shared = RecordingController()

    private var picker: RecordRegionPicker?
    private var hud: RecordingHUD?
    private var session: RecordingSession?
    private var timer: Timer?
    private var countdownTimer: Timer?
    private var startedAt = Date()
    private var pausedTotal: TimeInterval = 0
    private var pausedAt: Date?
    private var region: CGRect = .zero
    private var outputURL: URL?
    private var isBusy = false
    private var testCompletion: ((URL?) -> Void)?
    private var autoReveal = true
    private var audioSetup = RecordingSession.AudioSetup()
    private static var didWarnMicrophone = false

    private init() {}

    var isRecording: Bool { session != nil }

    // MARK: - 入口

    func begin() {
        guard !isBusy else { return }
        guard PermissionManager.hasScreenRecordingPermission else {
            _ = PermissionManager.requestScreenRecordingPermission()
            PermissionManager.presentScreenRecordingAlert()
            return
        }
        resolveAudio { [weak self] setup in
            guard let self else { return }
            self.audioSetup = setup
            self.beginPicking()
        }
    }

    /// 麦克风是否真的可用要按授权结果定；拒绝就静默降级成只录系统声音
    private func resolveAudio(completion: @escaping (RecordingSession.AudioSetup) -> Void) {
        let settings = SettingsStore.shared.settings.recording
        var setup = RecordingSession.AudioSetup(system: settings.systemAudio, microphone: settings.microphone)
        guard setup.microphone else { return completion(setup) }

        switch MicrophoneCapture.authorizationStatus {
        case .authorized:
            completion(setup)
        case .notDetermined:
            MicrophoneCapture.requestAccess { granted in
                Task { @MainActor in
                    if !granted {
                        setup.microphone = false
                        self.warnMicrophoneOnce()
                    }
                    completion(setup)
                }
            }
        default:
            setup.microphone = false
            warnMicrophoneOnce()
            completion(setup)
        }
    }

    private func warnMicrophoneOnce() {
        guard !Self.didWarnMicrophone else { return }
        Self.didWarnMicrophone = true
        Log.capture.info("microphone denied, recording without it")
    }

    private func beginPicking() {
        let picker = RecordRegionPicker()
        picker.onConfirm = { [weak self] rect in
            self?.picker = nil
            self?.prepare(region: rect)
        }
        picker.onCancel = { [weak self] in self?.picker = nil }
        self.picker = picker
        picker.begin()
    }

    // MARK: - 准备

    private func prepare(region: CGRect, countdown: Int = 3) {
        self.region = region
        let hud = RecordingHUD()
        hud.onPauseToggle = { [weak self] in self?.togglePause() }
        hud.onStop = { [weak self] in self?.stop() }
        hud.onDiscard = { [weak self] in self?.discard() }
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? region.maxY)
        let appKitRegion = geometry.appKitRect(fromQuartz: region)
        let screen = NSScreen.screens.first { $0.frame.intersects(appKitRegion) } ?? NSScreen.main
        hud.place(near: appKitRegion, visible: screen?.visibleFrame ?? appKitRegion)
        hud.orderFrontRegardless()
        self.hud = hud

        isBusy = true
        if countdown <= 0 {
            startCapture()
            return
        }
        var remaining = countdown
        hud.show(text: "\(remaining)", detail: "\(remaining) 秒后开始录制")
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                remaining -= 1
                if remaining > 0 {
                    self.hud?.show(text: "\(remaining)", detail: "\(remaining) 秒后开始录制")
                } else {
                    timer.invalidate()
                    self.countdownTimer = nil
                    self.startCapture()
                }
            }
        }
    }

    private func startCapture() {
        guard let hud else { return }
        hud.showControls()
        hud.show(text: "00:00", detail: "正在启动…")
        let url = Self.outputURL()
        outputURL = url

        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let point = CGPoint(x: self.region.midX, y: self.region.midY)
                guard let display = content.displays.first(where: { $0.frame.contains(point) }) ?? content.displays.first else {
                    throw RecorderError.displayUnavailable
                }
                let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? display.frame.maxY)
                let appKitPoint = geometry.appKitPoint(fromQuartz: point)
                let screen = NSScreen.screens.first { $0.frame.contains(appKitPoint) }
                let recording = SettingsStore.shared.settings.recording
                let options = RecordingSession.Options(showCursor: recording.showCursor,
                                                       clickHighlight: recording.clickHighlight)
                let session = RecordingSession(region: self.region, display: display, outputURL: url,
                                               audio: self.audioSetup, options: options)
                session.scale = screen?.backingScaleFactor ?? 2
                try await session.start(excluding: [CGWindowID(hud.windowNumber)])
                self.session = session
                self.startedAt = Date()
                self.pausedTotal = 0
                self.pausedAt = nil
                self.startTimer()
                Log.capture.info("recording started: \(Int(self.region.width))x\(Int(self.region.height)) audio=sys\(self.audioSetup.system ? 1 : 0)mic\(self.audioSetup.microphone ? 1 : 0)")
            } catch {
                hud.orderOut(nil)
                self.hud = nil
                self.isBusy = false
                self.presentError(error.localizedDescription)
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let hud = self.hud else { return }
                hud.update(elapsed: self.elapsed, paused: self.pausedAt != nil)
            }
        }
    }

    private var elapsed: TimeInterval {
        var total = Date().timeIntervalSince(startedAt) - pausedTotal
        if let pausedAt { total -= Date().timeIntervalSince(pausedAt) }
        return max(0, total)
    }

    // MARK: - 控制

    private func togglePause() {
        guard let session, let hud else { return }
        if pausedAt == nil {
            session.pause()
            pausedAt = Date()
            hud.update(elapsed: elapsed, paused: true)
        } else {
            session.resume()
            if let pausedAt { pausedTotal += Date().timeIntervalSince(pausedAt) }
            pausedAt = nil
            hud.update(elapsed: elapsed, paused: false)
        }
    }

    private func stop() {
        guard let session, let hud else { return }
        timer?.invalidate()
        timer = nil
        hud.show(text: "封盘中…", detail: "")
        session.finish { [weak self] result in
            guard let self else { return }
            self.session = nil
            self.isBusy = false
            if let result {
                hud.show(text: "已保存", detail: result.url.lastPathComponent)
                Log.capture.info("recording saved: \(result.duration, privacy: .public)s frames=\(result.frames, privacy: .public)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                    self?.hud?.orderOut(nil)
                    self?.hud = nil
                }
                if self.autoReveal {
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                }
                self.testCompletion?(result.url)
                self.testCompletion = nil
            } else {
                hud.orderOut(nil)
                self.hud = nil
                self.testCompletion?(nil)
                self.testCompletion = nil
                self.presentError("录制文件写入失败。")
            }
        }
    }

    private func discard() {
        session?.cancel()
        session = nil
        timer?.invalidate()
        timer = nil
        hud?.orderOut(nil)
        hud = nil
        isBusy = false
        Log.capture.info("recording discarded")
    }

    /// 自检用：跳过选区，直接按给定区域录 `seconds` 秒后停
    func beginForSelfTest(region: CGRect, seconds: TimeInterval, completion: @escaping (URL?) -> Void) {
        guard !isBusy else { completion(nil); return }
        autoReveal = false
        audioSetup = RecordingSession.AudioSetup(system: true,
                                                 microphone: MicrophoneCapture.authorizationStatus == .authorized)
        testCompletion = completion
        prepare(region: region, countdown: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.stop()
        }
    }

    // MARK: - 杂项

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "录制失败"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    /// 默认存到 ~/Movies，名字带时间戳；文件名由 NamingTemplate 清洗
    static func outputURL(date: Date = Date()) -> URL {
        let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let name = NamingTemplate.render(template: "looklook_{date}_{time}", date: date, index: nil,
                                          appName: nil, windowTitle: nil)
        return base.appendingPathComponent(name).appendingPathExtension("mp4")
    }
}
