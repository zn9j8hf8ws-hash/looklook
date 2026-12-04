import AVFoundation
import Foundation

/// 录后裁剪：按时间区间重新导出一份 mp4。
///
/// 用 `AVAssetExportSession` 重编码而不是 passthrough：录制的关键帧间隔是 60 帧（2 秒），
/// passthrough 只能切在关键帧上，短片段会被切掉一大截。重编码是按帧精确的，代价是耗时。
enum VideoTrimmer {

    enum TrimError: LocalizedError {
        case emptyRange
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .emptyRange: return "裁剪区间太短。"
            case let .exportFailed(reason): return "导出失败：\(reason)"
            }
        }
    }

    /// 把用户拖出来的起止点夹到合法范围：最少 0.3 秒，且不超出素材
    static func clampedRange(start: TimeInterval, end: TimeInterval, duration: TimeInterval) -> CMTimeRange? {
        guard duration > 0 else { return nil }
        let lower = max(0, min(start, duration))
        let upper = max(0, min(end, duration))
        guard upper - lower >= 0.3 else { return nil }
        return CMTimeRange(start: CMTime(seconds: lower, preferredTimescale: 600),
                           duration: CMTime(seconds: upper - lower, preferredTimescale: 600))
    }

    static func export(source: URL, range: CMTimeRange, to destination: URL,
                       completion: @escaping (Result<URL, Error>) -> Void) {
        try? FileManager.default.removeItem(at: destination)
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            completion(.failure(TrimError.exportFailed("无法创建导出会话")))
            return
        }
        session.outputURL = destination
        session.outputFileType = .mp4
        session.timeRange = range
        session.shouldOptimizeForNetworkUse = true

        session.exportAsynchronously {
            DispatchQueue.main.async {
                switch session.status {
                case .completed:
                    completion(.success(destination))
                case .cancelled:
                    completion(.failure(TrimError.exportFailed("已取消")))
                default:
                    completion(.failure(TrimError.exportFailed(session.error?.localizedDescription ?? "未知原因")))
                }
            }
        }
    }
}
