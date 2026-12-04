import AppKit
import CoreGraphics

/// `--selftest-scroll-perf`：量真机尺寸（2200×1910 像素）下每接一帧的耗时。
///
/// 用于盯住长截图的性能回归：追加应当是毫秒级（条带 + 拷贝），整图合成只在收尾做一次。
enum ScrollPerfSelfTest {

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let width = 2200, frameHeight = 1910
        // 素材用项目里的伪文字页：等距横纹/大色块会产出大量等价解，量不出真实行为
        let page = ScrollTestPage.render(width: width, height: 12000)
        let canvas = ScrollCanvas()
        guard let first = page.cropping(to: CGRect(x: 0, y: 0, width: width, height: frameHeight)) else {
            print("FAIL: 素材裁剪失败")
            return 1
        }
        canvas.start(with: first, scale: 2)

        var lines: [String] = ["# 长截图性能（\(width)×\(frameHeight) 像素/帧）", ""]
        var total = 0.0
        var maximum = 0.0
        for step in 1...10 {
            let top = step * 700
            guard let frame = page.cropping(to: CGRect(x: 0, y: top, width: width, height: frameHeight)) else { continue }
            let start = CFAbsoluteTimeGetCurrent()
            _ = canvas.add(frame)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
            total += elapsed
            maximum = max(maximum, elapsed)
            lines.append(String(format: "- 第 %2d 帧：%.1f ms（累计 %d px）", step, elapsed, canvas.height))
        }
        lines.append("")
        lines.append(String(format: "- 平均每帧：%.1f ms，最慢：%.1f ms", total / 10, maximum))

        var start = CFAbsoluteTimeGetCurrent()
        let thumb = canvas.thumbnail(width: 96)
        lines.append(String(format: "- 预览缩略：%.1f ms（%@）", (CFAbsoluteTimeGetCurrent() - start) * 1000,
                            thumb.map { "\($0.width)×\($0.height)" } ?? "nil"))

        start = CFAbsoluteTimeGetCurrent()
        let image = canvas.image
        let compose = (CFAbsoluteTimeGetCurrent() - start) * 1000
        lines.append(String(format: "- 收尾合成：%.0f ms（%@）", compose,
                            image.map { "\($0.width)×\($0.height)" } ?? "nil"))

        if let image {
            let url = dir.appendingPathComponent("scroll-perf.png")
            try? ImageEncoder.write(image, to: url, format: .png)
            lines.append("- 证据：`scroll-perf.png`")
        }

        // 阈值按 Debug 构建留余量：单帧超过 600ms 说明又退回到 O(n²) 了
        let passed = maximum < 600
        lines.append("")
        lines.append(passed ? "PASS" : "FAIL: 单帧超过 600ms")
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: dir.appendingPathComponent("scroll-perf.md"), atomically: true, encoding: .utf8)
        return passed ? 0 : 1
    }
}
