import AppKit
import AVFoundation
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
    private var regionFrame: RecordingRegionFrame?
    private var annotationPad: AnnotationPadWindow?
    private var annotationMode = false {
        didSet {
            if annotationMode { installAnnotationEscapeMonitor() } else { removeAnnotationEscapeMonitor() }
        }
    }
    private var annotationEscapeMonitor: Any?
    private var trimWindow: TrimWindow?
    private var tempURL: URL?
    private var exportHUD: ExportHUD?
    private var trimSelfTestHook: ((TrimWindow) -> Void)?
    private var isSelfTest = false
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

    /// 已经选好区域时直接录（截图工具条点「录屏」走这条，不必再框一次）
    func begin(region: CGRect) {
        guard !isBusy else { return }
        guard PermissionManager.hasScreenRecordingPermission else {
            _ = PermissionManager.requestScreenRecordingPermission()
            PermissionManager.presentScreenRecordingAlert()
            return
        }
        resolveAudio { [weak self] setup in
            guard let self else { return }
            self.audioSetup = setup
            guard region.width >= 8, region.height >= 8,
                  Self.isRegionOnOneDisplay(region) else {
                Log.capture.info("given region not usable, fall back to picker")
                self.beginPicking()
                return
            }
            self.prepare(region: region)
        }
    }

    /// 录制只支持单屏内区域；跨屏时退回框选，免得录出半块画面
    private static func isRegionOnOneDisplay(_ region: CGRect) -> Bool {
        NSScreen.screens.contains { screen in
            let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? screen.frame.height)
            return geometry.quartzRect(fromAppKit: screen.frame).contains(region)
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
        hud.onAnnotateToggle = { [weak self] in self?.toggleAnnotationMode() }
        hud.onSelectMarkTool = { [weak self] kind in self?.annotationPad?.tool = kind }
        hud.onClearMarks = { [weak self] in
            self?.session?.annotations.clear()
            self?.annotationPad?.resetMarks()
        }
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? region.maxY)
        let appKitRegion = geometry.appKitRect(fromQuartz: region)
        let screen = NSScreen.screens.first { $0.frame.intersects(appKitRegion) } ?? NSScreen.main
        hud.place(near: appKitRegion, visible: screen?.visibleFrame ?? appKitRegion)
        hud.orderFrontRegardless()
        self.hud = hud

        // 范围边框：倒计时阶段就显示，让用户一眼看到要录的是哪块
        let frame = RecordingRegionFrame(region: region)
        frame.orderFrontRegardless()
        regionFrame = frame

        // 标注画布：先在屏上（透明、穿透），这样 windowNumber 有效，才能交给录制过滤器排除
        let pad = AnnotationPadWindow(region: region)
        pad.onCommit = { [weak self] mark in
            guard let self, let session = self.session else { return }
            session.annotations.append(mark, at: session.currentRecordTime)
        }
        pad.orderFrontRegardless()
        annotationPad = pad

        isBusy = true
        if countdown <= 0 {
            startCapture()
            return
        }
        var remaining = countdown
        hud.show(text: "\(remaining)", detail: "\(remaining) 秒后开始录制")
        hud.hideControls()
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                remaining -= 1
                if remaining > 0 {
                    self.hud?.show(text: "\(remaining)", detail: "\(remaining) 秒后开始录制")
                    self.hud?.hideControls()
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
        hud.show(text: "00:00", detail: "正在启动…")
        hud.showControls()
        hud.setMicrophoneOn(audioSetup.microphone)
        hud.setFrameRate(SettingsStore.shared.settings.recording.effectiveFrameRate)
        let url = Self.tempURL()
        outputURL = url
        tempURL = url

        Task { @MainActor in
            // 启动中途失败时要能回收已经建好的会话（Writer / SCStream / 临时文件）
            var starting: RecordingSession?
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
                                                       clickHighlight: recording.clickHighlight,
                                                       frameRate: recording.effectiveFrameRate)
                let session = RecordingSession(region: self.region, display: display, outputURL: url,
                                               audio: self.audioSetup, options: options)
                starting = session
                session.scale = screen?.backingScaleFactor ?? 2
                var excluded: [CGWindowID] = [CGWindowID(hud.windowNumber)]
                if let frame = self.regionFrame { excluded.append(CGWindowID(frame.windowNumber)) }
                if let pad = self.annotationPad { excluded.append(CGWindowID(pad.windowNumber)) }
                try await session.start(excluding: excluded)
                self.session = session
                self.startedAt = Date()
                self.pausedTotal = 0
                self.pausedAt = nil
                self.startTimer()
                Log.capture.info("recording started: \(Int(self.region.width))x\(Int(self.region.height)) audio=sys\(self.audioSetup.system ? 1 : 0)mic\(self.audioSetup.microphone ? 1 : 0)")
            } catch {
                // 倒计时阶段就已经上屏的范围框和标注画布，失败时必须一起收回，
                // 否则屏幕上留一个摘不掉的边框，下次录制还会叠在上面
                starting?.cancel()
                self.countdownTimer?.invalidate()
                self.countdownTimer = nil
                hud.orderOut(nil)
                self.hud = nil
                self.regionFrame?.orderOut(nil)
                self.regionFrame = nil
                self.annotationPad?.orderOut(nil)
                self.annotationPad = nil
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
        stopRecording()
    }

    /// 停止并把临时文件交给裁剪窗口（自检模式直接落盘）
    private func stopRecording() {
        guard let session else { return }
        timer?.invalidate()
        timer = nil
        hud?.show(text: "封盘中…", detail: "")
        session.finish { [weak self] result in
            guard let self else { return }
            self.session = nil
            self.isBusy = false
            guard let result else {
                self.hud?.orderOut(nil)
                self.hud = nil
                self.testCompletion?(nil)
                self.testCompletion = nil
                self.presentError("录制文件写入失败。")
                return
            }
            Log.capture.info("recording finished: \(result.duration, privacy: .public)s frames=\(result.frames, privacy: .public)")
            self.hud?.orderOut(nil)
            self.hud = nil
            self.regionFrame?.orderOut(nil)
            self.regionFrame = nil
            self.annotationPad?.orderOut(nil)
            self.annotationPad = nil
            self.annotationMode = false
            self.finishRecording(result)
        }
    }

    private func finishRecording(_ result: RecordingSession.Result) {
        // 自检：不弹裁剪窗口，直接挪到成片目录
        if let completion = testCompletion {
            testCompletion = nil
            let destination = Self.outputURL()
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.moveItem(at: result.url, to: destination)
                completion(destination)
            } catch {
                completion(nil)
            }
            return
        }
        openTrimWindow(url: result.url, duration: result.duration)
    }

    private func openTrimWindow(url: URL, duration: TimeInterval) {
        let window = TrimWindow(url: url, duration: duration)
        window.onSave = { [weak self] start, end in
            self?.exportTrim(source: url, start: start, end: end)
        }
        window.onKeepOriginal = { [weak self] in
            self?.keepOriginal(source: url)
        }
        window.onDiscard = { [weak self] in
            self?.discardFile(url)
        }
        window.onExportGIF = { [weak self] start, end in
            self?.exportGIF(source: url, start: start, end: end)
        }
        trimWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        trimSelfTestHook?(window)
        trimSelfTestHook = nil
    }

    private func exportTrim(source: URL, start: TimeInterval, end: TimeInterval) {
        let duration = CMTimeGetSeconds(AVURLAsset(url: source).duration)
        guard let range = VideoTrimmer.clampedRange(start: start, end: end, duration: duration) else {
            presentError("裁剪区间太短。")
            return
        }
        let suggested = Self.outputURL()
        let destination = isSelfTest ? suggested : askDestination(defaultURL: suggested)
        guard let destination else { return }
        startExport(source: source, range: range, destination: destination)
    }

    /// 保存裁剪先问存哪里；默认 ~/Movies，文件名沿用命名模板
    private func askDestination(defaultURL: URL) -> URL? {
        let panel = NSSavePanel()
        panel.title = "保存裁剪后的录制"
        panel.nameFieldStringValue = defaultURL.lastPathComponent
        panel.directoryURL = defaultURL.deletingLastPathComponent()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        guard response == .OK, var url = panel.url else { return nil }
        if url.pathExtension.lowercased() != "mp4" {
            url = url.appendingPathExtension("mp4")
        }
        return url
    }

    private func startExport(source: URL, range: CMTimeRange, destination: URL) {
        exportHUD?.hide()
        let hud = ExportHUD()
        hud.show("正在导出…")
        exportHUD = hud
        Log.capture.info("trim export: \(CMTimeGetSeconds(range.start), privacy: .public)+\(CMTimeGetSeconds(range.duration), privacy: .public)")
        VideoTrimmer.export(source: source, range: range, to: destination) { [weak self] result in
            guard let self else { return }
            self.exportHUD?.hide()
            self.exportHUD = nil
            switch result {
            case let .success(url):
                self.closeTrimWindow()
                try? FileManager.default.removeItem(at: source)
                Log.capture.info("trim exported: \(url.lastPathComponent, privacy: .public)")
                if self.autoReveal {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            case let .failure(error):
                self.presentError(error.localizedDescription)
            }
        }
    }

    /// 导出 GIF：和保存裁剪同样的选路径流程，成功后再把原片移到成片目录（两个都留）
    private func exportGIF(source: URL, start: TimeInterval, end: TimeInterval) {
        var suggested = Self.outputURL()
        suggested.deletePathExtension()
        suggested.appendPathExtension("gif")
        let destination = isSelfTest ? suggested : askGIFDestination(defaultURL: suggested)
        guard let destination else { return }

        exportHUD?.hide()
        let hud = ExportHUD()
        hud.show("正在导出 GIF…")
        exportHUD = hud
        Log.capture.info("gif export: \(start, privacy: .public)-\(end, privacy: .public)")

        Task { @MainActor in
            do {
                let gifSettings = SettingsStore.shared.settings.recording
                let gifOptions = GIFExportService.Options(fps: gifSettings.effectiveGIFfps,
                                                          maxWidth: gifSettings.effectiveGIFWidth)
                let frames = try await GIFExportService.export(source: source, start: start, end: end,
                                                               to: destination, options: gifOptions)
                exportHUD?.hide()
                exportHUD = nil
                Log.capture.info("gif exported: \(destination.lastPathComponent, privacy: .public) frames=\(frames, privacy: .public)")
                closeTrimWindow()
                let kept = Self.outputURL()
                try? FileManager.default.removeItem(at: kept)
                try? FileManager.default.moveItem(at: source, to: kept)
                if autoReveal {
                    NSWorkspace.shared.activateFileViewerSelecting([destination])
                }
            } catch {
                exportHUD?.hide()
                exportHUD = nil
                presentError(error.localizedDescription)
            }
        }
    }

    private func askGIFDestination(defaultURL: URL) -> URL? {
        let panel = NSSavePanel()
        panel.title = "导出 GIF"
        panel.nameFieldStringValue = defaultURL.lastPathComponent
        panel.directoryURL = defaultURL.deletingLastPathComponent()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.gif]
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        guard response == .OK, var url = panel.url else { return nil }
        if url.pathExtension.lowercased() != "gif" {
            url = url.appendingPathExtension("gif")
        }
        return url
    }

    private func keepOriginal(source: URL) {
        let destination = Self.outputURL()
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: source, to: destination)
            closeTrimWindow()
            if autoReveal {
                NSWorkspace.shared.activateFileViewerSelecting([destination])
            }
        } catch {
            presentError("保存失败：\(error.localizedDescription)")
        }
    }

    private func discardFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        closeTrimWindow()
        Log.capture.info("recording discarded after review")
    }

    private func closeTrimWindow() {
        trimWindow?.teardown()
        trimWindow = nil
    }

    private func discard() {
        regionFrame?.orderOut(nil)
        regionFrame = nil
        annotationPad?.orderOut(nil)
        annotationPad = nil
        annotationMode = false
        closeTrimWindow()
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
        isSelfTest = true
        audioSetup = RecordingSession.AudioSetup(system: true,
                                                 microphone: MicrophoneCapture.authorizationStatus == .authorized)
        testCompletion = completion
        prepare(region: region, countdown: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.stop()
        }
    }

    /// 快捷键入口：录制中按下就是停止，否则开始（没有选区时会先框选）
    enum HotkeyAction: Equatable { case begin, stop }

    static func hotkeyAction(isRecording: Bool, isBusy: Bool) -> HotkeyAction? {
        if isRecording { return .stop }
        if isBusy { return nil }          // 倒计时/封盘中不响应，避免打断
        return .begin
    }

    func handleHotkey() {
        switch Self.hotkeyAction(isRecording: isRecording, isBusy: isBusy) {
        case .begin: begin()
        case .stop: stopFromHotkey()
        case nil: Log.capture.info("record hotkey ignored (busy)")
        }
    }

    /// 快捷键/菜单触发的停止，和 HUD 的「停止」同一条路径
    func stopFromHotkey() {
        guard session != nil else { return }
        stopRecording()
    }

    /// 自检用：外部直接切标注态 / 拿到画布
    func toggleAnnotationModeForSelfTest() { toggleAnnotationMode() }
    var annotationPadForSelfTest: AnnotationPadWindow? { annotationPad }

    /// 标注画布是 borderless 窗口，成不了 key，Esc 只能靠监听；只在标注态里装，免得吃掉别的 App 的 Esc
    private func installAnnotationEscapeMonitor() {
        guard annotationEscapeMonitor == nil else { return }
        annotationEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.annotationMode, event.keyCode == 53 else { return event }
                self.toggleAnnotationMode()
                return nil
            }
        }
    }

    private func removeAnnotationEscapeMonitor() {
        if let monitor = annotationEscapeMonitor {
            NSEvent.removeMonitor(monitor)
            annotationEscapeMonitor = nil
        }
    }

    /// 标注态开关：进去吃鼠标（可以画），出来把鼠标还给被录的应用
    private func toggleAnnotationMode() {
        guard session != nil, let pad = annotationPad, let hud else { return }
        annotationMode.toggle()
        pad.isDrawing = annotationMode
        hud.setAnnotationMode(annotationMode)
        Log.capture.info("annotation mode \(self.annotationMode ? "on" : "off", privacy: .public)")
    }

    /// 自检用：走真实录制→停→裁剪窗口链路（不落 testCompletion，所以会弹窗）
    func beginForTrimSelfTest(region: CGRect, seconds: TimeInterval,
                              onTrimReady: @escaping (TrimWindow) -> Void) {
        guard !isBusy else { return }
        autoReveal = false
        isSelfTest = true
        trimSelfTestHook = onTrimReady
        audioSetup = RecordingSession.AudioSetup(system: true, microphone: false)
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

    /// 录制先写临时文件，裁剪确认后再进成片目录
    static func tempURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
        return directory.appendingPathComponent("looklook-record-\(UUID().uuidString)").appendingPathExtension("mp4")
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
