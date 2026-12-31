import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {

    private var statusItem: NSStatusItem?
    private var clickThroughItem: NSMenuItem?
    private var systemAudioItemRef: NSMenuItem?
    private var cursorItemRef: NSMenuItem?
    private var highlightItemRef: NSMenuItem?
    private var microphoneItemRef: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // 主题先落地，再建状态栏和窗口，避免第一帧闪一下系统色
        AppearanceRuntime.apply()
        setupStatusItem()
        HotkeyCenter.shared.start(capture: {
            CaptureController.shared.trigger()
        }, record: {
            RecordingController.shared.handleHotkey()
        })
        // 设置窗口改了录屏那几个开关，菜单勾选要跟着变，不然两边显示不一致
        NotificationCenter.default.addObserver(forName: .looklookSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // 主题/减弱透明是全局的，跟着设置一起重算
                AppearanceRuntime.apply()
                self?.applyStatusItemStyle()
                self?.syncMenuStates()
            }
        }
        // 启动 1.2 秒后走自动检查：7 天一次；发现新版本只弹一次提示，不强制更新
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            UpdateChecker.shared.startAutomaticChecks()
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
        applyStatusItemStyle(item)

        let menu = NSMenu()
        let captureItem = NSMenuItem(title: "截屏　⌥L", action: #selector(capture), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)

        let recordItem = NSMenuItem(title: "录制屏幕区域…　⌥R", action: #selector(recordRegion), keyEquivalent: "")
        recordItem.target = self
        menu.addItem(recordItem)

        let soundRoot = NSMenuItem(title: "录制选项", action: nil, keyEquivalent: "")
        let soundMenu = NSMenu()
        let systemAudioItem = NSMenuItem(title: "系统声音", action: #selector(toggleSystemAudio), keyEquivalent: "")
        systemAudioItem.target = self
        systemAudioItem.state = SettingsStore.shared.settings.recording.systemAudio ? .on : .off
        soundMenu.addItem(systemAudioItem)
        let micItem = NSMenuItem(title: "麦克风", action: #selector(toggleMicrophone), keyEquivalent: "")
        micItem.target = self
        micItem.state = SettingsStore.shared.settings.recording.microphone ? .on : .off
        soundMenu.addItem(micItem)
        soundMenu.addItem(.separator())
        let cursorItem = NSMenuItem(title: "显示鼠标指针", action: #selector(toggleCursor), keyEquivalent: "")
        cursorItem.target = self
        cursorItem.state = SettingsStore.shared.settings.recording.showCursor ? .on : .off
        soundMenu.addItem(cursorItem)
        let highlightItem = NSMenuItem(title: "点击高亮", action: #selector(toggleClickHighlight), keyEquivalent: "")
        highlightItem.target = self
        highlightItem.state = SettingsStore.shared.settings.recording.clickHighlight ? .on : .off
        soundMenu.addItem(highlightItem)
        cursorItemRef = cursorItem
        highlightItemRef = highlightItem
        soundRoot.submenu = soundMenu
        menu.addItem(soundRoot)
        systemAudioItemRef = systemAudioItem
        microphoneItemRef = micItem

        menu.addItem(.separator())

        let pinRoot = NSMenuItem(title: "钉图", action: nil, keyEquivalent: "")
        let pinMenu = NSMenu()
        let pinClipboardItem = NSMenuItem(title: "钉剪贴板图片", action: #selector(pinClipboard), keyEquivalent: "")
        pinClipboardItem.target = self
        pinMenu.addItem(pinClipboardItem)
        let pinTextItem = NSMenuItem(title: "钉剪贴板文字", action: #selector(pinClipboardText), keyEquivalent: "")
        pinTextItem.target = self
        pinMenu.addItem(pinTextItem)
        let pinFileItem = NSMenuItem(title: "钉一张图片文件…", action: #selector(pinImageFiles), keyEquivalent: "o")
        pinFileItem.target = self
        pinMenu.addItem(pinFileItem)
        let resetScaleItem = NSMenuItem(title: "全部重置为 100%", action: #selector(resetPinScales), keyEquivalent: "")
        resetScaleItem.target = self
        pinMenu.addItem(resetScaleItem)
        let closePinsItem = NSMenuItem(title: "关闭全部钉图", action: #selector(closePins), keyEquivalent: "")
        closePinsItem.target = self
        pinMenu.addItem(closePinsItem)
        pinMenu.addItem(.separator())
        let throughItem = NSMenuItem(title: "钉图鼠标穿透", action: #selector(togglePinClickThrough), keyEquivalent: "")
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

        let checkUpdateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        checkUpdateItem.target = self
        menu.addItem(checkUpdateItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 looklook", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    /// 菜单栏图标样式：只图标（默认）/ 图标 + 文字。两种都挂悬停提示。
    private func applyStatusItemStyle(_ explicit: NSStatusItem? = nil) {
        guard let item = explicit ?? statusItem, let button = item.button else { return }
        let showsTitle = SettingsStore.shared.settings.menuBar.showsTitle
        button.title = showsTitle ? "looklook" : ""
        button.imagePosition = showsTitle ? .imageLeading : .imageOnly
        button.font = .systemFont(ofSize: 12, weight: .regular)
        button.toolTip = "looklook · 截图与标注"
    }

    /// 已经叠到两层还按快捷键：不做弹窗，闪一下状态栏图标（200ms）就够了
    func flashStatusIcon() {
        guard let button = statusItem?.button else { return }
        button.alphaValue = 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            button.alphaValue = 1
        }
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func checkForUpdates() {
        UpdateChecker.shared.openAboutAndCheck()
    }

    /// 检查更新进行中 / 已下载待重启时，菜单入口置灰
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates) {
            return UpdateChecker.shared.canCheck
        }
        return true
    }

    /// 把菜单栏勾选对齐到当前配置
    private func syncMenuStates() {
        let settings = SettingsStore.shared.settings
        systemAudioItemRef?.state = settings.recording.systemAudio ? .on : .off
        microphoneItemRef?.state = settings.recording.microphone ? .on : .off
        cursorItemRef?.state = settings.recording.showCursor ? .on : .off
        highlightItemRef?.state = settings.recording.clickHighlight ? .on : .off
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

    @objc private func pinClipboardText() {
        guard PinManager.shared.pinClipboardText() else {
            let alert = NSAlert()
            alert.messageText = "剪贴板里没有文字"
            alert.informativeText = "先复制一段文字，再使用这个入口。"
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
        panel.message = "选择要钉到屏幕上的图片"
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

    @objc private func toggleCursor() {
        SettingsStore.shared.update { $0.recording.showCursor.toggle() }
        cursorItemRef?.state = SettingsStore.shared.settings.recording.showCursor ? .on : .off
    }

    @objc private func toggleClickHighlight() {
        let turningOn = !SettingsStore.shared.settings.recording.clickHighlight
        SettingsStore.shared.update { $0.recording.clickHighlight = turningOn }
        highlightItemRef?.state = turningOn ? .on : .off
        guard turningOn, !ClickMonitor.isTrusted else { return }
        let alert = NSAlert()
        alert.messageText = "点击高亮需要辅助功能授权"
        alert.informativeText = "没有授权时，录制仍会正常进行，只是画面上不会出现点击光圈。\n\n授权路径：系统设置 → 隐私与安全性 → 辅助功能，勾选 looklook。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "先这样")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    @objc private func toggleSystemAudio() {
        SettingsStore.shared.update { $0.recording.systemAudio.toggle() }
        systemAudioItemRef?.state = SettingsStore.shared.settings.recording.systemAudio ? .on : .off
    }

    @objc private func toggleMicrophone() {
        let turningOn = !SettingsStore.shared.settings.recording.microphone
        SettingsStore.shared.update { $0.recording.microphone = turningOn }
        microphoneItemRef?.state = turningOn ? .on : .off
        guard turningOn else { return }
        switch MicrophoneCapture.authorizationStatus {
        case .authorized:
            break
        case .notDetermined:
            MicrophoneCapture.requestAccess { granted in
                guard !granted else { return }
                SettingsStore.shared.update { $0.recording.microphone = false }
                self.microphoneItemRef?.state = .off
                self.presentMicrophoneAlert()
            }
        default:
            SettingsStore.shared.update { $0.recording.microphone = false }
            microphoneItemRef?.state = .off
            presentMicrophoneAlert()
        }
    }

    private func presentMicrophoneAlert() {
        let alert = NSAlert()
        alert.messageText = "麦克风没有授权"
        alert.informativeText = "已保持关闭麦克风。要录解说声，请到系统设置 → 隐私与安全性 → 麦克风里勾选 looklook。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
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
