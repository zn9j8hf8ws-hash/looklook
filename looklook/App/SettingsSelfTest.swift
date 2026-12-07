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

        // 可选：整窗毛玻璃的像素证据。behind-window 的模糊由 WindowServer 合成，
        // 窗口自己的 backing store 拍不到。这里铺一张全屏自绘背景垫在下面，
        // 只在确认背景窗确实在屏上时才截图——拍到的全是本进程画的内容。
        let glassBackdrop = ProcessInfo.processInfo.environment["LOOKLOOK_GLASS_EVIDENCE"] == "1"
            ? makeGlassBackdrop() : nil
        if let glassBackdrop { window.orderFront(nil) }


        for page in SettingsPage.allCases {
            controller.show(page: page)
            try? await Task.sleep(nanoseconds: 350_000_000)
            let name = "settings-\(page.title).png"
            lines.append("- \(page.title)：窗口 \(Int(window.frame.width))×\(Int(window.frame.height))，内容自然高度 \(Int(window.contentHeightForTesting))")
            if let shot = await captureWindow(window, to: dir.appendingPathComponent(name)) {
                lines.append("  - 截图：`\(name)`（\(shot.width)×\(shot.height)）")
                if let glassBackdrop, page == .appearance || page == .general {
                    let glassName = "settings-\(page.title)-glass.png"
                    if captureGlassEvidence(window: window, backdrop: glassBackdrop,
                                            to: dir.appendingPathComponent(glassName)) {
                        lines.append("  - 整窗玻璃证据：`\(glassName)`")
                    }
                }
                // 窗口自身的 backing store 拿不到 behind-window 的模糊，整窗毛玻璃必须再从
                // WindowServer 合成一遍才算证据；这张只含本窗口，不带桌面其它内容
            } else {
                failures.append("\(page.title) 页没截成")
            }

            // 页面比窗口高时，默认这张只拍到上半屏；外观/标注页内容长，得整页留一张证据
            if page == .appearance || page == .annotate, window.contentHeightForTesting > window.contentLayoutRect.height + 2 {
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

        glassBackdrop?.orderOut(nil)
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

    /// 全屏自绘背景：饱和渐变 + 白纸卡片，垫在设置窗下面专门看透底和模糊。
    @MainActor private static func makeGlassBackdrop() -> NSWindow {
        let frame = NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let backdrop = NSWindow(contentRect: frame, styleMask: [.borderless],
                                backing: .buffered, defer: false)
        backdrop.level = .normal
        backdrop.isOpaque = true
        backdrop.hasShadow = false
        backdrop.contentView = SettingsGlassBackdrop(frame: CGRect(origin: .zero, size: frame.size))
        backdrop.orderFront(nil)
        return backdrop
    }

    /// 只在「背景窗确实盖住了这块区域」时按屏幕取像素；否则宁可不拍，
    /// 避免把用户的桌面内容带进证据图。
    @MainActor private static func captureGlassEvidence(window: NSWindow, backdrop: NSWindow, to url: URL) -> Bool {
        let rect = window.frame.insetBy(dx: -40, dy: -40)
        let backdropNumber = backdrop.windowNumber
        let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let covers = infos.contains { info in
            guard let number = info[kCGWindowNumber as String] as? Int,
                  number == backdropNumber,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return false }
            return bounds.contains(rect)
        }
        guard covers else { return false }

        let screenHeight = NSScreen.screens.first?.frame.height ?? rect.maxY
        let x = Int(rect.minX.rounded())
        let y = Int((screenHeight - rect.maxY).rounded())
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-R\(x),\(y),\(Int(rect.width.rounded())),\(Int(rect.height.rounded()))",
                             "-x", url.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return false
        }
        return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
    }

    /// 只抓设置窗口自己（`optionIncludingWindow`），不抓整屏。
    ///
    /// 之前的实现是整屏 `screencapture` 再裁窗口——那会把用户桌面上的其他内容也拍进去，
    /// 既是隐私负担，窗口被挡住时还会拍到别人。只取本窗口既准确又没有这个问题。
    @MainActor private static func captureWindow(_ window: NSWindow, to url: URL) async -> CGImage? {
        try? FileManager.default.removeItem(at: url)
        let windowID = CGWindowID(window.windowNumber)
        // 窗口刚 orderFront 时 WindowServer 还没合成，第一张常常拿不到；
        // 重试几次，别让"这次没截到"被当成页面坏了
        var full: CGImage?
        for _ in 0..<10 {
            // 窗口没真正 orderFront 时 windowNumber 是 0，等再久也拍不到
            window.orderFrontRegardless()
            window.displayIfNeeded()
            full = CGWindowListCreateImage(.null, .optionIncludingWindow, windowID,
                                           [.boundsIgnoreFraming, .bestResolution])
            if full != nil { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if let full {
            try? ImageEncoder.write(full, to: url, format: .png)
            return full
        }
        // CGWindowListCreateImage 偶尔整段时间返回 nil；退回 screencapture -l，
        // 走的是同一条 WindowServer 合成路径，产物一致
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(windowID)", url.path]
        try? process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return cg
    }
}

/// 整窗玻璃证据用的全屏背景。只在本进程的窗口里绘制，不读取屏幕任何内容。
private final class SettingsGlassBackdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 纯白 / 纯黑底片：专门验"白网页、深色编辑器"这两种最容易糊掉的场景
        switch ProcessInfo.processInfo.environment["LOOKLOOK_GLASS_PLAIN"] {
        case "white":
            NSColor.white.setFill()
            bounds.fill()
            NSColor(srgbRed: 0.955, green: 0.957, blue: 0.965, alpha: 1).setFill()
            NSRect(x: 0, y: bounds.height * 0.18, width: bounds.width, height: bounds.height * 0.34).fill()
            return
        case "black":
            NSColor.black.setFill()
            bounds.fill()
            NSColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 1).setFill()
            NSRect(x: bounds.width * 0.55, y: 0, width: bounds.width * 0.45, height: bounds.height).fill()
            return
        default:
            break
        }
        let colors = [
            NSColor(srgbRed: 0.97, green: 0.32, blue: 0.45, alpha: 1).cgColor,
            NSColor(srgbRed: 0.55, green: 0.30, blue: 0.95, alpha: 1).cgColor,
            NSColor(srgbRed: 0.12, green: 0.62, blue: 0.95, alpha: 1).cgColor
        ]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors as CFArray, locations: [0, 0.55, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: bounds.maxY),
                                   end: CGPoint(x: bounds.maxX, y: 0), options: [])
        }
        // 彩色圆斑 + 深色粗条：整窗都压在花纹上，才看得出模糊和透底
        for (index, color) in [NSColor.systemYellow, .systemGreen, .systemPink].enumerated() {
            color.withAlphaComponent(0.85).setFill()
            let diameter = bounds.width * 0.28
            let x = bounds.width * (0.12 + 0.28 * CGFloat(index))
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - diameter / 2 + (index % 2 == 0 ? 90 : -110),
                                        width: diameter, height: diameter)).fill()
        }
        NSColor.black.withAlphaComponent(0.55).setFill()
        for index in 0..<18 {
            let width = bounds.width * (index % 3 == 0 ? 0.62 : 0.82)
            NSRect(x: 60, y: bounds.maxY - 180 - CGFloat(index) * 42, width: width, height: 16).fill()
        }
    }
}
