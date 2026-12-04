import AppKit
import CoreGraphics

/// `--selftest-settings`：把设置窗口真的开起来、逐页截图，顺带验一下改动确实落盘。
///
/// 设置窗口没法靠单测看，只能真开窗抓屏——所以这里既是自检也是证据生成器。
enum SettingsSelfTest {

    @MainActor static func run(directory: String) async -> Int32 {
        let dir = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var lines: [String] = ["# 设置窗口自检", ""]
        var failures: [String] = []

        let controller = SettingsWindowController.shared
        controller.show(page: .general)
        try? await Task.sleep(nanoseconds: 600_000_000)

        guard let window = controller.windowForTesting, window.isVisible else {
            print("FAIL: 设置窗口没显示出来")
            return 1
        }
        lines.append("- 窗口：\(Int(window.frame.width))×\(Int(window.frame.height))，可见 \(window.isVisible)")

        for page in [SettingsPage.general, .shortcuts, .output, .diagnostics] {
            controller.show(page: page)
            try? await Task.sleep(nanoseconds: 350_000_000)
            let name = "settings-\(page.title).png"
            if let shot = await captureWindow(window, to: dir.appendingPathComponent(name)) {
                lines.append("- \(page.title)：`\(name)`（\(shot.width)×\(shot.height)）")
            } else {
                failures.append("\(page.title) 页没截成")
            }
        }

        // 改一项 → 从磁盘重新读 → 必须还是新值（走的是真实的原子写盘）
        let store = SettingsStore.shared
        let original = store.settings.capture.showAnchors
        store.update { $0.capture.showAnchors = !original }
        let savedURL = Self.settingsFileURL()
        let reloaded = SettingsStore(fileURL: savedURL).settings
        if reloaded.capture.showAnchors == original {
            failures.append("改动没落盘")
        }
        store.update { $0.capture.showAnchors = original }
        lines.append("- 落盘：改一项后重新读文件，值\(reloaded.capture.showAnchors == !original ? "一致" : "不一致")；schemaVersion=\(reloaded.schemaVersion)")

        window.orderOut(nil)
        lines.append("")
        lines.append(failures.isEmpty ? "PASS" : "FAIL: " + failures.joined(separator: "；"))
        let report = lines.joined(separator: "\n")
        print(report)
        try? report.write(to: dir.appendingPathComponent("settings.md"), atomically: true, encoding: .utf8)
        return failures.isEmpty ? 0 : 1
    }

    static func settingsFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("looklook/settings.json")
    }

    /// 抓整屏再按窗口位置裁：比 `screencapture -l` 稳（窗口 id 在自检里拿不稳）
    @MainActor private static func captureWindow(_ window: NSWindow, to url: URL) async -> CGImage? {
        try? FileManager.default.removeItem(at: url)
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", url.path]
        try? shot.run()
        shot.waitUntilExit()
        guard shot.terminationStatus == 0, let full = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let scale = NSScreen.screens.first.map { $0.backingScaleFactor } ?? 2
        let rect = CGRect(x: window.frame.minX * scale,
                          y: (screenHeight - window.frame.maxY) * scale,
                          width: window.frame.width * scale,
                          height: window.frame.height * scale).integral
        guard let cropped = full.cropping(to: rect) else { return full }
        try? ImageEncoder.write(cropped, to: url, format: .png)
        return cropped
    }
}
