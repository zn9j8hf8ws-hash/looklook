import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 把录制出来的 mp4 转成 GIF：ImageIO 原生写，不引第三方库。
///
/// 只做一件事：按固定帧率抽帧、等比缩到最大宽度、写成循环 GIF。
/// 不做调色板优化、不做区域裁剪——GIF 是给聊天窗口用的，够小够能看就行。
enum GIFExporter {

    struct Options {
        /// 抽帧帧率。GIF 体积对帧率最敏感，10 帧/秒在录屏上不会有明显卡顿感
        var fps: Double = 10
        /// 输出最大宽度（像素）。超过就等比缩，避免几 MB 的庞然大物
        var maxWidth: CGFloat = 720
        /// 循环次数，0 = 无限循环
        var loopCount: Int = 0
        /// 单次导出的内存预算（字节）。实测 ImageIO 的 GIF 目标会把每帧都留在内存里
        /// （同一张 1440×900 的图加 600 次峰值 5.4GB），所以只能按预算反推帧数上限。
        var frameByteBudget: Int = 512 * 1024 * 1024

        static let `default` = Options()
    }

    enum ExportError: LocalizedError {
        case emptyRange
        case noFrames
        case destinationFailed
        case tooLong(seconds: Double)

        var errorDescription: String? {
            switch self {
            case .emptyRange: return "导出区间为空。"
            case .noFrames: return "这段视频抽不到画面，无法导出 GIF。"
            case .destinationFailed: return "GIF 写入失败。"
            case .tooLong(let seconds):
                return "这段太长，GIF 最多约 \(Int(seconds)) 秒（超过就改用 MP4），请缩短导出区间。"
            }
        }
    }

    /// 抽帧并写 GIF，返回实际写入的帧数。
    ///
    /// 边抽边写，不在内存里攒整段帧（60 秒 × 10fps × 720 宽 ≈ 700MB，5 分钟会直接被系统杀掉）。
    static func export(source: URL, start: TimeInterval, end: TimeInterval,
                       to destination: URL, options: Options = .default) async throws -> Int {
        guard end - start >= 0.1, options.fps > 0 else { throw ExportError.emptyRange }

        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        // 直接按目标宽度抽帧：ImageIO 的 GIF 目标会把每帧原尺寸留在内存里，
        // 如果先抽原图再缩，留下的仍是那位大图（实测 250 帧 1440×900 要 955MB）
        generator.maximumSize = CGSize(width: options.maxWidth, height: 0)

        let step = 1.0 / options.fps
        var times: [CMTime] = []
        var t = start
        while t < end - 0.001 {
            times.append(CMTime(seconds: t, preferredTimescale: 600))
            t += step
        }
        guard !times.isEmpty else { throw ExportError.emptyRange }

        // 按「缩放后的帧有多大」算这次能撑多少帧，超了就早点拒绝，别等内存炸掉
        let allowedFrames = await frameLimit(asset: asset, options: options)
        if times.count > allowedFrames {
            throw ExportError.tooLong(seconds: Double(allowedFrames) / options.fps)
        }

        try? FileManager.default.removeItem(at: destination)
        // 第二参数只是容量提示，实际写多少帧由循环决定
        guard let destinationRef = CGImageDestinationCreateWithURL(
            destination as CFURL, UTType.gif.identifier as CFString, times.count, nil) else {
            throw ExportError.destinationFailed
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: options.loopCount]
        ]
        CGImageDestinationSetProperties(destinationRef, fileProperties as CFDictionary)

        var written = 0
        // 抽帧失败时不静默丢时间：把这一格的时间顺延到下一张上，GIF 总时长才对得上
        var carriedDelay = 0.0
        for time in times {
            guard let image = try? await generator.image(at: time).image else {
                carriedDelay += step
                continue
            }
            let delay = step + carriedDelay
            carriedDelay = 0
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay
                ]
            ]
            CGImageDestinationAddImage(destinationRef, scaled(image, maxWidth: options.maxWidth),
                                       frameProperties as CFDictionary)
            written += 1
        }

        guard written > 0 else { throw ExportError.noFrames }
        guard CGImageDestinationFinalize(destinationRef) else {
            try? FileManager.default.removeItem(at: destination)
            throw ExportError.destinationFailed
        }
        return written
    }

    /// 预算能容纳多少帧：按缩放后的 RGBA 字节数算，至少 10 帧
    private static func frameLimit(asset: AVURLAsset, options: Options) async -> Int {
        var pixelWidth = options.maxWidth
        var pixelHeight = options.maxWidth
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize) {
            let scale = min(1, options.maxWidth / max(1, size.width))
            pixelWidth = max(1, (size.width * scale).rounded())
            pixelHeight = max(1, (size.height * scale).rounded())
        }
        // 实测每帧峰值 ≈ 3 倍 RGBA（ImageIO 目标里还留源图与转换缓冲）：
        // 640×400 跑 300 帧峰值 899MB，1440×900 跑 250 帧峰值 955MB
        let bytesPerFrame = max(1, Int(pixelWidth * pixelHeight * 4 * 3))
        return max(10, options.frameByteBudget / bytesPerFrame)
    }

    /// 等比缩到最大宽度；本来就够小就原样返回
    static func scaled(_ image: CGImage, maxWidth: CGFloat) -> CGImage {
        let width = CGFloat(image.width)
        guard width > maxWidth, maxWidth > 1 else { return image }
        let scale = maxWidth / width
        let height = max(1, (CGFloat(image.height) * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(maxWidth.rounded()), height: Int(height),
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(Int(maxWidth.rounded())), height: height))
        return context.makeImage() ?? image
    }
}
