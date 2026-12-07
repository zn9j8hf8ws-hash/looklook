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

        for page in SettingsPage.allCases {
            controller.show(page: page)
            try? await Task.sleep(nanoseconds: 350_000_000)
            let name = "settings-\(page.title).png"
            lines.append("- \(page.title)：窗口 \(Int(window.frame.width))×\(Int(window.frame.height))，内容自然高度 \(Int(window.contentHeightForTesting))")
            if let shot = await captureWindow(window, to: dir.appendingPathComponent(name)) {
                lines.append("  - 截图：`\(name)`（\(shot.width)×\(shot.height)）")
            } else {
                failures.append("\(page.title) 页没截成")
            }

            // 页面比窗口高时，默认这张只拍到上半屏；标注页新增了玻璃强度，得整页留一张证据
            if page == .annotate, window.contentHeightForTesting > window.contentLayoutRect.height + 2 {
                let saved = window.frame
                window.setContentSize(NSSize(width: window.contentLayoutRect.width,
                                             height: window.contentHeightForTesting))
                try? await Task.sleep(nanoseconds: 250_000_000)
                let fullName = "settings-\(page.title)-full.png"
                if let shot = await captureWindow(window, to: dir.appendingPathComponent(fullName)) {
                    lines.append("  - 整页截图：`\(fullName)`（\(shot.width)×\(shot.height)）")
                }
                window.setFrame(saved, display: true)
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

    /// 只抓设置窗口自己（`optionIncludingWindow`），不抓整屏。
    ///
    /// 之前的实现是整屏 `screencapture` 再裁窗口——那会把用户桌面上的其他内容也拍进去，
    /// 既是隐私负担，窗口被挡住时还会拍到别人。只取本窗口既准确又没有这个问题。
    @MainActor private static func captureWindow(_ window: NSWindow, to url: URL) async -> CGImage? {
        try? FileManager.default.removeItem(at: url)
        let windowID = CGWindowID(window.windowNumber)
        guard let full = CGWindowListCreateImage(.null,
                                                 .optionIncludingWindow,
                                                 windowID,
                                                 [.boundsIgnoreFraming, .bestResolution]) else {
            return nil
        }
        try? ImageEncoder.write(full, to: url, format: .png)
        return full
    }
}
