import AVFoundation
import Foundation

/// 麦克风采集：独立 AVCaptureSession，和系统声音各走一条轨。
///
/// 之所以不用 ScreenCaptureKit 的 `captureMicrophone`：那一路会把麦克风混进系统声音的
/// 同一个音频流里，两个开关就没法独立了。
final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {

    /// 每收到一帧就回调（后台队列）
    var onBuffer: ((CMSampleBuffer) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.looklook.mic")
    private let output = AVCaptureAudioDataOutput()
    /// 采样缓冲回调的 delegate 是弱引用，必须自己拿住
    private var channelCount = 1

    static var authorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestAccess(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    /// 配置设备并读出声声道数；不会开始采集
    func prepare() throws -> Int {
        guard let device = AVCaptureDevice.default(for: .audio) else {
            throw RecorderError.microphoneUnavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw RecorderError.microphoneUnavailable
        }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw RecorderError.microphoneUnavailable
        }
        output.setSampleBufferDelegate(self, queue: queue)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        session.addOutput(output)
        session.commitConfiguration()
        channelCount = max(1, output.connection(with: .audio)?.audioChannels.count ?? 1)
        return channelCount
    }

    func start() {
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        onBuffer?(sampleBuffer)
    }
}
