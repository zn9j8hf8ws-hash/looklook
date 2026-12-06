import CoreGraphics
import Foundation

/// OCR 请求的对外入口：负责超时与取消，识别本身仍由 `OCRProvider` 完成。
///
/// 这里不做进程隔离。Vision 不支持中途打断，所以超时的语义是"不再等它"：
/// 底层的 `VNImageRequestHandler.perform` 会自己跑完，结果被丢弃；
/// 调用方拿到的错误一定是 `timedOut`/`cancelled` 之一，不会拿到半截结果。
///
/// 实现用一次性 continuation + 定时器，而不是 TaskGroup：TaskGroup 退出时会等所有子任务，
/// 子任务又在等 Vision 跑完，结果"超时"要等识别结束才返回（实测 0.05 s 超时拖成 0.45 s）。
enum OCRService {

    static let defaultTimeout: TimeInterval = 30

    static func recognize(image: CGImage, options: OCROptions = OCROptions(),
                          timeout: TimeInterval = defaultTimeout) async throws -> OCRResult {
        let request = PendingOCRRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<OCRResult, Error>) in
                request.attach(continuation)
                let worker = Task.detached(priority: .userInitiated) {
                    do {
                        let result = try await VisionOCRProvider().recognize(image: image, options: options)
                        request.finish(.success(result))
                    } catch {
                        request.finish(.failure(error))
                    }
                }
                request.setWorker(worker)
                DispatchQueue.global().asyncAfter(deadline: .now() + max(0.001, timeout)) {
                    request.finish(.failure(OCRError.timedOut))
                }
            }
        } onCancel: {
            request.finish(.failure(OCRError.cancelled))
        }
    }

    /// 一次请求的状态：保证 continuation 只 resume 一次，晚到的结果直接丢掉。
    private final class PendingOCRRequest {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<OCRResult, Error>?
        private var worker: Task<Void, Never>?
        private var finished = false

        func attach(_ continuation: CheckedContinuation<OCRResult, Error>) {
            lock.lock()
            if finished {
                lock.unlock()
                continuation.resume(throwing: OCRError.cancelled)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func setWorker(_ worker: Task<Void, Never>) {
            lock.lock()
            self.worker = worker
            let alreadyFinished = finished
            lock.unlock()
            if alreadyFinished { worker.cancel() }
        }

        func finish(_ result: Result<OCRResult, Error>) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let continuation = self.continuation
            self.continuation = nil
            let worker = self.worker
            lock.unlock()

            if case .failure = result { worker?.cancel() }
            continuation?.resume(with: result)
        }
    }
}
