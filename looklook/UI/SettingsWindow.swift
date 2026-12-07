import AppKit
import ApplicationServices
import AVFoundation
import KeyboardShortcuts
import SwiftUI

/// 设置页：左侧分组导航，右侧内容。
/// 只放真的会生效的项——每个开关在代码里都有消费点，不做摆设。
enum SettingsPage: Int, CaseIterable {
    case general, shortcuts, capture, annotate, output, recording, diagnostics

    var title: String {
        switch self {
        case .general: return "通用"
        case .shortcuts: return "快捷键"
        case .capture: return "截图"
        case .annotate: return "标注"
        case .output: return "输出"
        case .recording: return "录屏"
        case .diagnostics: return "权限与诊断"
        }
    }

    var group: String {
        switch self {
        case .general, .shortcuts: return "常用"
        case .capture, .annotate, .output, .recording: return "功能"
        case .diagnostics: return "高级"
        }
    }

    /// 侧栏用 SF Symbol，比纯文字更容易一眼扫到
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .capture: return "viewfinder"
        case .annotate: return "pencil.tip"
        case .output: return "square.and.arrow.down"
        case .recording: return "record.circle"
        case .diagnostics: return "stethoscope"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "开机启动、权限提醒和配置文件位置。"
        case .shortcuts: return "截图与录制的全局快捷键。改完立即生效。"
        case .capture: return "框选截图时的样子，以及截完之后做什么。"
        case .annotate: return "画笔和箭头的默认样式，以及截图后那条工具条。"
        case .output: return "保存格式、命名规则和默认目录。"
        case .recording: return "录制屏幕时的声音、鼠标、帧率和导出参数。"
        case .diagnostics: return "系统权限状态、版本号与快捷键自检。"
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
    var windowForTesting: SettingsWindow? { window }}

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
        super.init(contentRect: NSRect(x: 0, y: 0, width: 720, height: 700),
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

    /// 自检用：当前页内容的自然高度。不截屏也能确认「这一页不是空的」
    var contentHeightForTesting: CGFloat {
        contentView?.layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        return content.fittingSize.height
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
        penPreviewView = nil
        arrowPreviewView = nil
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
        case .annotate: buildAnnotate(settings)
        case .output: buildOutput(settings)
        case .recording: buildRecording(settings)
        case .diagnostics: buildDiagnostics()
        }
    }

    private var currentCard: SettingsCardView?
    private var penPreviewView: AnnotationStylePreviewView?
    private var arrowPreviewView: AnnotationStylePreviewView?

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

        // 只做说明，不做下拉：全项目没有 NSApp.appearance 赋值，主题色是动态 NSColor，
        // 天然跟随系统。做成只有一项的选择器就是假设置。
        let appearance = NSTextField(labelWithString: "跟随 macOS 系统")
        appearance.font = .systemFont(ofSize: 12)
        appearance.textColor = .secondaryLabelColor
        append(row("外观", "深色/浅色跟着系统走，覆盖层和设置页用同一套动态配色。", control: appearance))

        let warnings = NSSwitch()
        warnings.state = settings.general.showPermissionWarnings ? .on : .off
        warnings.target = self
        warnings.action = #selector(togglePermissionWarnings(_:))
        append(row("缺少权限时提醒我", "关掉后不再提示，但截图会因为没权限直接失败。", control: warnings))

        let reveal = NSButton(title: "在 Finder 中显示", target: self, action: #selector(revealSettingsFile))
        reveal.bezelStyle = .rounded
        append(row("配置文件", "settings.json，原子写入；读坏了会先备份成 corrupt-*.json 再回默认值。", control: reveal))

        let resetGroup = NSButton(title: "恢复本组默认值", target: self, action: #selector(resetCurrentGroup))
        resetGroup.bezelStyle = .rounded
        append(row("恢复默认", "只重置「通用」这一页：开机启动、权限提醒。", control: resetGroup))

        let resetAll = NSButton(title: "恢复全部设置…", target: self, action: #selector(resetAllSettings))
        resetAll.bezelStyle = .rounded
        append(row("恢复全部设置", "所有分组一起回默认值，包括快捷键。会先弹确认。", control: resetAll))

        append(note(footerText()))
    }

    /// 页脚：版本 + 各类设置的生效时机。用户最常问「改完为什么没变」，答案放这儿。
    private func footerText() -> String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return """
        looklook v\(short) (\(build)) · \(os) · 配置 v\(SettingsStore.shared.settings.schemaVersion)

        生效方式：调暗、手柄、尺寸提示立即生效；工具条和标注默认样式在下次截图生效；格式、质量、目录在下次保存生效；录屏参数在下次录制生效；快捷键改完立即生效。
        """
    }

    private func buildShortcuts() {
        observeShortcutChanges()
        append(row("截图", "框选、标注、贴图都从这里进。", control: shortcutRecorder(.capture)))
        append(row("录制屏幕区域", "录制中按同一个键停止。", control: shortcutRecorder(.record)))

        let reset = NSButton(title: "恢复默认", target: self, action: #selector(resetShortcuts))
        reset.bezelStyle = .rounded
        append(row("恢复默认快捷键", "两项一起回到 ⌥L 和 ⌥R。", control: reset))

        append(note("两个快捷键填成同一个时不会保存：后填的那项会退回默认，并提示是哪个占用。除此之外不做系统级冲突检测——macOS 没有接口能查出别的 App 占了什么键，按下去没反应就是不生效。"))
        append(note("窗口内快捷键（固定，不开放修改）：Esc 退出选字模式/结束截图、⌘C 复制、⌘A 全选、⌘Z 撤销、⇧⌘Z 重做、双击选区完成截图。"))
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

        // 双击选区「完成截图」后的去向。工具条上的复制/保存是明确指令，不受这里影响。
        let actionPopup = NSPopUpButton()
        actionPopup.addItems(withTitles: ["复制到剪贴板", "保存到默认目录", "贴到屏幕上", "什么都不做"])
        let actionIndex = ["copy", "save", "pin", "none"].firstIndex(of: settings.capture.effectiveAfterCaptureAction) ?? 0
        actionPopup.selectItem(at: actionIndex)
        actionPopup.target = self
        actionPopup.action = #selector(changeAfterCaptureAction(_:))
        append(row("截图完成后", "双击选区时执行这个动作。工具条按钮不受影响。", control: actionPopup))

        // 只在「复制」「贴图」下有意义：保存本身就是存盘，不用再存一份
        if ["copy", "pin"].contains(settings.capture.effectiveAfterCaptureAction) {
            let alongside = NSSwitch()
            alongside.state = settings.capture.saveCopyAlongside ? .on : .off
            alongside.target = self
            alongside.action = #selector(toggleSaveAlongside(_:))
            append(row("同时存一份到默认目录", "复制/贴图的同时留个文件，省得再手动存。", control: alongside))
        }
    }

    private func buildAnnotate(_ settings: AppSettings) {
        let a = settings.annotation

        let penPopup = NSPopUpButton()
        penPopup.addItems(withTitles: PenStyle.allCases.map(\.title))
        penPopup.selectItem(at: PenStyle.allCases.firstIndex(of: PenStyle(rawValue: a.penStyle) ?? .standard) ?? 0)
        penPopup.target = self
        penPopup.action = #selector(changePenStyle(_:))
        penPopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
        let penPreview = AnnotationStylePreviewView(tool: .pen, style: penSample(a))
        penPreviewView = penPreview
        // 缩略图 + 下拉一起放在第二行：并排塞右侧会把窗口顶宽
        append(wideRow("画笔样式", "只换笔触；颜色和粗细不会被带着改。", control: horizontal([penPreview, penPopup])))

        append(row("画笔颜色", nil, control: colorWell(a.penColor, action: #selector(changePenColor(_:)))))
        append(row("画笔粗细", "截图里滚轮还能临时调，这里只定默认。",
                   control: slider(value: min(50, max(1, a.penWidth)), range: 1...50, format: "%.0f pt") { [weak self] value in
            self?.update { $0.annotation.penWidth = value }
            self?.refreshAnnotationPreviews()
        }))

        append(sectionLabel("箭头"))
        let arrowPopup = NSPopUpButton()
        arrowPopup.addItems(withTitles: ArrowPreset.allCases.map(\.title))
        let currentPreset = ArrowPreset.from(a.arrowPreset)
        arrowPopup.selectItem(at: ArrowPreset.allCases.firstIndex(of: currentPreset) ?? 0)
        arrowPopup.target = self
        arrowPopup.action = #selector(changeArrowPreset(_:))
        arrowPopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
        let arrowPreview = AnnotationStylePreviewView(tool: .arrow, style: arrowSample(a))
        arrowPreviewView = arrowPreview
        append(wideRow("箭头样式", "四种都是圆角端点，头部大小跟着粗细走。", control: horizontal([arrowPreview, arrowPopup])))

        append(row("箭头颜色", nil, control: colorWell(a.arrowColor, action: #selector(changeArrowColor(_:)))))
        append(row("箭头粗细", "截图里滚轮还能临时调，这里只定默认。",
                   control: slider(value: min(50, max(1, a.arrowWidth)), range: 1...50, format: "%.0f pt") { [weak self] value in
            self?.update { $0.annotation.arrowWidth = value }
            self?.refreshAnnotationPreviews()
        }))

        append(sectionLabel("工具条"))
        let selection = NSSwitch()
        selection.state = settings.toolbar.showSelectionTool ? .on : .off
        selection.target = self
        selection.action = #selector(toggleSelectionTool(_:))
        append(row("显示选择工具", "工具条上的箭头（选中已有标注）。", control: selection))

        append(row("图标大小", "工具条按钮的点尺寸。", control: slider(value: settings.toolbar.iconSize, range: 22...36,
                                                                 format: "%.0f pt") { [weak self] value in
            self?.update { $0.toolbar.iconSize = value }
        }))

        append(row("玻璃强度", "越高越实、越低越透。默认 50 是当前外观；拖动立即生效，下次截图也保持。",
                   control: slider(value: settings.toolbar.glassIntensity * 100, range: 0...100,
                                   format: "%.0f") { [weak self] value in
            self?.update { $0.toolbar.glassIntensity = value / 100 }
        }))

        append(note("同一张截图内，各工具的参数各自记忆；新截图从这里的默认值重新开始。截图里临时调过的颜色、粗细和样式不会写回设置。"))
    }

    private func penSample(_ a: AnnotationDefaults) -> AnnotationStyle {
        var style = AnnotationStyle.default(for: .pen)
        style.penStyle = PenStyle(rawValue: a.penStyle) ?? .standard
        style.color = a.penColor
        style.lineWidth = a.penWidth
        return style
    }

    private func arrowSample(_ a: AnnotationDefaults) -> AnnotationStyle {
        var style = AnnotationStyle.default(for: .arrow)
        let preset = ArrowPreset.from(a.arrowPreset)
        style.arrowHead = preset.head
        style.shaftStyle = preset.shaft
        style.color = a.arrowColor
        style.lineWidth = a.arrowWidth
        return style
    }

    /// 预览里的颜色/粗细跟着改：不整页重建，避免滑块拖动时布局抖动
    private func refreshAnnotationPreviews() {
        let a = SettingsStore.shared.settings.annotation
        penPreviewView?.style = penSample(a)
        arrowPreviewView?.style = arrowSample(a)
    }

    private func colorWell(_ color: RGBAColor, action: Selector) -> NSColorWell {
        let well = NSColorWell()
        well.color = NSColor(srgbRed: CGFloat(color.red), green: CGFloat(color.green),
                             blue: CGFloat(color.blue), alpha: CGFloat(color.alpha))
        well.target = self
        well.action = action
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return well
    }

    private func buildOutput(_ settings: AppSettings) {
        // 预设只写已有的三项参数，不引入第二套输出逻辑。
        // 原方案里的「高清 PNG」和「日常 PNG」参数完全相同（PNG 本来就无损），
        // 摆两个一模一样的按钮属于假选项，这里只留两档。
        let daily = NSButton(title: "日常截图 · PNG", target: self, action: #selector(applyDailyPreset))
        daily.bezelStyle = .rounded
        let light = NSButton(title: "轻量图片 · JPEG 0.75", target: self, action: #selector(applyLightPreset))
        light.bezelStyle = .rounded
        append(wideRow("输出预设", "点一下就把下面的格式和质量改成这组值，仍可再微调。", control: horizontal([daily, light])))

        append(sectionLabel("文件"))
        let format = NSPopUpButton()
        format.addItems(withTitles: ["PNG（无损）", "JPEG（小体积）"])
        format.selectItem(at: settings.output.imageFormat == "jpg" ? 1 : 0)
        format.target = self
        format.action = #selector(changeFormat(_:))
        append(row("保存格式", "长截图固定 PNG：超长图存 JPEG 会出明显色块。", control: format))

        if settings.output.imageFormat == "jpg" {
            append(row("JPEG 质量", "越高越清晰，文件也越大。", control: slider(value: settings.output.jpegQuality, range: 0.5...1.0,
                                                                           format: "%.2f") { [weak self] value in
                self?.update { $0.output.jpegQuality = value }
            }))
        }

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
        append(wideRow("默认保存文件夹", "点「保存」弹框从这里开始；截图后自动保存也写这里。", control: control))
    }

    private func buildRecording(_ settings: AppSettings) {
        let fps = NSPopUpButton()
        fps.addItems(withTitles: ["15 帧（体积最小）", "30 帧（默认）", "60 帧（最顺）"])
        fps.selectItem(at: [15, 30, 60].firstIndex(of: settings.recording.effectiveFrameRate) ?? 1)
        fps.target = self
        fps.action = #selector(changeFrameRate(_:))
        append(row("帧率", "15 帧快速动作会顿，60 帧文件大约翻倍。改完下次录制生效。", control: fps))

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

        append(sectionLabel("GIF 导出"))
        let gifFPS = NSPopUpButton()
        gifFPS.addItems(withTitles: ["8 帧", "10 帧（默认）", "12 帧"])
        gifFPS.selectItem(at: [8, 10, 12].firstIndex(of: settings.recording.gifFPS) ?? 1)
        gifFPS.target = self
        gifFPS.action = #selector(changeGIFfps(_:))
        append(row("GIF 帧率", "GIF 体积对帧率最敏感，聊天窗口用 8–10 帧足够。", control: gifFPS))

        let gifWidth = NSPopUpButton()
        gifWidth.addItems(withTitles: ["480 像素", "720 像素（默认）"])
        gifWidth.selectItem(at: settings.recording.gifMaxWidth == 480 ? 0 : 1)
        gifWidth.target = self
        gifWidth.action = #selector(changeGIFWidth(_:))
        append(row("GIF 最大宽度", "再宽会撞导出器的内存预算，长片段可能导不出来。", control: gifWidth))

        append(note("录制中改这些不会影响当前这段：参数在下次开始录制时读取。录制条上会显示当前实际帧率。"))
    }

    private func buildDiagnostics() {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let version = NSTextField(labelWithString: "v\(short) (\(build))")
        version.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        version.textColor = .secondaryLabelColor
        let copy = NSButton(title: "复制诊断摘要", target: self, action: #selector(copyDiagnostics))
        copy.bezelStyle = .rounded
        copy.controlSize = .small
        let stack = NSStackView(views: [version, copy])
        stack.spacing = 8
        append(row("版本", "带版本号找问题，省得靠「感觉像旧的」判断。", control: stack))

        append(sectionLabel("系统权限"))
        append(permissionRow("屏幕录制", granted: PermissionManager.hasScreenRecordingPermission,
                             detail: "没有它截不了屏，也录不了屏。改完要重启 looklook 才认。",
                             action: #selector(openScreenRecordingSettings)))
        append(permissionRow("辅助功能", granted: AXIsProcessTrusted(),
                             detail: "点击高亮需要它。授权后同样要重启进程。",
                             action: #selector(openAccessibilitySettings)))
        append(permissionRow("麦克风", granted: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                             detail: "只在开启麦克风录制时用得到。",
                             action: #selector(openMicrophoneSettings)))
        append(permissionRow("输入监控", granted: PermissionManager.hasInputMonitoringPermission,
                             detail: "长截图靠它读滚轮，判断页面滚了多少。不给也能拼，只是退化成纯图像判定，周期性页面更容易拒判。",
                             action: #selector(openInputMonitoringSettings)))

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
        // JPEG 质量只在 JPEG 时出现：换格式就地重建这一页
        renderPage()
    }

    @objc private func applyDailyPreset() {
        update {
            $0.output.imageFormat = "png"
            $0.output.jpegQuality = 0.9
        }
        renderPage()
    }

    @objc private func applyLightPreset() {
        update {
            $0.output.imageFormat = "jpg"
            $0.output.jpegQuality = 0.75
        }
        renderPage()
    }

    @objc private func changeAfterCaptureAction(_ sender: NSPopUpButton) {
        let values = ["copy", "save", "pin", "none"]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.capture.afterCaptureAction = values[index] }
        // 「同时存一份」只在复制/贴图下出现
        renderPage()
    }

    @objc private func toggleSaveAlongside(_ sender: NSSwitch) {
        update { $0.capture.saveCopyAlongside = sender.state == .on }
    }

    @objc private func changePenStyle(_ sender: NSPopUpButton) {
        let index = min(max(0, sender.indexOfSelectedItem), PenStyle.allCases.count - 1)
        update { $0.annotation.penStyle = PenStyle.allCases[index].rawValue }
        refreshAnnotationPreviews()
    }

    @objc private func changePenColor(_ sender: NSColorWell) {
        update { $0.annotation.penColor = Self.rgba(sender.color) }
        refreshAnnotationPreviews()
    }

    @objc private func changeArrowPreset(_ sender: NSPopUpButton) {
        let index = min(max(0, sender.indexOfSelectedItem), ArrowPreset.allCases.count - 1)
        update { $0.annotation.arrowPreset = ArrowPreset.allCases[index].rawValue }
        refreshAnnotationPreviews()
    }

    @objc private func changeArrowColor(_ sender: NSColorWell) {
        update { $0.annotation.arrowColor = Self.rgba(sender.color) }
        refreshAnnotationPreviews()
    }

    @objc private func changeFrameRate(_ sender: NSPopUpButton) {
        let values = [15, 30, 60]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.recording.frameRate = values[index] }
    }

    @objc private func changeGIFfps(_ sender: NSPopUpButton) {
        let values = [8, 10, 12]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.recording.gifFPS = values[index] }
    }

    @objc private func changeGIFWidth(_ sender: NSPopUpButton) {
        update { $0.recording.gifMaxWidth = sender.indexOfSelectedItem == 0 ? 480 : 720 }
    }

    /// 恢复当前分组。快捷键不在 settings.json 里，单独走 KeyboardShortcuts.reset。
    @objc private func resetCurrentGroup() {
        switch currentPage {
        case .general:
            LoginItem.set(false)
            update { $0.general = GeneralSettings() }
        case .shortcuts:
            KeyboardShortcuts.reset(.capture, .record)
        case .capture:
            update { $0.capture = CaptureSettings() }
        case .annotate:
            update {
                $0.annotation = AnnotationDefaults()
                $0.toolbar = ToolbarSettings()
            }
        case .output:
            update { $0.output = OutputSettings() }
        case .recording:
            update { $0.recording = RecordingSettings() }
        case .diagnostics:
            return
        }
        renderPage()
    }

    @objc private func resetAllSettings() {
        let alert = NSAlert()
        alert.messageText = "恢复全部设置？"
        alert.informativeText = "所有分组都会回到默认值，包括快捷键（⌥L / ⌥R）和开机启动。截图内容和已保存的文件不受影响。"
        alert.addButton(withTitle: "恢复全部")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        LoginItem.set(false)
        update { $0 = AppSettings() }
        KeyboardShortcuts.reset(.capture, .record)
        renderPage()
    }

    @objc private func resetShortcuts() {
        KeyboardShortcuts.reset(.capture, .record)
        renderPage()
    }

    @objc private func copyDiagnostics() {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let text = """
        looklook v\(short) (\(build))
        macOS \(os)
        config schema v\(SettingsStore.shared.settings.schemaVersion)
        screenRecording=\(PermissionManager.hasScreenRecordingPermission)
        accessibility=\(AXIsProcessTrusted())
        microphone=\(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// 两个快捷键撞车时把「后改的那个」退回默认。
    ///
    /// KeyboardShortcuts 的 Recorder 直接写 UserDefaults，没有回调可拦，
    /// 只能监听它内部的变更通知（库没有公开这个通知名，用的是它写死的事件名，
    /// 库升级改了名字就会静默失效——失效的后果只是不检查，不会崩）。
    private var shortcutObserver: NSObjectProtocol?

    private func observeShortcutChanges() {
        guard shortcutObserver == nil else { return }
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let name = note.userInfo?["name"] as? KeyboardShortcuts.Name else { return }
            Task { @MainActor in self.resolveShortcutConflict(changed: name) }
        }
    }

    private func resolveShortcutConflict(changed: KeyboardShortcuts.Name) {
        guard let capture = KeyboardShortcuts.getShortcut(for: .capture),
              let record = KeyboardShortcuts.getShortcut(for: .record),
              capture == record else { return }
        KeyboardShortcuts.reset(changed)
        let label = changed == .capture ? "截图" : "录屏"
        let other = changed == .capture ? "录屏" : "截图"
        let alert = NSAlert()
        alert.messageText = "这个组合已经被「\(other)」占用"
        alert.informativeText = "「\(label)」已恢复默认快捷键。请换一个组合。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private static func rgba(_ color: NSColor) -> RGBAColor {
        let converted = color.usingColorSpace(.sRGB) ?? NSColor.systemRed
        return RGBAColor(red: Double(converted.redComponent),
                         green: Double(converted.greenComponent),
                         blue: Double(converted.blueComponent),
                         alpha: Double(converted.alphaComponent))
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

    @objc private func openInputMonitoringSettings() {
        PermissionManager.openInputMonitoringSettings()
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

    /// 卡片之间的小标题：`append` 遇到非设置行就收尾，所以它天然把下面内容开成新卡片
    private func sectionLabel(_ text: String) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = Theme.Typography.caption
        label.textColor = .tertiaryLabelColor
        let container = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2)
        ])
        return container
    }

    private func horizontal(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        return stack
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
        // 滑杆允许被压缩：行里还有 224pt 说明和数值标签，宽度钉死会把窗口顶宽
        let sliderWidth = slider.widthAnchor.constraint(equalToConstant: 150)
        sliderWidth.priority = .defaultHigh
        sliderWidth.isActive = true
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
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

/// 设置页里的样式缩略图：直接用 `AnnotationPreviewDrawer` 画，不另写一套绘制，
/// 保证「设置里看到的」就是「截图里画出来的」。导入导出仍走 AnnotationRenderer，
/// 两者共用 AnnotationRenderSpec 的粗细/透明度/虚线口径。
final class AnnotationStylePreviewView: NSView {

    private let tool: AnnotationTool
    var style: AnnotationStyle {
        didSet { needsDisplay = true }
    }

    init(tool: AnnotationTool, style: AnnotationStyle) {
        self.tool = tool
        self.style = style
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 84).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func draw(_ dirtyRect: NSRect) {
        let chip = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        chip.fill()

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width
        let h = bounds.height
        let inset: CGFloat = 8

        // 缩略图只有 28pt 高：特别粗的线按比例缩下来，否则整块被涂满、看不出是哪种样式。
        // 准确粗细在右边滑杆上，这里只负责「一眼认出是哪一种」。
        var preview = style
        let widthLimit = Double(h * 0.42)
        if preview.lineWidth > widthLimit { preview.lineWidth = max(1, widthLimit) }

        let object: AnnotationObject
        if tool == .arrow {
            object = AnnotationObject(
                tool: .arrow,
                rect: CGRect(x: inset, y: h * 0.25, width: w - inset * 2, height: h * 0.5),
                points: [CGPoint(x: inset, y: h * 0.5), CGPoint(x: w - inset - 2, y: h * 0.5)],
                style: preview
            )
        } else {
            let points: [CGPoint] = (0...20).map { index in
                let t = CGFloat(index) / 20
                return CGPoint(x: inset + (w - inset * 2) * t,
                               y: h * 0.5 + sin(t * .pi * 2) * (h * 0.16))
            }
            object = AnnotationObject(
                tool: .pen,
                rect: CGRect(x: inset, y: h * 0.25, width: w - inset * 2, height: h * 0.5),
                points: points,
                style: preview
            )
        }
        // canvasOrigin 取 (0, h)：把画布坐标（y 向下）翻到视图坐标（y 向上）
        AnnotationPreviewDrawer.draw(object, in: context, canvasOrigin: CGPoint(x: 0, y: h),
                                     sourceImage: nil, sourceScale: 1)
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

