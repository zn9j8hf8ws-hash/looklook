import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem?
    private var clickThroughItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        HotkeyCenter.shared.start {
            CaptureController.shared.trigger()
        }
        Log.app.info("looklook launched")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.app.info("looklook terminated")
    }

    // MARK: - 菜单栏

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            let image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "looklook")?
                .withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
            button.toolTip = "looklook"
            button.setAccessibilityLabel("looklook")
        }

        let menu = NSMenu()
        let captureItem = NSMenuItem(title: "截屏　⌥L", action: #selector(capture), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)

        let recordItem = NSMenuItem(title: "录制屏幕区域…", action: #selector(recordRegion), keyEquivalent: "")
        recordItem.target = self
        menu.addItem(recordItem)

        menu.addItem(.separator())

        let pinRoot = NSMenuItem(title: "贴图", action: nil, keyEquivalent: "")
        let pinMenu = NSMenu()
        let pinClipboardItem = NSMenuItem(title: "贴剪贴板图片", action: #selector(pinClipboard), keyEquivalent: "")
        pinClipboardItem.target = self
        pinMenu.addItem(pinClipboardItem)
        let pinFileItem = NSMenuItem(title: "贴图片文件…", action: #selector(pinImageFiles), keyEquivalent: "o")
        pinFileItem.target = self
        pinMenu.addItem(pinFileItem)
        let resetScaleItem = NSMenuItem(title: "全部重置为 100%", action: #selector(resetPinScales), keyEquivalent: "")
        resetScaleItem.target = self
        pinMenu.addItem(resetScaleItem)
        let closePinsItem = NSMenuItem(title: "关闭全部贴图", action: #selector(closePins), keyEquivalent: "")
        closePinsItem.target = self
        pinMenu.addItem(closePinsItem)
        pinMenu.addItem(.separator())
        let throughItem = NSMenuItem(title: "贴图鼠标穿透", action: #selector(togglePinClickThrough), keyEquivalent: "")
        throughItem.target = self
        throughItem.state = .off
        clickThroughItem = throughItem
        pinMenu.addItem(throughItem)
        pinRoot.submenu = pinMenu
        menu.addItem(pinRoot)

        menu.addItem(.separator())

        let permissionItem = NSMenuItem(title: "屏幕录制权限…", action: #selector(openPermissionSettings), keyEquivalent: "")
        permissionItem.target = self
        menu.addItem(permissionItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 looklook", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    @objc private func pinClipboard() {
        guard PinManager.shared.pinClipboardImage() else {
            let alert = NSAlert()
            alert.messageText = "剪贴板里没有图片"
            alert.informativeText = "先复制一张图片，再使用这个入口。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }
    }

    @objc private func closePins() { PinManager.shared.closeAll() }

    @objc private func resetPinScales() { PinManager.shared.resetAllScales() }

    @objc private func pinImageFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .gif, .bmp, .webP]
        panel.message = "选择要贴到屏幕上的图片"
        guard panel.runModal() == .OK else { return }
        let created = PinManager.shared.pinImageFiles(panel.urls)
        if created == 0 {
            let alert = NSAlert()
            alert.messageText = "这些文件贴不出来"
            alert.informativeText = "只支持常见位图格式（PNG / JPEG / HEIC / GIF 等）。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    @objc private func togglePinClickThrough() {
        PinManager.shared.toggleClickThrough()
        clickThroughItem?.state = PinManager.shared.isClickThrough ? .on : .off
    }

    @objc private func recordRegion() {
        RecordingController.shared.begin()
    }

    @objc private func capture() {
        CaptureController.shared.trigger()
    }

    @objc private func openPermissionSettings() {
        PermissionManager.openScreenRecordingSettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
