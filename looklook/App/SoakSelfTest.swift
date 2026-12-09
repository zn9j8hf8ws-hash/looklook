import AppKit
import CoreGraphics
import CoreImage
import Darwin
import ScreenCaptureKit

/// `--selftest-soak <dir> [分钟]`：耐久测试。
///
/// 在同一个进程里反复跑「截图 → OCR → 长图拼接 → 钉图 → 录 6 秒 → 收掉」，
/// 每秒采一次 RSS / CPU / 主线程定时器抖动，输出 CSV 和一份小结。
/// 目的不是验功能，是看长时间运行下内存、CPU、磁盘和卡顿会不会漂。
enum SoakSelfTest {

    /// 当前进程常驻内存（MB）
    private static func rssMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Double(info.resident_size) / 1024 / 1024
    }

    /// 进程累计 CPU 秒数
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func directoryMB(_ url: URL) -> Double {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: Set(keys))
            total += values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0
        }
        return Double(total) / 1024 / 1024
    }

    /// 主线程定时器抖动：录每分钟的 95 分位与最大值（毫秒）
    private final class Ticker {
        private var timer: Timer?
        private var last = Date()
        private(set) var deltas: [Double] = []

        func start() {
            last = Date()
            let item = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                let now = Date()
                self.deltas.append(now.timeIntervalSince(self.last) * 1000)
                self.last = now
            }
            RunLoop.main.add(item, forMode: .common)
            timer = item
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        func drain() -> (p95: Double, max: Double, frames: Int) {
            guard !deltas.isEmpty else { return (0, 0, 0) }
            let sorted = deltas.sorted()
            let index = min(sorted.count - 1, Int(Double(sorted.count) * 0.95))
            let value = (sorted[index], sorted[sorted.count - 1], sorted.count)
            deltas.removeAll(keepingCapacity: true)
            return value
        }
    }

    private static func pump(seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private static func wait<T>(_ operation: @escaping () async throws -> T) -> T? {
        let semaphore = DispatchSemaphore(value: 0)
        var output: T?
        Task {
            output = try? await operation()
            semaphore.signal()
        }
        while semaphore.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return output
    }

    private static func crop(_ image: CGImage, x: Int, y: Int, width: Int, height: Int) -> CGImage? {
        let rect = CGRect(x: x, y: y, width: width, height: height).intersection(
            CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard rect.width >= 2, rect.height >= 2 else { return nil }
        return image.cropping(to: rect)
    }

    static func run(directory: String, minutes: Double, stages only: Set<String> = ["all"]) -> Int32 {
        func active(_ name: String) -> Bool { only.contains("all") || only.contains(name) }
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let csvURL = dir.appendingPathComponent("soak.csv")
        let mdURL = dir.appendingPathComponent("soak.md")
        let work = dir.appendingPathComponent("work")
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }

        return MainActor.assumeIsolated {
            var lines: [String] = []
            lines.append("t_sec,rss_mb,cpu_percent,dirkb,jitter_p95_ms,jitter_max_ms,cycle,stage")
            var rows = lines
            var peakRSS = 0.0
            var cycle = 0
            var lastCPU = cpuSeconds()
            var lastSample = Date()
            var stage = "idle"
            var stages: [(String, Double, Double)] = []   // 名称、累计耗时、最慢一次

            func record(stageName: String, seconds: TimeInterval) {
                stages.append((stageName, seconds, 0))
            }

            // 隔离测试时只抓一次图当素材，避免把截图阶段的开销算进被测阶段
            let baselineImage = wait { try await ScreenCapturer.captureAllDisplays() }?.displays.first?.image

            let ticker = Ticker()
            ticker.start()
            let started = Date()
            let deadline = started.addingTimeInterval(minutes * 60)

            while Date() < deadline {
                cycle += 1
                var screenImage: CGImage?
                // 每轮必须有独立的 autorelease 池：正式应用每轮事件循环都会排空，
                // 这个循环不在事件里，不手动包池会把 43MB 的截图一直攒到进程退出
                autoreleasepool {

                // ① 截图
                stage = "capture"
                let captureStart = Date()
                if active("capture") {
                let result = wait { try await ScreenCapturer.captureAllDisplays() }
                screenImage = result?.displays.first?.image ?? baselineImage
                if let image = screenImage {
                    let url = work.appendingPathComponent("shot-\(cycle % 3).png")
                    _ = try? ImageEncoder.write(image, to: url, format: .png)
                }
                }
                record(stageName: "capture", seconds: Date().timeIntervalSince(captureStart))

                // ② OCR（裁一块，避免整屏识别把时间全吃掉）
                stage = "ocr"
                let ocrStart = Date()
                if active("ocr"), let image = screenImage, let patch = crop(image, x: image.width / 6, y: image.height / 6,
                                                              width: 900, height: 600) {
                    _ = wait { try await VisionOCRProvider(qos: .utility).recognize(image: patch, options: OCROptions()) }
                }
                record(stageName: "ocr", seconds: Date().timeIntervalSince(ocrStart))

                // ③ 长图：一块画布反复追加与渲染
                stage = "scroll"
                let scrollStart = Date()
                if active("scroll"), let image = screenImage, let frame = crop(image, x: 100, y: 100, width: 900, height: 600) {
                    let canvas = ScrollCanvas()
                    canvas.start(with: frame, scale: 2)
                    for step in 0..<24 {
                        if let shifted = crop(image, x: 100 + step * 3, y: 100 + step * 18,
                                              width: 900, height: 600) {
                            canvas.add(shifted)
                        }
                    }
                    _ = canvas.render(range: 0..<canvas.height)
                    canvas.discardSpills()
                }
                record(stageName: "scroll", seconds: Date().timeIntervalSince(scrollStart))

                // ④ 钉图：5 张，贴完立刻关
                stage = "pin"
                let pinStart = Date()
                if active("pin"), let image = screenImage, let patch = crop(image, x: 200, y: 200, width: 800, height: 500) {
                    for index in 0..<5 {
                        PinManager.shared.pin(image: patch,
                                              pointSize: CGSize(width: 300, height: 190),
                                              at: CGPoint(x: 300 + index * 40, y: 400 + index * 30))
                    }
                    pump(seconds: 0.3)
                    PinManager.shared.closeAll()
                }
                record(stageName: "pin", seconds: Date().timeIntervalSince(pinStart))

                // ⑤ 录 6 秒再封盘
                stage = "record"
                let recordStart = Date()
                let url = work.appendingPathComponent("clip-\(cycle % 2).mp4")
                if active("record") {
                try? FileManager.default.removeItem(at: url)
                let content = wait { try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
                if let display = content?.displays.first {
                    let session = RecordingSession(region: CGRect(x: 240, y: 340, width: 640, height: 400),
                                                   display: display,
                                                   outputURL: url,
                                                   audio: .silent,
                                                   options: .init(showCursor: false, clickHighlight: false))
                    session.scale = NSScreen.main?.backingScaleFactor ?? 2
                    let startedRecording = wait { try await session.start(excluding: []) }
                    _ = startedRecording
                    pump(seconds: 6)
                    var finished = false
                    session.finish { _ in finished = true }
                    let waitUntil = Date().addingTimeInterval(20)
                    while !finished, Date() < waitUntil { pump(seconds: 0.1) }
                }
                }
                record(stageName: "record", seconds: Date().timeIntervalSince(recordStart))

                }

                // ⑥ 采样
                let now = Date()
                let cpuDelta = cpuSeconds() - lastCPU
                let wall = now.timeIntervalSince(lastSample)
                let cpuPercent = wall > 0 ? max(0, cpuDelta / wall * 100) : 0
                let rss = rssMB()
                peakRSS = max(peakRSS, rss)
                let jitter = ticker.drain()
                rows.append(String(format: "%.1f,%.1f,%.1f,%.0f,%.1f,%.1f,%d,%@",
                                   now.timeIntervalSince(started), rss, cpuPercent,
                                   directoryMB(work), jitter.p95, jitter.max, cycle, stage))
                lastCPU = cpuSeconds()
                lastSample = now

                if !only.contains("all") || Int(now.timeIntervalSince(started)) % 60 < 12 {
                    print(String(format: "[%4.0fs] rss=%.1fMB cpu=%.1f%% 抖动p95=%.1fms 慢一帧=%.0fms dir=%.0fMB",
                                 now.timeIntervalSince(started), rss, cpuPercent,
                                 jitter.p95, jitter.max, directoryMB(work)))
                    fflush(stdout)
                }
            }

            // 收尾：清空工作目录后再静置 60 秒，看内存能不能落回去
            ticker.stop()
            try? FileManager.default.removeItem(at: work)
            try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let idleStart = Date()
            var idleRows: [String] = []
            var idleRSS: [Double] = []
            ticker.start()
            while Date().timeIntervalSince(idleStart) < 60 {
                pump(seconds: 1)
                let rss = rssMB()
                idleRSS.append(rss)
                let jitter = ticker.drain()
                idleRows.append(String(format: "%.1f,%.1f,0,%.0f,%.1f,%.1f,0,idle",
                                       Date().timeIntervalSince(started), rss, directoryMB(work),
                                       jitter.p95, jitter.max))
            }
            ticker.stop()

            // 汇总
            func stats(_ name: String) -> (count: Int, total: Double, slowest: Double) {
                let items = stages.filter { $0.0 == name }
                return (items.count, items.map(\.1).reduce(0, +), items.map(\.1).max() ?? 0)
            }

            var report: [String] = []
            report.append("# 耐久测试（\(Int(minutes)) 分钟）")
            report.append("")
            report.append("- 全程 \(cycle) 轮循环，每轮：截图 → OCR → 长图拼接 → 5 张钉图 → 录 6 秒")
            report.append(String(format: "- 内存：起始 %.1f MB，结束 %.1f MB，峰值 %.1f MB", 
                                 Double(rows.count > 1 ? Double(rows[1].split(separator: ",")[1]) ?? 0 : 0),
                                 rssMB(), peakRSS))
            report.append(String(format: "- 静置 60 秒后：%.1f MB（最低 %.1f，最高 %.1f）",
                                 idleRSS.last ?? 0, idleRSS.min() ?? 0, idleRSS.max() ?? 0))
            for name in ["capture", "ocr", "scroll", "pin", "record"] {
                let item = stats(name)
                guard item.count > 0 else { continue }
                report.append(String(format: "- %@：%d 次，合计 %.1f 秒，平均 %.0f ms，最慢 %.0f ms",
                                     name, item.count, item.total, item.total / Double(item.count) * 1000,
                                     item.slowest * 1000))
            }
            let idleAverage = idleRSS.isEmpty ? 0 : idleRSS.reduce(0, +) / Double(idleRSS.count)
            report.append(String(format: "- 静置期间平均值：%.1f MB", idleAverage))

            let csv = ([rows.first ?? ""] + rows.dropFirst() + idleRows).joined(separator: "\n")
            try? csv.write(to: csvURL, atomically: true, encoding: .utf8)
            try? report.joined(separator: "\n").write(to: mdURL, atomically: true, encoding: .utf8)
            print(report.joined(separator: "\n"))
            return 0
        }
    }
}
