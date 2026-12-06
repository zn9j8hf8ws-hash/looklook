#if SELFTEST
import AVFoundation
import CoreGraphics
import Foundation

/// 流式 GIF 编码原型的测量与核验入口。
///
///   --gif-stream <src> <out> <start> <dur> [fps] [w]      编码并报帧数/体积/峰值内存/耗时
///   --gif-stream-verify <gif> <src> <start> <fps> [w]     解码回来与源帧逐像素比对
enum GIFStreamSelfTest {

    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 5 else {
            print("用法：--gif-stream <src> <out> <start> <dur> [fps] [w]")
            return 2
        }
        let source = URL(fileURLWithPath: arguments[1])
        let output = URL(fileURLWithPath: arguments[2])
        let start = Double(arguments[3]) ?? 0
        let duration = Double(arguments[4]) ?? 0
        var options = GIFStreamEncoder.Options()
        if arguments.count > 5 { options.fps = Double(arguments[5]) ?? 10 }
        if arguments.count > 6 { options.maxWidth = CGFloat(Double(arguments[6]) ?? 720) }

        let baseline = footprint()
        var peak = baseline
        let sampler = DispatchSource.makeTimerSource(queue: .global())
        sampler.schedule(deadline: .now(), repeating: .milliseconds(50))
        sampler.setEventHandler { peak = max(peak, footprint()) }
        sampler.resume()

        var report: GIFStreamEncoder.Report?
        var failure: String?
        var done = false
        Task {
            do {
                report = try await GIFStreamEncoder.encode(source: source, start: start,
                                                           end: start + duration,
                                                           to: output, options: options)
            } catch {
                failure = error.localizedDescription
            }
            done = true
        }
        let began = Date()
        while !done && Date().timeIntervalSince(began) < 1800 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        sampler.cancel()
        peak = max(peak, footprint())

        guard let report, failure == nil else {
            print("baseline: src=\(source.lastPathComponent) dur=\(duration)s result=fail error=\(failure ?? "超时")")
            return 1
        }
        let line = "stream: src=\(source.lastPathComponent) dur=\(duration)s fps=\(options.fps) w=\(Int(options.maxWidth)) "
            + "srcFrames=\(report.sourceFrames) written=\(report.writtenFrames) merged=\(report.mergedFrames) "
            + "bytes=\(report.bytes) peakMB=\(String(format: "%.1f", Double(peak) / 1048576)) "
            + "baseMB=\(String(format: "%.1f", Double(baseline) / 1048576)) "
            + "elapsed=\(String(format: "%.1f", report.elapsed))s result=ok"
        print(line)
        return 0
    }

    /// `--gif-export <src> <out> <start> <dur> [fps] [w]`：走产品分派路径，用来验证开关两侧
    static func runService(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 5 else {
            print("用法：--gif-export <src> <out> <start> <dur> [fps] [w]")
            return 2
        }
        let source = URL(fileURLWithPath: arguments[1])
        let output = URL(fileURLWithPath: arguments[2])
        let start = Double(arguments[3]) ?? 0
        let duration = Double(arguments[4]) ?? 0
        let fps = arguments.count > 5 ? (Double(arguments[5]) ?? 10) : 10
        let width = arguments.count > 6 ? CGFloat(Double(arguments[6]) ?? 720) : 720
        let options = GIFExportService.Options(fps: fps, maxWidth: width)
        var frames = -1
        var failure: String?
        var done = false
        Task {
            do {
                frames = try await GIFExportService.export(source: source, start: start,
                                                            end: start + duration,
                                                            to: output, options: options)
            } catch {
                failure = error.localizedDescription
            }
            done = true
        }
        let began = Date()
        while !done && Date().timeIntervalSince(began) < 900 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        if let failure {
            print("gif-export: legacy=\(GIFExportService.usesLegacyEncoder) result=fail error=\(failure)")
            return 1
        }
        print("gif-export: legacy=\(GIFExportService.usesLegacyEncoder) frames=\(frames) result=ok")
        return 0
    }

    static func verify(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 5 else {
            print("用法：--gif-stream-verify <gif> <src> <start> <fps> [w]")
            return 2
        }
        let gifURL = URL(fileURLWithPath: arguments[1])
        let sourceURL = URL(fileURLWithPath: arguments[2])
        let start = Double(arguments[3]) ?? 0
        let fps = Double(arguments[4]) ?? 10
        let width = arguments.count > 5 ? CGFloat(Double(arguments[5]) ?? 720) : 720

        guard let imageSource = CGImageSourceCreateWithURL(gifURL as CFURL, nil) else {
            print("FAIL: 读不到 GIF")
            return 1
        }
        let count = CGImageSourceGetCount(imageSource)
        var loop = -1
        var delays: [Double] = []
        if let properties = CGImageSourceCopyProperties(imageSource, nil) as? [CFString: Any],
           let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            loop = gif[kCGImagePropertyGIFLoopCount] as? Int ?? -1
        }
        for index in 0..<count {
            if let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any],
               let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any],
               let delay = gif[kCGImagePropertyGIFDelayTime] as? Double {
                delays.append(delay)
            }
        }

        let asset = AVURLAsset(url: sourceURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: width, height: 0)

        var frameWidth = 0, frameHeight = 0
        var diffs: [Double] = []
        var flippedIsBetter = 0
        // 逐帧叠加到同一块画布上（O(n)），避免每帧从头重放
        var canvas: [UInt8] = []
        for index in 0..<count {
            guard let gifFrame = CGImageSourceCreateImageAtIndex(imageSource, index, nil) else { continue }
            if index == 0 {
                frameWidth = gifFrame.width
                frameHeight = gifFrame.height
                canvas = [UInt8](repeating: 0, count: frameWidth * frameHeight * 4)
            }
            guard !canvas.isEmpty else { continue }
            draw(gifFrame, into: &canvas, width: frameWidth, height: frameHeight)
            let time = start + Double(index) / fps
            let cmTime = CMTime(seconds: time, preferredTimescale: 600)
            guard let sourceFrame = try? generator.copyCGImage(at: cmTime, actualTime: nil) else { continue }
            let upright = meanDifference(canvas, sourceFrame, width: frameWidth, height: frameHeight, flip: false)
            let flipped = meanDifference(canvas, sourceFrame, width: frameWidth, height: frameHeight, flip: true)
            if flipped < upright { flippedIsBetter += 1 }
            diffs.append(min(upright, flipped))
        }
        guard !diffs.isEmpty else {
            print("FAIL: 没有可比对的帧")
            return 1
        }
        let mean = diffs.reduce(0, +) / Double(diffs.count)
        let worst = diffs.max() ?? 0
        var totalDelay = delays.reduce(0, +)
        if delays.isEmpty { totalDelay = 0 }
        print("verify: frames=\(count) loop=\(loop) size=\(frameWidth)x\(frameHeight) "
              + "meanDiff=\(String(format: "%.2f", mean))/255 worst=\(String(format: "%.2f", worst)) "
              + "flippedBetter=\(flippedIsBetter)/\(diffs.count) totalDelay=\(String(format: "%.2f", totalDelay))s")
        return mean < 8 ? 0 : 1
    }

    private static func draw(_ image: CGImage, into canvas: inout [UInt8], width: Int, height: Int) {
        canvas.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private static func meanDifference(_ canvas: [UInt8], _ image: CGImage,
                                       width: Int, height: Int, flip: Bool) -> Double {
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        buffer.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            if flip {
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: 1, y: -1)
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var sum = 0.0
        var count = 0
        for i in stride(from: 0, to: buffer.count, by: 4) {
            sum += Double(abs(Int(canvas[i]) - Int(buffer[i])))
            sum += Double(abs(Int(canvas[i + 1]) - Int(buffer[i + 1])))
            sum += Double(abs(Int(canvas[i + 2]) - Int(buffer[i + 2])))
            count += 3
        }
        return count > 0 ? sum / Double(count) : 0
    }
}
#endif
