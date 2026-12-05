import AppKit
import ApplicationServices
import AVFoundation
import KeyboardShortcuts
import SwiftUI

/// 设置页：左侧分组导航，右侧内容。
/// 只放真的会生效的项——每个开关在代码里都有消费点，不做摆设。
enum SettingsPage: Int, CaseIterable {
    case general, shortcuts, capture, toolbar, output, recording, diagnostics

    var title: String {
        switch self {
        case .general: return "通用"
        case .shortcuts: return "快捷键"
        case .capture: return "截图"
        case .toolbar: return "工具条"
        case .output: return "输出"
        case .recording: return "录屏"
        case .diagnostics: return "权限与诊断"
        }
    }

    var group: String {
        switch self {
        case .general, .shortcuts: return "常用"
        case .capture, .toolbar, .output, .recording: return "功能"
        case .diagnostics: return "高级"
        }
    }

    /// 侧栏用 SF Symbol，比纯文字更容易一眼扫到
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .capture: return "viewfinder"
        case .toolbar: return "rectangle.on.rectangle"
        case .output: return "square.and.arrow.down"
        case .recording: return "record.circle"
        case .diagnostics: return "stethoscope"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "开机启动、权限提醒和配置文件位置。"
        case .shortcuts: return "截图与录制的全局快捷键。改完立即生效。"
        case .capture: return "框选截图时的样子和行为。"
        case .toolbar: return "截图后那条图标工具条。"
        case .output: return "保存格式、命名规则和默认目录。"
        case .recording: return "录制屏幕时的声音、鼠标和点击提示。"
        case .diagnostics: return "系统权限状态与快捷键自检。"
        }
    }
}

@MainActor
final class SettingsWindowController {

    static let shared = SettingsWindowController()

    private var window: SettingsWindow?

    func show(page: SettingsPage = .general) {
        if window == nil { window = SettingsWindow() }
        window?.select(page: page)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    var isVisible: Bool { window?.isVisible == true }
    /// 自检用：拿窗口自己抓图
    var windowForTesting: SettingsWindow? { window }
}

// MARK: - 窗口

@MainActor
final class SettingsWindow: NSPanel, NSTableViewDataSource, NSTableViewDelegate {

    private enum Entry {
        case section(String)
        case page(SettingsPage)
    }

    private var entries: [Entry] = []
    private let sidebar = NSTableView()
    private let scrollView = NSScrollView()
    private let content = NSStackView()
    private var currentPage: SettingsPage = .general
    private var textTargets: [TextFieldTarget] = []

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 690),
                   styleMask: [.titled, .closable, .miniaturizable],
                   backing: .buffered, defer: false)
        // 标题带版本号：装的是哪一版一眼可辨，省得靠"感觉像旧的"判断
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        title = "looklook 设置 · v\(short) (\(build))"
        isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenAuxiliary]
        buildSidebarEntries()
        buildLayout()
        select(page: .general)
    }

    func select(page: SettingsPage) {
        currentPage = page
        if let row = entries.firstIndex(where: {
            if case .page(let value) = $0 { return value == page }
            return false
        }) {
            sidebar.selectRowIndexes([row], byExtendingSelection: false)
        }
        renderPage()
    }

    // MARK: 结构

    private func buildSidebarEntries() {
        var result: [Entry] = []
        var lastGroup = ""
        for page in SettingsPage.allCases {
            if page.group != lastGroup {
                lastGroup = page.group
                result.append(.section(lastGroup))
            }
            result.append(.page(page))
        }
        entries = result
    }

    private func buildLayout() {
        let root = NSView()
        contentView = root

        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.headerView = nil
        sidebar.rowHeight = 30
        sidebar.selectionHighlightStyle = .regular
        sidebar.style = .sourceList
        sidebar.backgroundColor = .clear
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("page"))
        sidebar.addTableColumn(column)

        let sidebarScroll = NSScrollView()
        sidebarScroll.documentView = sidebar
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.drawsBackground = false
        sidebarScroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebarScroll)

        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 28
        content.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 24, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false

        // 滚动内容要从顶部开始排：普通 NSView 原点在左下，会整体沉到窗口底部
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            sidebarScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            sidebarScroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            sidebarScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebarScroll.widthAnchor.constraint(equalToConstant: 160),

            scrollView.leadingAnchor.constraint(equalTo: sidebarScroll.trailingAnchor, constant: 4),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])
    }

    // MARK: 侧边栏

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .section = entries[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .section = entries[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        switch entries[row] {
        case .section(let name):
            label.stringValue = name
            label.font = Theme.Typography.caption
            label.textColor = .tertiaryLabelColor
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        case .page(let page):
            label.stringValue = page.title
            label.font = Theme.Typography.body
            label.textColor = .labelColor
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: page.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
            icon.contentTintColor = .secondaryLabelColor
            icon.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(icon)
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebar.selectedRow
        guard entries.indices.contains(row), case .page(let page) = entries[row] else { return }
        guard page != currentPage else { return }
        currentPage = page
        renderPage()
    }

    // MARK: 内容

    private func renderPage() {
        textTargets.removeAll()
        targets.removeAll()
        for view in content.arrangedSubviews {
            content.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let settings = SettingsStore.shared.settings
        let header = NSStackView(views: [heading(currentPage.title), note(currentPage.subtitle)])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 6
        append(header)

        switch currentPage {
        case .general: buildGeneral(settings)
        case .shortcuts: buildShortcuts()
        case .capture: buildCapture(settings)
        case .toolbar: buildToolbar(settings)
        case .output: buildOutput(settings)
        case .recording: buildRecording(settings)
        case .diagnostics: buildDiagnostics()
        }
    }

    private var currentCard: SettingsCardView?

    /// 连续的设置行收进同一张卡片，遇到说明文字/独立控件就收尾。
    private func append(_ view: NSView) {
        if let row = view as? SettingsRowView {
            let card = currentCard ?? {
                let card = SettingsCardView()
                content.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -48).isActive = true
                currentCard = card
                return card
            }()
            card.addRow(row)
            return
        }
        currentCard = nil
        content.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -48).isActive = true
    }

    private func update(_ mutate: (inout AppSettings) -> Void) {
        SettingsStore.shared.update(mutate)
    }

    // MARK: 各页

    private func buildGeneral(_ settings: AppSettings) {
        let login = NSSwitch()
        login.state = LoginItem.isEnabled ? .on : .off
        login.target = self
        login.action = #selector(toggleLoginItem(_:))
        append(row("开机时自动启动", "跟着登录项一起起来，不弹 Dock 图标。", control: login))
        append(note("当前状态：\(LoginItem.statusText)"))

        let warnings = NSSwitch()
        warnings.state = settings.general.showPermissionWarnings ? .on : .off
        warnings.target = self
        warnings.action = #selector(togglePermissionWarnings(_:))
        append(row("缺少权限时提醒我", "关掉后不再提示，但截图会因为没权限直接失败。", control: warnings))

        let reveal = NSButton(title: "在 Finder 中显示", target: self, action: #selector(revealSettingsFile))
        reveal.bezelStyle = .rounded
        append(row("配置文件", "settings.json，原子写入；读坏了会先备份成 corrupt-*.json 再回默认值。", control: reveal))
    }

    private func buildShortcuts() {
        append(row("截图", "框选、标注、贴图都从这里进。", control: shortcutRecorder(.capture)))
        append(row("录制屏幕区域", "录制中按同一个键停止。", control: shortcutRecorder(.record)))
        let check = NSButton(title: "去检查占用情况", target: self, action: #selector(openDiagnostics))
        check.bezelStyle = .rounded
        append(row("被别的 App 占用时", "系统注册冲突不会报错，表现是「按下没反应」。用诊断页的快捷键自检确认。", control: check))
    }

    /// KeyboardShortcuts 的录制器是 SwiftUI 视图，得套一层宿主
    private func shortcutRecorder(_ name: KeyboardShortcuts.Name) -> NSView {
        let hosting = NSHostingView(rootView: KeyboardShortcuts.Recorder(for: name))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.widthAnchor.constraint(equalToConstant: 150).isActive = true
        hosting.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return hosting
    }

    private func buildCapture(_ settings: AppSettings) {
        let dim = NSSwitch()
        dim.state = settings.capture.dimOutsideSelection ? .on : .off
        dim.target = self
        dim.action = #selector(toggleDim(_:))
        append(row("选区外变暗", "让选区更醒目，不影响截出来的图。", control: dim))

        append(row("变暗程度", nil, control: slider(value: settings.capture.dimOpacity, range: 0.1...0.7,
                                                    format: "%.2f") { [weak self] value in
            self?.update { $0.capture.dimOpacity = value }
        }))

        let anchors = NSSwitch()
        anchors.state = settings.capture.showAnchors ? .on : .off
        anchors.target = self
        anchors.action = #selector(toggleAnchors(_:))
        append(row("选区四角角标", "拖边和拖角时的着力点。", control: anchors))

        let size = NSSwitch()
        size.state = settings.capture.showSizeHint ? .on : .off
        size.target = self
        size.action = #selector(toggleSizeHint(_:))
        append(row("显示尺寸", "选区旁边实时显示宽×高（点）。", control: size))

        let window = NSSwitch()
        window.state = settings.capture.autoDetectWindow ? .on : .off
        window.target = self
        window.action = #selector(toggleAutoWindow(_:))
        append(row("自动识别窗口", "鼠标靠近窗口时按窗口边缘吸附。", control: window))

        let cursor = NSSwitch()
        cursor.state = settings.capture.captureMouseCursor ? .on : .off
        cursor.target = self
        cursor.action = #selector(toggleCaptureCursor(_:))
        append(row("把鼠标指针也截进去", "默认不截，避免截图里多一个箭头。", control: cursor))

        let sound = NSSwitch()
        sound.state = settings.capture.playSoundOnCopy ? .on : .off
        sound.target = self
        sound.action = #selector(toggleCopySound(_:))
        append(row("复制时播放声音", "截图落盘并复制后响一声。", control: sound))
    }

    private func buildToolbar(_ settings: AppSettings) {
        let selection = NSSwitch()
        selection.state = settings.toolbar.showSelectionTool ? .on : .off
        selection.target = self
        selection.action = #selector(toggleSelectionTool(_:))
        append(row("显示选择工具", "工具条上的箭头（选中已有标注）。", control: selection))

        append(row("图标大小", "工具条按钮的点尺寸。", control: slider(value: settings.toolbar.iconSize, range: 22...36,
                                                                 format: "%.0f pt") { [weak self] value in
            self?.update { $0.toolbar.iconSize = value }
        }))
    }

    private func buildOutput(_ settings: AppSettings) {
        let format = NSPopUpButton()
        format.addItems(withTitles: ["PNG（无损）", "JPEG（小体积）"])
        format.selectItem(at: settings.output.imageFormat == "jpg" ? 1 : 0)
        format.target = self
        format.action = #selector(changeFormat(_:))
        append(row("保存格式", "长截图固定 PNG：超长图存 JPEG 会出明显色块。", control: format))

        append(row("JPEG 质量", nil, control: slider(value: settings.output.jpegQuality, range: 0.5...1.0,
                                                     format: "%.2f") { [weak self] value in
            self?.update { $0.output.jpegQuality = value }
        }))

        let field = NSTextField(string: settings.output.namingTemplate)
        field.placeholderString = NamingTemplate.defaultTemplate
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.controlSize = .small
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        bind(field) { [weak self] text in
            self?.update { $0.output.namingTemplate = text.isEmpty ? NamingTemplate.defaultTemplate : text }
        }
        append(wideRow("命名模板", "可用变量见下，改完立刻用新规则。", control: field))
        append(note("变量：\(NamingTemplate.availableTokens.joined(separator: "  "))\n示例：\(NamingTemplate.render(template: settings.output.namingTemplate, date: Date(), index: 1, appName: "Safari", windowTitle: "文档"))"))

        let path = NSTextField(labelWithString: settings.output.quickSaveDirectory ?? "桌面（默认）")
        path.lineBreakMode = .byTruncatingMiddle
        path.textColor = .secondaryLabelColor
        path.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let choose = NSButton(title: "选择…", target: self, action: #selector(chooseDirectory))
        choose.bezelStyle = .rounded
        let reset = NSButton(title: "回默认", target: self, action: #selector(resetDirectory))
        reset.bezelStyle = .rounded
        let buttons = NSStackView(views: [choose, reset])
        buttons.spacing = 6
        let control = NSStackView(views: [path, buttons])
        control.spacing = 8
        append(wideRow("快速保存目录", "截图和长图都存这里。", control: control))
    }

    private func buildRecording(_ settings: AppSettings) {
        let system = NSSwitch()
        system.state = settings.recording.systemAudio ? .on : .off
        system.target = self
        system.action = #selector(toggleSystemAudio(_:))
        append(row("录制系统声音", "录讲解、视频声需要它。", control: system))

        let mic = NSSwitch()
        mic.state = settings.recording.microphone ? .on : .off
        mic.target = self
        mic.action = #selector(toggleMicrophone(_:))
        append(row("录制麦克风", "和系统声音一起开会叠成回声，一般二选一。", control: mic))

        let cursor = NSSwitch()
        cursor.state = settings.recording.showCursor ? .on : .off
        cursor.target = self
        cursor.action = #selector(toggleRecordCursor(_:))
        append(row("显示鼠标指针", "演示操作时建议开。", control: cursor))

        let click = NSSwitch()
        click.state = settings.recording.clickHighlight ? .on : .off
        click.target = self
        click.action = #selector(toggleClickHighlight(_:))
        append(row("点击高亮", "需要辅助功能授权；没授权时自动跳过，不影响录制。", control: click))
    }

    private func buildDiagnostics() {
        append(permissionRow("屏幕录制", granted: PermissionManager.hasScreenRecordingPermission,
                             detail: "没有它截不了屏，也录不了屏。改完要重启 looklook 才认。",
                             action: #selector(openScreenRecordingSettings)))
        append(permissionRow("辅助功能", granted: AXIsProcessTrusted(),
                             detail: "点击高亮需要它。授权后同样要重启进程。",
                             action: #selector(openAccessibilitySettings)))
        append(permissionRow("麦克风", granted: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                             detail: "只在开启麦克风录制时用得到。",
                             action: #selector(openMicrophoneSettings)))

        let test = NSButton(title: "开始 5 秒检测", target: self, action: #selector(startHotkeyProbe))
        test.bezelStyle = .rounded
        probeLabel = NSTextField(labelWithString: "按一下截图快捷键，这里会出现结果。")
        probeLabel?.textColor = .secondaryLabelColor
        probeLabel?.font = .systemFont(ofSize: 11)
        append(row("快捷键自检", "系统不告诉我们注册是否成功，只能用「按下有没有反应」来验。会弹出截图界面，按 Esc 取消即可。", control: test))
        if let probeLabel { append(probeLabel) }
    }

    private func permissionRow(_ title: String, granted: Bool, detail: String, action: Selector) -> NSView {
        let state = NSTextField(labelWithString: granted ? "已授权" : "未授权")
        state.textColor = granted ? .systemGreen : .systemOrange
        state.font = .systemFont(ofSize: 12, weight: .medium)
        let open = NSButton(title: granted ? "系统设置" : "去授权", target: self, action: action)
        open.bezelStyle = .rounded
        open.controlSize = .small
        let control = NSStackView(views: [state, open])
        control.spacing = 8
        return row(title, detail, control: control)
    }

    // MARK: 动作

    @objc private func toggleLoginItem(_ sender: NSSwitch) {
        let wanted = sender.state == .on
        if let error = LoginItem.set(wanted) {
            sender.state = wanted ? .off : .on
            let alert = NSAlert()
            alert.messageText = "开机启动没能设置成功"
            alert.informativeText = "\(error)\n\n开发构建（未装进「应用程序」或未签名）通常注册不了，装到 /Applications 后重试。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }
        update { $0.general.launchAtLogin = wanted }
    }

    @objc private func togglePermissionWarnings(_ sender: NSSwitch) {
        update { $0.general.showPermissionWarnings = sender.state == .on }
    }

    @objc private func toggleDim(_ sender: NSSwitch) { update { $0.capture.dimOutsideSelection = sender.state == .on } }
    @objc private func toggleAnchors(_ sender: NSSwitch) { update { $0.capture.showAnchors = sender.state == .on } }
    @objc private func toggleSizeHint(_ sender: NSSwitch) { update { $0.capture.showSizeHint = sender.state == .on } }
    @objc private func toggleAutoWindow(_ sender: NSSwitch) { update { $0.capture.autoDetectWindow = sender.state == .on } }
    @objc private func toggleCaptureCursor(_ sender: NSSwitch) { update { $0.capture.captureMouseCursor = sender.state == .on } }
    @objc private func toggleCopySound(_ sender: NSSwitch) { update { $0.capture.playSoundOnCopy = sender.state == .on } }
    @objc private func toggleSelectionTool(_ sender: NSSwitch) { update { $0.toolbar.showSelectionTool = sender.state == .on } }
    @objc private func toggleSystemAudio(_ sender: NSSwitch) { update { $0.recording.systemAudio = sender.state == .on } }
    @objc private func toggleMicrophone(_ sender: NSSwitch) { update { $0.recording.microphone = sender.state == .on } }
    @objc private func toggleRecordCursor(_ sender: NSSwitch) { update { $0.recording.showCursor = sender.state == .on } }
    @objc private func toggleClickHighlight(_ sender: NSSwitch) { update { $0.recording.clickHighlight = sender.state == .on } }

    @objc private func changeFormat(_ sender: NSPopUpButton) {
        update { $0.output.imageFormat = sender.indexOfSelectedItem == 1 ? "jpg" : "png" }
    }

    @objc private func revealSettingsFile() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("looklook/settings.json")
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "用这个目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        update { $0.output.quickSaveDirectory = url.path }
        renderPage()
    }

    @objc private func resetDirectory() {
        update { $0.output.quickSaveDirectory = nil }
        renderPage()
    }

    @objc private func openDiagnostics() { select(page: .diagnostics) }

    private var probeLabel: NSTextField?
    private var probeMonitor: Any?

    @objc private func openScreenRecordingSettings() { PermissionManager.openScreenRecordingSettings() }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func startHotkeyProbe() {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: .capture) else {
            probeLabel?.stringValue = "还没设置截图快捷键"
            return
        }
        let started = Date()
        probeLabel?.stringValue = "监听中… 现在按 \(shortcut.description)（会弹截图，Esc 取消）"
        probeLabel?.textColor = .secondaryLabelColor
        // 全局热键在别的 App 里也生效，本地按键监听看不到，只能看我们自己的回调有没有被触发
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            let fired = HotkeyCenter.shared.lastCaptureAt.map { $0 >= started } ?? false
            if fired {
                self.probeLabel?.stringValue = "收到 \(shortcut.description)：快捷键是通的"
                self.probeLabel?.textColor = .systemGreen
            } else {
                self.probeLabel?.stringValue = "5 秒内没收到：可能被别的 App 占用，或被安全软件拦了"
                self.probeLabel?.textColor = .systemOrange
            }
        }
    }

    // MARK: 行部件

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        return label
    }

    private func note(_ text: String) -> NSView {
        SettingsInfoLabel(text: text, width: 440)
    }

    private func row(_ title: String, _ detail: String?, control: NSView) -> NSView {
        Self.makeRow(title: title, detail: detail, control: control)
    }

    /// 控件比较宽（输入框、路径 + 按钮）时，文字独占一行、控件另起一行，避免说明被挤断
    private func wideRow(_ title: String, _ detail: String?, control: NSView) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = Theme.Typography.body
        let texts = NSStackView(views: [titleLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 5
        if let detail {
            let label = NSTextField(wrappingLabelWithString: detail)
            label.font = Theme.Typography.caption
            label.textColor = Theme.Palette.textSecondary
            label.preferredMaxLayoutWidth = 400
            texts.addArrangedSubview(label)
        }
        let row = SettingsRowView(views: [texts, control])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 8
        return row
    }

    private static func makeRow(title: String, detail: String?, control: NSView) -> SettingsRowView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        let texts = NSStackView(views: [titleLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 5
        if let detail {
            texts.addArrangedSubview(SettingsInfoLabel(text: detail, width: 224))
        }
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = SettingsRowView(views: [texts, spacer, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        return row
    }

    private func slider(value: Double, range: ClosedRange<Double>, format: String,
                        onChange: @escaping (Double) -> Void) -> NSView {
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                              target: nil, action: nil)
        slider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let label = NSTextField(labelWithString: String(format: format, value))
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 46).isActive = true
        let target = SliderTarget { newValue in
            label.stringValue = String(format: format, newValue)
            onChange(newValue)
        }
        slider.target = target
        slider.action = #selector(SliderTarget.changed(_:))
        slider.isContinuous = true
        targets.append(target)
        let stack = NSStackView(views: [slider, label])
        stack.spacing = 8
        return stack
    }

    private var targets: [SliderTarget] = []

    private func bind(_ field: NSTextField, onChange: @escaping (String) -> Void) {
        let target = TextFieldTarget(onChange)
        field.delegate = target
        textTargets.append(target)
    }
}

/// 设置里的说明文字：自绘多行文本。
///
/// NSTextField + 段落行距在自动布局里算不准高度，多行会被裁掉一行（P7 实测），
/// 所以这里自己按 boundingRect 量高度，行距、换行都在自己手里。
final class SettingsInfoLabel: NSView {

    private let attributed: NSAttributedString
    private let maxWidth: CGFloat

    init(text: String, width: CGFloat, font: NSFont = Theme.Typography.caption,
         color: NSColor = Theme.Palette.textSecondary, lineSpacing: CGFloat = 3) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        self.attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
        self.maxWidth = width
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        let bounds = attributed.boundingRect(with: NSSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin])
        return NSSize(width: maxWidth, height: ceil(bounds.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        attributed.draw(with: NSRect(x: 0, y: 0, width: maxWidth, height: bounds.height),
                        options: [.usesLineFragmentOrigin])
    }
}

/// 设置行：单独的类型只为让 `append` 认出「这是设置行，该进卡片」
final class SettingsRowView: NSStackView {}

/// 一组设置的卡片：圆角底 + 发丝边，行与行之间一条分隔线。
final class SettingsCardView: NSView {

    private let stack = NSStackView()
    private var rowCount = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func addRow(_ row: SettingsRowView) {
        if rowCount > 0 {
            let line = SeparatorLine()
            line.translatesAutoresizingMaskIntoConstraints = false
            line.heightAnchor.constraint(equalToConstant: 1).isActive = true
            stack.addArrangedSubview(line)
        }
        // NSStackView 的 edgeInsets 不参与固有高度（P3 已踩过），这里用容器显式加行距
        row.translatesAutoresizingMaskIntoConstraints = false
        let wrapper = NSView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 16),
            row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -16),
            row.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor)
        ])
        stack.addArrangedSubview(wrapper)
        wrapper.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        rowCount += 1
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: Theme.Radius.panel, yRadius: Theme.Radius.panel)
        Theme.Palette.elevated.setFill()
        path.fill()
        Theme.Palette.border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// 卡片里的分隔线：贴左右边，比系统 separator 更淡
final class SeparatorLine: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.Palette.separator.setFill()
        NSRect(x: 0, y: bounds.midY, width: bounds.width, height: 1).fill()
    }
}

/// 顶部对齐的容器：设置页内容永远从顶端往下排
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - 控件回调载体

@MainActor
private final class SliderTarget: NSObject {
    private let handler: (Double) -> Void
    init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
    @objc func changed(_ sender: NSSlider) { handler(sender.doubleValue) }
}

@MainActor
private final class TextFieldTarget: NSObject, NSTextFieldDelegate {
    private let handler: (String) -> Void
    private var pending: Timer?
    init(_ handler: @escaping (String) -> Void) { self.handler = handler }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        pending?.invalidate()
        // 文本边打边存会把模板存成半截，400ms 没输入再落
        pending = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self, weak field] _ in
            guard let self, let field else { return }
            Task { @MainActor in self.handler(field.stringValue) }
        }
    }
}
