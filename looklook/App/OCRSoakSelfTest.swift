#if SELFTEST
import CoreGraphics
import Foundation
import ImageIO

/// `--ocr-soak <fixtures> <count> [accurate|fast]`
///
/// P2 第 0 步：在**当前进程内**连打 N 次识别，量首调用、尾部延迟、峰值内存和挂起次数。
/// 只读本地图片，不抓屏。
enum OCRSoakSelfTest {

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
        guard arguments.count >= 3 else {
            print("用法：--ocr-soak <fixtures> <count> [accurate|fast]")
            return 2
        }
        let directory = URL(fileURLWithPath: arguments[1])
        let count = Int(arguments[2]) ?? 50
        let accurate = arguments.count > 3 ? arguments[3] != "fast" : true

        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                                  includingPropertiesForKeys: nil))?
            .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        var images: [CGImage] = []
        for file in files {
            if let source = CGImageSourceCreateWithURL(file as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                images.append(image)
            }
        }
        guard !images.isEmpty else {
            print("FAIL: \(directory.path) 里没有可用图片")
            return 1
        }

        print("soak: 图片 \(images.count) 张，请求 \(count) 次，level=\(accurate ? "accurate" : "fast")，macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

        let provider = VisionOCRProvider()
        var options = OCROptions()
        options.accurate = accurate

        let baseline = footprint()
        var peak = baseline
        let sampler = DispatchSource.makeTimerSource(queue: .global())
        sampler.schedule(deadline: .now(), repeating: .milliseconds(50))
        sampler.setEventHandler { peak = max(peak, footprint()) }
        sampler.resume()

        var latencies: [Double] = []
        var failures = 0
        var hangs = 0
        let began = Date()

        for index in 0..<count {
            let image = images[index % images.count]
            let started = Date()
            var elapsed: Double?
            var failed = false
            let semaphore = DispatchSemaphore(value: 0)
            Task {
                do {
                    _ = try await provider.recognize(image: image, options: options)
                } catch {
                    failed = true
                    if failures == 0 { print("首次失败：\(error)（第 \(index + 1) 次）") }
                }
                elapsed = Date().timeIntervalSince(started)
                semaphore.signal()
            }
            // 单次超过 120 秒就判定为挂起，不无限等
            if semaphore.wait(timeout: .now() + 120) == .timedOut {
                hangs += 1
                print("hang: 第 \(index + 1) 次请求超过 120 s")
                break
            }
            if failed { failures += 1 }
            if let elapsed { latencies.append(elapsed) }
            if index < 3 || (index + 1) % 50 == 0 {
                print("  #\(index + 1) \(String(format: "%.2f", elapsed ?? 0))s 峰值 \(String(format: "%.0f", Double(peak) / 1048576))MB")
            }
        }
        sampler.cancel()

        let sorted = latencies.sorted()
        func percentile(_ p: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let position = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
            return sorted[position]
        }
        print(String(format: "soak: 完成 %d 次 失败 %d 挂起 %d 首调 %.2fs 中位 %.3fs p95 %.3fs 最大 %.3fs 总耗时 %.1fs 峰值 %.0fMB",
                     latencies.count, failures, hangs,
                     latencies.first ?? 0, percentile(0.5), percentile(0.95),
                     sorted.last ?? 0, Date().timeIntervalSince(began),
                     Double(peak) / 1048576))
        return hangs == 0 && failures == 0 ? 0 : 1
    }
}
#endif
