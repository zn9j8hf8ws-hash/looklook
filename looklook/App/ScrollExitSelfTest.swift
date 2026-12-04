import AppKit
import CoreGraphics

/// `--selftest-scroll-exit <dir>`：长图收尾的两个出口各验一次（都不弹窗、不写剪贴板）。
///
/// 1. 长图 OCR：合成一张 3600px 高、带真字的图，分块识别后首行尾行都在、块边界的重复行只出现一次
/// 2. 贴图尺寸：长图先等比缩到 0.9 屏高（纯函数，见 `LongShotPinFit`）
enum ScrollExitSelfTest {

    static let width = 900
    static let height = 3600
    static let topMarker = "MARK TOP 0001"
    static let bottomMarker = "MARK BOTTOM 0999"
    static let boundaryMarker = "MARK MIDDLE 1950"

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var failures: [String] = []
        var lines: [String] = ["# 长截图收尾自检", ""]

        guard let page = renderPage() else {
            print("FAIL: 合成测试页失败")
            return 1
        }
        if let data = NSBitmapImageRep(cgImage: page).representation(using: .png, properties: [:]) {
            try? data.write(to: dir.appendingPathComponent("scroll-ocr-page.png"))
        }

        let started = Date()
        let text = await LongShotOCR.recognize(image: page)
        let elapsed = Date().timeIntervalSince(started)

        let count = { (needle: String) in text.components(separatedBy: needle).count - 1 }
        let topCount = count(topMarker)
        let bottomCount = count(bottomMarker)
        let boundaryCount = count(boundaryMarker)

        lines.append("## 长图 OCR（\(width)×\(height)，切成 \(Int(ceil(Double(height) / Double(LongShotOCR.tileHeight))))+ 块）")
        lines.append("")
        lines.append("- 耗时：\(String(format: "%.2f", elapsed)) s")
        lines.append("- 识别行数：\(text.split(separator: "\\n").count)")
        lines.append("- 顶部标记 `\(topMarker)`：\(topCount) 次（应为 1）")
        lines.append("- 底部标记 `\(bottomMarker)`：\(bottomCount) 次（应为 1）")
        lines.append("- 块边界标记 `\(boundaryMarker)`：\(boundaryCount) 次（应为 1，重叠区不能重复）")
        lines.append("- 证据：`scroll-ocr-page.png`")

        if topCount != 1 { failures.append("顶部标记出现 \(topCount) 次") }
        if bottomCount != 1 { failures.append("底部标记出现 \(bottomCount) 次") }
        if boundaryCount != 1 { failures.append("块边界标记出现 \(boundaryCount) 次") }

        let visible = CGSize(width: 1440, height: 790)
        let pinned = LongShotPinFit.pointSize(pixelSize: CGSize(width: page.width, height: page.height),
                                              scale: 2, visible: visible)
        lines.append("")
        lines.append("## 贴图尺寸")
        lines.append("")
        lines.append("- \(page.width)×\(page.height) 像素 @2x → 贴图点尺寸 \(Int(pinned.width))×\(Int(pinned.height))")
        lines.append("- 上限：可见区 \(Int(visible.width))×\(Int(visible.height)) 的 90%")
        if pinned.height > visible.height * 0.9 + 1 { failures.append("贴图高度超屏") }
        if abs(pinned.width / pinned.height - CGFloat(page.width) / CGFloat(page.height)) > 0.02 {
            failures.append("贴图没保持比例")
        }

        lines.append("")
        lines.append(failures.isEmpty ? "PASS" : "FAIL: " + failures.joined(separator: "；"))
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: dir.appendingPathComponent("scroll-exit.md"), atomically: true, encoding: .utf8)

        if failures.isEmpty {
            Log.capture.info("scroll exit selftest passed")
            return 0
        }
        Log.capture.error("scroll exit selftest failed: \(failures.joined(separator: "; "), privacy: .public)")
        return 1
    }

    /// 真字排版：普通行铺满整页，另在顶部、块边界、底部各放一行唯一标记
    private static func renderPage() -> CGImage? {
        let size = NSSize(width: width, height: height)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()

        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22),
            .foregroundColor: NSColor.black
        ]
        let marker: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 24),
            .foregroundColor: NSColor.black
        ]

        for index in 0..<40 {
            let text = "LINE \(String(format: "%02d", index + 1))  long screenshot text sample 长截图文字样例"
            (text as NSString).draw(at: NSPoint(x: 40, y: CGFloat(height) - 70 - CGFloat(index) * 84),
                                    withAttributes: body)
        }

        // 标记行：故意放在块边界附近，检验重叠区去重
        (topMarker as NSString).draw(at: NSPoint(x: 40, y: CGFloat(height) - 30), withAttributes: marker)
        let boundaryLine = CGFloat(height) - 1950
        (boundaryMarker as NSString).draw(at: NSPoint(x: 40, y: boundaryLine - 10), withAttributes: marker)
        (bottomMarker as NSString).draw(at: NSPoint(x: 40, y: 20), withAttributes: marker)

        image.unlockFocus()
        var rect = NSRect(origin: .zero, size: size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
