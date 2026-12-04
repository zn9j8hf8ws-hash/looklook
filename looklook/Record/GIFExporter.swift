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

        static let `default` = Options()
    }

    enum ExportError: LocalizedError {
        case emptyRange
        case noFrames
        case destinationFailed

        var errorDescription: String? {
            switch self {
            case .emptyRange: return "导出区间为空。"
            case .noFrames: return "这段视频抽不到画面，无法导出 GIF。"
            case .destinationFailed: return "GIF 写入失败。"
            }
        }
    }

    /// 抽帧并写 GIF，返回实际写入的帧数
    static func export(source: URL, start: TimeInterval, end: TimeInterval,
                       to destination: URL, options: Options = .default) async throws -> Int {
        guard end - start >= 0.1, options.fps > 0 else { throw ExportError.emptyRange }

        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let step = 1.0 / options.fps
        var times: [CMTime] = []
        var t = start
        while t < end - 0.001 {
            times.append(CMTime(seconds: t, preferredTimescale: 600))
            t += step
        }
        guard !times.isEmpty else { throw ExportError.emptyRange }

        var frames: [CGImage] = []
        frames.reserveCapacity(times.count)
        for time in times {
            if let image = try? await generator.image(at: time).image {
                frames.append(scaled(image, maxWidth: options.maxWidth))
            }
        }
        guard !frames.isEmpty else { throw ExportError.noFrames }

        try? FileManager.default.removeItem(at: destination)
        guard let destinationRef = CGImageDestinationCreateWithURL(
            destination as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
            throw ExportError.destinationFailed
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: options.loopCount]
        ]
        CGImageDestinationSetProperties(destinationRef, fileProperties as CFDictionary)

        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: step,
                kCGImagePropertyGIFUnclampedDelayTime: step
            ]
        ]
        for frame in frames {
            CGImageDestinationAddImage(destinationRef, frame, frameProperties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destinationRef) else { throw ExportError.destinationFailed }
        return frames.count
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
