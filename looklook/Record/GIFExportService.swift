import Foundation

/// GIF 导出的统一入口：默认流式编码器，可用 `LookLookLegacyGIFEncoder` 退回旧实现。
///
/// 旧实现按内存预算反推帧数，约 13 秒封顶；新实现边抽边写，时长不再受限。
enum GIFExportService {

    struct Options {
        var fps: Double
        var maxWidth: CGFloat
    }

    static var usesLegacyEncoder: Bool {
        UserDefaults.standard.bool(forKey: "LookLookLegacyGIFEncoder")
    }

    /// 返回实际写入的帧数
    static func export(source: URL, start: TimeInterval, end: TimeInterval,
                       to destination: URL, options: Options) async throws -> Int {
        if usesLegacyEncoder {
            var legacy = GIFExporter.Options()
            legacy.fps = options.fps
            legacy.maxWidth = options.maxWidth
            return try await GIFExporter.export(source: source, start: start, end: end,
                                                to: destination, options: legacy)
        }
        var stream = GIFStreamEncoder.Options()
        stream.fps = options.fps
        stream.maxWidth = options.maxWidth
        let report = try await GIFStreamEncoder.encode(source: source, start: start, end: end,
                                                       to: destination, options: stream)
        return report.writtenFrames
    }
}
