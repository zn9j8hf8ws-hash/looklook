#if SELFTEST
import CoreGraphics
import Foundation
import ImageIO

/// OCR 稳定性实验入口（只读本地图片，不抓屏）。
///
///   --ocr-soak <dir> <count> [accurate|fast]   连打量首调/尾部延迟/峰值/空结果
///   --ocr-timeout-test <dir>                   验证超时、取消，以及之后能否继续识别
///   --ocr-compare <dir>                        同一张图 accurate / fast 对照
///
/// 所有等待都用 RunLoop 泵，不阻塞主线程——否则主 actor 上的 Task 根本跑不起来，
/// 测出来的"超时耗时"其实是任务排队时间。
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

    /// 在保持主 runloop 运转的前提下等一个 async 结果
    private static func waitFor<T>(_ body: @escaping () async -> T) -> T {
        var value: T?
        Task { value = await body() }
        while value == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return value!
    }

    private static func images(in directory: URL) -> [CGImage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                                  includingPropertiesForKeys: nil))?
            .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
        return files.compactMap { file in
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
    }

    private static func imageFiles(in directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?
            .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    }

    // MARK: - 连打

    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 3 else {
            print("用法：--ocr-soak <fixtures> <count> [accurate|fast]")
            return 2
        }
        let directory = URL(fileURLWithPath: arguments[1])
        let count = Int(arguments[2]) ?? 50
        let accurate = arguments.count > 3 ? arguments[3] != "fast" : true
        let loaded = images(in: directory)
        guard !loaded.isEmpty else {
            print("FAIL: \(directory.path) 里没有可用图片")
            return 1
        }
        var options = OCROptions()
        options.accurate = accurate
        print("soak: 图片 \(loaded.count) 张，请求 \(count) 次，level=\(accurate ? "accurate" : "fast")")

        let baseline = footprint()
        var peak = baseline
        let sampler = DispatchSource.makeTimerSource(queue: .global())
        sampler.schedule(deadline: .now(), repeating: .milliseconds(50))
        sampler.setEventHandler { peak = max(peak, footprint()) }
        sampler.resume()

        var latencies: [Double] = []
        var failures = 0
        var empties = 0
        var hangs = 0
        let began = Date()

        for index in 0..<count {
            let image = loaded[index % loaded.count]
            let started = Date()
            var timedOut = false
            let outcome = waitFor { () -> Result<OCRResult, Error>? in
                do {
                    return .success(try await OCRService.recognize(image: image, options: options, timeout: 120))
                } catch {
                    return .failure(error)
                }
            }
            let elapsed = Date().timeIntervalSince(started)
            if elapsed > 119 { timedOut = true }
            if timedOut {
                hangs += 1
                print("hang: 第 \(index + 1) 次请求超过 120 s")
                break
            }
            switch outcome {
            case let .success(result):
                if result.lines.isEmpty { empties += 1 }
                latencies.append(elapsed)
            case let .failure(error):
                if let ocr = error as? OCRError, ocr.isEmptyResult {
                    empties += 1
                    latencies.append(elapsed)
                } else {
                    failures += 1
                    if failures == 1 { print("首次失败：\(error)（第 \(index + 1) 次）") }
                }
            case nil:
                failures += 1
            }
            if index < 3 || (index + 1) % 50 == 0 {
                print(String(format: "  #%d %.2fs 峰值 %.0fMB", index + 1, elapsed, Double(peak) / 1048576))
            }
        }
        sampler.cancel()

        let sorted = latencies.sorted()
        func percentile(_ p: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let position = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
            return sorted[position]
        }
        print(String(format: "soak: 完成 %d 次 失败 %d 空结果 %d 挂起 %d 首调 %.2fs 中位 %.3fs p95 %.3fs 最大 %.3fs 总耗时 %.1fs 峰值 %.0fMB",
                     latencies.count, failures, empties, hangs,
                     latencies.first ?? 0, percentile(0.5), percentile(0.95),
                     sorted.last ?? 0, Date().timeIntervalSince(began),
                     Double(peak) / 1048576))
        return hangs == 0 && failures == 0 ? 0 : 1
    }

    // MARK: - 超时与取消

    static func runTimeout(_ arguments: [String]) -> Int32 {
        let directory = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : "Tests/Fixtures/ocr")
        guard let image = images(in: directory).first else {
            print("FAIL: 没有可用图片")
            return 1
        }
        var problems: [String] = []

        // 1) 极短超时：必须很快返回 timedOut
        let began = Date()
        let firstError = waitFor { () -> Error? in
            do {
                _ = try await OCRService.recognize(image: image, timeout: 0.05)
                return nil
            } catch { return error }
        }
        let timeoutCost = Date().timeIntervalSince(began)
        let isTimeout = (firstError as? OCRError).map { if case .timedOut = $0 { return true } else { return false } } ?? false
        print(String(format: "  超时：%.2fs 返回 %@", timeoutCost, String(describing: firstError)))
        if !isTimeout { problems.append("短超时没有返回 timedOut") }
        if timeoutCost > 2.0 { problems.append("超时返回太慢（>2s）") }

        // 2) 超时之后马上再识别：必须正常
        let afterTimeout = waitFor { () -> Bool in
            guard let result = try? await OCRService.recognize(image: image, timeout: 30) else { return false }
            return !result.lines.isEmpty
        }
        print("  超时后继续识别：\(afterTimeout ? "正常" : "失败")")
        if !afterTimeout { problems.append("超时后无法继续识别") }

        // 3) 主动取消：必须返回 cancelled，且不连累下一次
        var cancelError: Error?
        let cancelTask = Task {
            do {
                _ = try await OCRService.recognize(image: image, timeout: 30)
            } catch { cancelError = error }
        }
        waitFor { try? await Task.sleep(nanoseconds: 20_000_000) }
        cancelTask.cancel()
        // 等它真的把错误写回来，别只让一次 CPU
        let deadline = Date().addingTimeInterval(5)
        while cancelError == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let isCancelled = (cancelError as? OCRError).map { if case .cancelled = $0 { return true } else { return false } } ?? false
        print("  取消返回：\(String(describing: cancelError))")
        if !isCancelled { problems.append("取消没有返回 cancelled") }

        let afterCancel = waitFor { () -> Bool in
            guard let result = try? await OCRService.recognize(image: image, timeout: 30) else { return false }
            return !result.lines.isEmpty
        }
        print("  取消后继续识别：\(afterCancel ? "正常" : "失败")")
        if !afterCancel { problems.append("取消后无法继续识别") }

        // 4) 连续 5 轮"超时 → 正常"，确认不越积越糟
        for round in 1...5 {
            waitFor { () -> Bool in
                _ = try? await OCRService.recognize(image: image, timeout: 0.02)
                return true
            }
            let ok = waitFor { () -> Bool in
                guard let result = try? await OCRService.recognize(image: image, timeout: 30) else { return false }
                return !result.lines.isEmpty
            }
            if !ok { problems.append("第 \(round) 轮超时后识别失败") }
        }

        print("ocr-timeout: 峰值 \(String(format: "%.0f", Double(footprint()) / 1048576))MB 问题 \(problems.count) 项 \(problems.isEmpty ? "PASS" : problems.joined(separator: " / "))")
        return problems.isEmpty ? 0 : 1
    }

    // MARK: - 档位对照

    static func runCompare(_ arguments: [String]) -> Int32 {
        let directory = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : "Tests/Fixtures/ocr")
        let files = imageFiles(in: directory)
        guard !files.isEmpty else {
            print("FAIL: 目录里没有图片")
            return 1
        }
        var fastMisses = 0
        for file in files {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            var accurateOptions = OCROptions()
            accurateOptions.accurate = true
            var fastOptions = OCROptions()
            fastOptions.accurate = false

            let accurateBegan = Date()
            let accurate = waitFor { try? await OCRService.recognize(image: image, options: accurateOptions) }
            let accurateCost = Date().timeIntervalSince(accurateBegan)
            let fastBegan = Date()
            let fast = waitFor { try? await OCRService.recognize(image: image, options: fastOptions) }
            let fastCost = Date().timeIntervalSince(fastBegan)

            let accurateText = accurate?.text.count ?? 0
            let fastText = fast?.text.count ?? 0
            let verdict: String
            if accurateText == 0 && fastText == 0 {
                verdict = "本来没字"
            } else if fastText == 0 {
                verdict = "fast 漏检"
                fastMisses += 1
            } else if fastText < accurateText / 2 {
                verdict = "fast 明显少字"
                fastMisses += 1
            } else {
                verdict = "两档相当"
            }
            print(String(format: "%@：accurate %d 字 %.2fs / fast %d 字 %.2fs → %@",
                         file.lastPathComponent, accurateText, accurateCost, fastText, fastCost, verdict))
        }
        print("ocr-compare: fast 漏检/少字 \(fastMisses) 张")
        return 0
    }
}
#endif
