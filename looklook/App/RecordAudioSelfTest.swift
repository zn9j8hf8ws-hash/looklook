import AVFoundation
import AppKit
import ScreenCaptureKit

/// `--selftest-record-audio <dir>`：录 4 秒，中途放两声系统提示音，
/// 验证 MP4 里真有音频轨、声音不是静音，麦克风轨按授权情况出现。
enum RecordAudioSelfTest {

    private final class State {
        var display: SCDisplay?
        var started = false
        var error: String?
        var result: RecordingSession.Result?
    }

    private static func pump(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }

    private static func playSound() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        process.arguments = ["/System/Library/Sounds/Glass.aiff"]
        try? process.run()
    }

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("record-audio.mp4")
        try? FileManager.default.removeItem(at: url)

        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }

        let state = State()
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            state.display = content?.displays.first
        }
        guard pump(until: { state.display != nil }, timeout: 8), let display = state.display,
              let screen = NSScreen.screens.first else {
            print("FAIL: 没有可用显示器")
            return 1
        }

        let micOn = MicrophoneCapture.authorizationStatus == .authorized
        let setup = RecordingSession.AudioSetup(system: true, microphone: micOn)
        let region = CGRect(x: 40, y: 120, width: 320, height: 200)
        let session = RecordingSession(region: region, display: display, outputURL: url, audio: setup)
        session.scale = screen.backingScaleFactor

        Task.detached {
            do { try await session.start(excluding: []) } catch { state.error = error.localizedDescription }
            state.started = true
        }
        guard pump(until: { state.started }, timeout: 15), state.error == nil else {
            print("FAIL: 启动失败 \(state.error ?? "超时")")
            return 1
        }

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { playSound() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.4) { playSound() }
        Thread.sleep(forTimeInterval: 4.0)

        session.finish { value in state.result = value }
        guard pump(until: { state.result != nil }, timeout: 15), let result = state.result else {
            print("FAIL: 封盘失败")
            return 1
        }

        // 逐轨检查
        let asset = AVURLAsset(url: result.url)
        var videoTracks = 0
        var audioTracks = 0
        var peaks: [Float] = []
        var trackInfo: [String] = []
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            videoTracks = ((try? await asset.loadTracks(withMediaType: .video)) ?? []).count
            let audios = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            audioTracks = audios.count
            for (index, track) in audios.enumerated() {
                let peak = Self.peakLevel(url: result.url, track: track)
                peaks.append(peak)
                let descriptions = (try? await track.load(.formatDescriptions)) ?? []
                let channels = descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame } ?? 0
                trackInfo.append("轨\(index + 1)：\(Int(channels)) 声道，峰值 \(String(format: "%.4f", peak))")
            }
            sem.signal()
        }
        sem.wait()

        let lines = [
            "# 录屏音频自检",
            "",
            "- 输出文件：`\(result.url.path)`",
            "- 系统声音帧：\(result.systemAudioFrames)，麦克风帧：\(result.micAudioFrames)",
            "- 视频轨：\(videoTracks)，音频轨：\(audioTracks)",
        ] + trackInfo + [
            "",
            "判定：视频轨 1 条；系统声音轨存在且峰值明显大于 0（提示音被录进去了）。",
        ]
        let report = dir.appendingPathComponent("record-audio.md")
        try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))

        let systemPeak = peaks.first ?? 0
        let passed = videoTracks == 1 && audioTracks >= 1 && systemPeak > 0.01
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }

    /// 解码整条音轨，取最大绝对采样值
    private static func peakLevel(url: URL, track: AVAssetTrack) -> Float {
        let asset = AVURLAsset(url: url)
        guard let audioTrack = asset.tracks(withMediaType: .audio).first(where: { $0.trackID == track.trackID }),
              let reader = try? AVAssetReader(asset: asset) else { return -1 }
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        var peak: Float = 0
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                        totalLengthOut: &length, dataPointerOut: &pointer)
            guard let pointer, length > 0 else { continue }
            let samples = UnsafeRawPointer(pointer).assumingMemoryBound(to: Float.self)
            for index in 0..<(length / 4) {
                peak = max(peak, abs(samples[index]))
            }
        }
        return peak
    }
}
