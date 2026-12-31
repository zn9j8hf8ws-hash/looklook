import AppKit
import ApplicationServices
import AVFoundation
import KeyboardShortcuts
import SwiftUI

/// 设置页：左侧分组导航，右侧内容。
/// 只放真的会生效的项——每个开关在代码里都有消费点，不做摆设。
enum SettingsPage: Int, CaseIterable {
    case general, appearance, shortcuts, capture, annotate, output, recording, diagnostics, about

    var title: String {
        switch self {
        case .general: return "通用"
        case .appearance: return "外观"
        case .shortcuts: return "快捷键"
        case .capture: return "截图"
        case .annotate: return "标注"
        case .output: return "输出"
        case .recording: return "录屏"
        case .diagnostics: return "权限与诊断"
        case .about: return "关于"
        }
    }

    var group: String {
        switch self {
        case .general, .appearance, .shortcuts: return "常用"
        case .capture, .annotate, .output, .recording: return "功能"
        case .diagnostics, .about: return "高级"
        }
    }

    /// 侧栏用 SF Symbol，比纯文字更容易一眼扫到
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "circle.lefthalf.filled"
        case .shortcuts: return "keyboard"
        case .capture: return "viewfinder"
        case .annotate: return "pencil.tip"
        case .output: return "square.and.arrow.down"
        case .recording: return "record.circle"
        case .diagnostics: return "stethoscope"
        case .about: return "info.circle"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "开机启动、权限提醒和配置文件位置。"
        case .appearance: return "皮肤、透明与动效，以及工具条上放什么、怎么排。"
        case .shortcuts: return "截图与录制的全局快捷键。改完立即生效。"
        case .capture: return "框选截图时的样子，以及截完之后做什么。"
        case .annotate: return "画笔和箭头的默认样式。"
        case .output: return "保存格式、命名规则和默认目录。"
        case .recording: return "录制屏幕时的声音、鼠标、帧率和导出参数。"
        case .diagnostics: return "系统权限状态、版本号与快捷键自检。"
        case .about: return "版本信息与软件更新。"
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
        // 整窗玻璃：标题栏也要让出背景，否则顶上会留一条不透明的灰带
        window?.titlebarAppearsTransparent = true
        window?.titlebarSeparatorStyle = .none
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
    private let content = SettingsContentStack()
    private var currentPage: SettingsPage = .general
    private var textTargets: [TextFieldTarget] = []

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 720, height: 700),
                   styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        // 自检直接开窗、不走 AppDelegate，主题也要在这里落一次，截图才和真机一致
        AppearanceRuntime.apply()
        // 标题带版本号：装的是哪一版一眼可辨，省得靠"感觉像旧的"判断
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        title = "looklook 设置 · v\(short) (\(build))"
        isReleasedWhenClosed = false
        // NSPanel 默认 hidesOnDeactivate = true：切到别的 App 就自己躲起来，
        // 和"只有 Esc / 叉号才关"冲突。截图时要能截到它，也不该自己消失
        hidesOnDeactivate = false
        collectionBehavior = [.fullScreenAuxiliary]
        // 整窗毛玻璃：窗口自己不画底，交给背后的 vibrancy；卡片再压半透明亮面
        isOpaque = false
        backgroundColor = .clear
        titlebarAppearsTransparent = true
        hasShadow = true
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

        // 背景从下往上：系统 vibrancy（透出桌面）→ 一层纱（压住花纹）→ 侧栏/内容
        let backdrop = NSVisualEffectView()
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(backdrop)

        // 冷调底板：压住花纹，纯白背景上也不会发灰
        let base = NSBox()
        base.boxType = .custom
        base.borderWidth = 0
        base.fillColor = Theme.Palette.glassBase
        base.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(base)

        // 玻璃自身的受光面：左上亮 → 右下暗，脱离背景色彩也有光泽
        let sheen = GlassSurfaceView()
        sheen.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sheen)

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            base.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            base.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            base.topAnchor.constraint(equalTo: root.topAnchor),
            base.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sheen.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sheen.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sheen.topAnchor.constraint(equalTo: root.topAnchor),
            sheen.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.headerView = nil
        sidebar.rowHeight = 30
        // 系统在 source-list 表里画的那块胶囊颜色写死、改不了不透明度，
        // 关掉它，选中态由 SettingsSidebarRowView 自己画
        sidebar.selectionHighlightStyle = .none
        // 不能用 .sourceList：那个样式会在行视图之上再盖一块系统胶囊，
        // 颜色和不透明度都改不了；.plain 下选中态完全由 SettingsSidebarRowView 画
        sidebar.style = .plain
        sidebar.backgroundColor = .clear
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("page"))
        sidebar.addTableColumn(column)

        let sidebarScroll = NSScrollView()
        sidebarScroll.documentView = sidebar
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.drawsBackground = false
        sidebarScroll.contentView.drawsBackground = false
        sidebarScroll.backgroundColor = .clear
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
        // NSScrollView 的 clip view 自己还有一层不透明底色，只关 scrollView 不够，
        // 否则整窗玻璃只有侧栏透、内容区是一块白板
        scrollView.contentView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        NSLayoutConstraint.activate([
            sidebarScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            // fullSizeContentView 让玻璃一直铺到标题栏下面；顶部让出红绿灯的高度
            sidebarScroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 30),
            sidebarScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebarScroll.widthAnchor.constraint(equalToConstant: 160),

            scrollView.leadingAnchor.constraint(equalTo: sidebarScroll.trailingAnchor, constant: 4),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 30),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])

        // 最外圈 1pt 高光压在所有内容之上：玻璃的"厚度"靠这一道
        let edge = SettingsWindowEdgeView()
        edge.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(edge)
        NSLayoutConstraint.activate([
            edge.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            edge.topAnchor.constraint(equalTo: root.topAnchor),
            edge.bottomAnchor.constraint(equalTo: root.bottomAnchor)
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
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor,
                                               constant: sectionLabelOffset(for: row))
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

    /// `.sourceList` 的分组行是 19pt、前面还留 13pt 的空档；`.plain` 没有这个节奏。
    /// 为了让整栏和以前逐像素对齐，这里用行高把空档补出来：首组 10+19，其余 13+19。
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard case .section = entries[row] else { return 30 }
        return row == 0 ? 29 : 32
    }

    /// 首组之上补了 10pt、其余组之上补了 13pt，文字得压回分组行自己的那 19pt 里
    private func sectionLabelOffset(for row: Int) -> CGFloat {
        row == 0 ? -5 : -6.5
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = SettingsSidebarRowView()
        view.rowIndex = row
        return view
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebar.selectedRow
        guard entries.indices.contains(row), case .page(let page) = entries[row] else { return }
        guard page != currentPage else { return }
        currentPage = page
        sidebar.enumerateAvailableRowViews { view, _ in view.needsDisplay = true }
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
        case .appearance: buildAppearance(settings)
        case .shortcuts: buildShortcuts()
        case .capture: buildCapture(settings)
        case .annotate: buildAnnotate(settings)
        case .output: buildOutput(settings)
        case .recording: buildRecording(settings)
        case .diagnostics: buildDiagnostics()
        case .about: buildAbout()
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
        let login = GlassSwitch()
        login.state = LoginItem.isEnabled ? .on : .off
        login.target = self
        login.action = #selector(toggleLoginItem(_:))
        append(row("开机时自动启动", "跟着登录项一起起来，不弹 Dock 图标。", control: login))
        append(note("当前状态：\(LoginItem.statusText)"))

        // 外观项已经收进独立「外观」页，这里只留一个入口，不摆两套互相打架的说明
        let appearanceButton = NSButton(title: "打开外观…", target: self, action: #selector(openAppearancePage))
        appearanceButton.bezelStyle = .rounded
        append(row("外观", "主题、透明与动效、工具条顺序都在「外观」页。", control: appearanceButton))

        let warnings = GlassSwitch()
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

    private func buildAppearance(_ settings: AppSettings) {
        let a = settings.appearance

        append(sectionLabel("皮肤"))
        let theme = NSPopUpButton()
        theme.addItems(withTitles: ["跟随系统", "浅色", "深色"])
        theme.selectItem(at: ["system", "light", "dark"].firstIndex(of: a.effectiveTheme) ?? 0)
        theme.target = self
        theme.action = #selector(changeTheme(_:))
        append(row("主题", "整个 App 一起变：工具条、截图遮罩、设置页。改完立即生效。", control: theme))

        append(row("工具条通透度", "越高越透，默认 50。只影响工具条和二级参数条，不动设置窗口。",
                   control: slider(value: (1 - settings.toolbar.glassIntensity) * 100, range: 0...100,
                                   format: "%.0f") { [weak self] value in
            self?.update { $0.toolbar.glassIntensity = 1 - value / 100 }
        }))

        let transparency = NSPopUpButton()
        transparency.addItems(withTitles: ["跟随系统", "始终开启", "关闭"])
        transparency.selectItem(at: ["system", "always", "never"].firstIndex(of: a.effectiveReduceTransparency) ?? 0)
        transparency.target = self
        transparency.action = #selector(changeReduceTransparency(_:))
        append(row("减弱透明", "保留背后的模糊，只压一层约 30% 的底——还看得出是玻璃，不是换成灰块。", control: transparency))

        let motion = NSPopUpButton()
        motion.addItems(withTitles: ["跟随系统", "始终开启", "关闭"])
        motion.selectItem(at: ["system", "always", "never"].firstIndex(of: a.effectiveReduceMotion) ?? 0)
        motion.target = self
        motion.action = #selector(changeReduceMotion(_:))
        append(row("减弱动态效果", "关掉工具条高亮滑动和面板的滑动进场。", control: motion))

        let accent = GlassSwitch()
        accent.state = a.followSystemAccent ? .on : .off
        accent.target = self
        accent.action = #selector(toggleSystemAccent(_:))
        append(row("跟随系统强调色", "默认关，用内置蓝色。开了以后选区边框和选中态跟着「系统设置 → 外观」的强调色。", control: accent))

        append(sectionLabel("工具条"))
        let selection = GlassSwitch()
        selection.state = settings.toolbar.showSelectionTool ? .on : .off
        selection.target = self
        selection.action = #selector(toggleSelectionTool(_:))
        append(row("显示选择工具", "工具条最左的箭头（选中已有标注）。", control: selection))

        append(row("图标大小", "工具条按钮的点尺寸。", control: slider(value: settings.toolbar.iconSize, range: 22...36,
                                                                 format: "%.0f pt") { [weak self] value in
            self?.update { $0.toolbar.iconSize = value }
        }))

        let hover = GlassSwitch()
        hover.state = settings.toolbar.showHoverNames ? .on : .off
        hover.target = self
        hover.action = #selector(toggleHoverNames(_:))
        append(row("悬停显示工具名称", "关掉后鼠标停上去不再弹文字气泡。", control: hover))

        let position = NSPopUpButton()
        position.addItems(withTitles: ["自动（跟选区避让）", "固定下方", "固定上方"])
        position.selectItem(at: ["automatic", "below", "above"].firstIndex(of: settings.toolbar.effectiveStyleBarPosition) ?? 0)
        position.target = self
        position.action = #selector(changeStyleBarPosition(_:))
        append(row("二级参数条位置", "固定后不再自动翻边；上方/下方放不下时会贴屏幕边，不会跑出屏幕。", control: position))

        let resetOrder = NSButton(title: "恢复默认排列", target: self, action: #selector(resetToolbarOrder))
        resetOrder.bezelStyle = .rounded
        append(row("工具顺序与显示", "拖动行换位置，右侧开关控制是否出现在工具条上；至少保留一个。", control: resetOrder))

        let order = ToolbarOrderView(order: settings.toolbar.order, hidden: settings.toolbar.hidden)
        order.onChange = { [weak self] ids, hidden in
            self?.update {
                $0.toolbar.order = ids
                $0.toolbar.hidden = hidden
            }
        }
        append(order)

        append(note("「⋯ 更多」固定在最右，不能隐藏也不能拖动：美化、文字识别、取色挂在它下面。被隐藏的工具只是不在条上出现，快捷键和双击选区照常工作；隐藏当前正在用的工具时，下次截图会回到「选择」。"))

        append(sectionLabel("玻璃微调"))

        append(note("这三个值只改工具条的纱层，不动背后的模糊。滑杆 100 = 各自上限，不是越大越好：浅底顶纱拉满会接近奶白块，中间调兜底拉满会让灰底页发白。改完即时生效，正在截图的工具条也会跟着变。"))

        // 浅底顶纱：0…0.30，默认 0.06（落在 20）
        append(row("浅底玻璃浓度", "往左更透：条面越接近纯模糊，0 = 只剩模糊。往右更实：白纱更重，100 = 0.30，接近奶白块。",
                   control: slider(value: settings.toolbar.effectiveLightSheen / 0.30 * 100,
                                   range: 0...100, format: "%.0f") { [weak self] value in
            self?.update { $0.toolbar.toneLightSheen = value / 100 * 0.30 }
        }))

        // 深底烟熏：0…0.72，默认 0.36（落在 50）
        append(row("深底压暗", "往左更透：烟熏变淡，白图标更贴玻璃，0 = 完全不压。往右更暗：100 = 0.72，深色板感最强（图标仍够亮）。",
                   control: slider(value: settings.toolbar.effectiveDarkSmoke / 0.72 * 100,
                                   range: 0...100, format: "%.0f") { [weak self] value in
            self?.update { $0.toolbar.toneDarkSmoke = value / 100 * 0.72 }
        }))

        // 中间调兜底：0…0.50，默认 0.16（落在 32）
        append(row("中间调兜底", "往左更透：灰底页不再补白纱，0 = 完全不补。往右更白：100 = 0.50，半亮背景会明显发白。",
                   control: slider(value: settings.toolbar.effectiveFloorVeil / 0.50 * 100,
                                   range: 0...100, format: "%.0f") { [weak self] value in
            self?.update { $0.toolbar.toneFloorVeil = value / 100 * 0.50 }
        }))

        let resetGlass = NSButton(title: "恢复默认", target: self, action: #selector(resetGlassTone))
        resetGlass.bezelStyle = .rounded
        append(row("玻璃微调", "三项一起回到 0.06 / 0.36 / 0.16（= 0.4.2 定稿外观）。", control: resetGlass))

        append(sectionLabel("菜单栏"))
        let menuStyle = NSPopUpButton()
        menuStyle.addItems(withTitles: ["只显示图标", "图标与文字"])
        menuStyle.selectItem(at: settings.menuBar.showsTitle ? 1 : 0)
        menuStyle.target = self
        menuStyle.action = #selector(changeMenuBarStyle(_:))
        append(row("菜单栏图标", "默认只显示图标；两种样式鼠标停上去都会显示名称。", control: menuStyle))
    }

    private func buildShortcuts() {
        observeShortcutChanges()
        append(row("截图", "框选、标注、钉图都从这里进。", control: shortcutRecorder(.capture)))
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
        let dim = GlassSwitch()
        dim.state = settings.capture.dimOutsideSelection ? .on : .off
        dim.target = self
        dim.action = #selector(toggleDim(_:))
        append(row("选区外变暗", "让选区更醒目，不影响截出来的图。", control: dim))

        append(row("变暗程度", nil, control: slider(value: settings.capture.dimOpacity, range: 0.1...0.7,
                                                    format: "%.2f") { [weak self] value in
            self?.update { $0.capture.dimOpacity = value }
        }))

        let anchors = GlassSwitch()
        anchors.state = settings.capture.showAnchors ? .on : .off
        anchors.target = self
        anchors.action = #selector(toggleAnchors(_:))
        append(row("选区四角角标", "拖边和拖角时的着力点。", control: anchors))

        let size = GlassSwitch()
        size.state = settings.capture.showSizeHint ? .on : .off
        size.target = self
        size.action = #selector(toggleSizeHint(_:))
        append(row("显示尺寸", "选区旁边实时显示宽×高（点）。", control: size))

        let window = GlassSwitch()
        window.state = settings.capture.autoDetectWindow ? .on : .off
        window.target = self
        window.action = #selector(toggleAutoWindow(_:))
        append(row("自动识别窗口", "鼠标靠近窗口时按窗口边缘吸附。", control: window))

        let cursor = GlassSwitch()
        cursor.state = settings.capture.captureMouseCursor ? .on : .off
        cursor.target = self
        cursor.action = #selector(toggleCaptureCursor(_:))
        append(row("把鼠标指针也截进去", "默认不截，避免截图里多一个箭头。", control: cursor))

        let sound = GlassSwitch()
        sound.state = settings.capture.playSoundOnCopy ? .on : .off
        sound.target = self
        sound.action = #selector(toggleCopySound(_:))
        append(row("复制时播放声音", "截图落盘并复制后响一声。", control: sound))

        // 双击选区「完成截图」后的去向。工具条上的复制/保存是明确指令，不受这里影响。
        let actionPopup = NSPopUpButton()
        actionPopup.addItems(withTitles: ["复制到剪贴板", "保存到默认目录", "钉到屏幕上", "什么都不做"])
        let actionIndex = ["copy", "save", "pin", "none"].firstIndex(of: settings.capture.effectiveAfterCaptureAction) ?? 0
        actionPopup.selectItem(at: actionIndex)
        actionPopup.target = self
        actionPopup.action = #selector(changeAfterCaptureAction(_:))
        append(row("截图完成后", "双击选区时执行这个动作。工具条按钮不受影响。", control: actionPopup))

        // 只在「复制」「钉图」下有意义：保存本身就是存盘，不用再存一份
        if ["copy", "pin"].contains(settings.capture.effectiveAfterCaptureAction) {
            let alongside = GlassSwitch()
            alongside.state = settings.capture.saveCopyAlongside ? .on : .off
            alongside.target = self
            alongside.action = #selector(toggleSaveAlongside(_:))
            append(row("同时存一份到默认目录", "复制/钉图的同时留个文件，省得再手动存。", control: alongside))
        }

        // 翻译接口：系统本地引擎首次翻译要等 19 秒加载模型，云接口一次几百毫秒
        append(heading("翻译接口"))
        let saved = VolcTranslateClient.shared.credentials()
        let akField = NSTextField(string: saved?.accessKey ?? "")
        akField.placeholderString = "Access Key ID"
        akField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        akField.widthAnchor.constraint(equalToConstant: 320).isActive = true
        volcAKField = akField
        append(wideRow("Access Key ID",
                       "火山引擎控制台 → 访问控制 → 密钥管理，创建后复制。",
                       control: akField))

        let skField = NSSecureTextField(string: saved?.secretKey ?? "")
        skField.placeholderString = "Secret Access Key"
        skField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        skField.widthAnchor.constraint(equalToConstant: 320).isActive = true
        volcSKField = skField
        append(wideRow("Secret Access Key",
                       "只存本机钥匙串，不写进配置文件。",
                       control: skField))

        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveVolcKeys))
        saveButton.bezelStyle = .rounded
        let testButton = NSButton(title: "测试翻译", target: self, action: #selector(testVolcKeys))
        testButton.bezelStyle = .rounded
        let status = NSTextField(labelWithString: saved == nil
                                 ? "未配置：翻译走系统本地引擎，首次约 19 秒"
                                 : "已配置：翻译走火山引擎")
        status.font = Theme.Typography.caption
        status.textColor = Theme.Palette.textSecondary
        volcStatusLabel = status
        append(wideRow("接口状态", nil, control: horizontal([saveButton, testButton, status])))

        let enginePopup = NSPopUpButton()
        enginePopup.addItems(withTitles: TranslationEngine.allCases.map { $0.title })
        enginePopup.selectItem(at: TranslationEngine.allCases.firstIndex(of: TranslationEngine.selected) ?? 0)
        enginePopup.target = self
        enginePopup.action = #selector(changeTranslationEngine(_:))
        append(row("翻译引擎", "自动：火山（填了密钥才用）→ B站 Index → MyMemory → 系统本地。", control: enginePopup))
        append(note("填了密钥后，右键翻译直接走火山引擎的「机器翻译」，一次请求几百毫秒；没填或请求失败时，自动退回系统本地翻译兜底。"))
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

        append(note("同一张截图内，各工具的参数各自记忆；新截图从这里的默认值重新开始。截图里临时调过的颜色、粗细和样式不会写回设置。工具条长什么样，去「外观」页调。"))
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

        let system = GlassSwitch()
        system.state = settings.recording.systemAudio ? .on : .off
        system.target = self
        system.action = #selector(toggleSystemAudio(_:))
        append(row("录制系统声音", "录讲解、视频声需要它。", control: system))

        let mic = GlassSwitch()
        mic.state = settings.recording.microphone ? .on : .off
        mic.target = self
        mic.action = #selector(toggleMicrophone(_:))
        append(row("录制麦克风", "和系统声音一起开会叠成回声，一般二选一。", control: mic))

        let cursor = GlassSwitch()
        cursor.state = settings.recording.showCursor ? .on : .off
        cursor.target = self
        cursor.action = #selector(toggleRecordCursor(_:))
        append(row("显示鼠标指针", "演示操作时建议开。", control: cursor))

        let click = GlassSwitch()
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

    private func buildAbout() {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let version = NSTextField(labelWithString: "V\(short) (\(build))")
        version.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        version.textColor = .secondaryLabelColor
        append(row("当前版本", "版本号与构建号。更新只替换应用包，设置和钉图数据都保留。", control: version))

        append(sectionLabel("软件更新"))
        append(UpdateSettingsView())
        append(note("更新只请求 GitHub 的发布接口检查版本，不上传任何数据；下载的安装包会校验版本、SHA-256 和代码签名，通过后才替换当前应用。"))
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

    @objc private func toggleLoginItem(_ sender: GlassSwitch) {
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

    @objc private func togglePermissionWarnings(_ sender: GlassSwitch) {
        update { $0.general.showPermissionWarnings = sender.state == .on }
    }

    @objc private func toggleDim(_ sender: GlassSwitch) { update { $0.capture.dimOutsideSelection = sender.state == .on } }
    @objc private func toggleAnchors(_ sender: GlassSwitch) { update { $0.capture.showAnchors = sender.state == .on } }
    @objc private func toggleSizeHint(_ sender: GlassSwitch) { update { $0.capture.showSizeHint = sender.state == .on } }
    @objc private func toggleAutoWindow(_ sender: GlassSwitch) { update { $0.capture.autoDetectWindow = sender.state == .on } }
    @objc private func toggleCaptureCursor(_ sender: GlassSwitch) { update { $0.capture.captureMouseCursor = sender.state == .on } }
    @objc private func toggleCopySound(_ sender: GlassSwitch) { update { $0.capture.playSoundOnCopy = sender.state == .on } }
    @objc private func toggleSelectionTool(_ sender: GlassSwitch) { update { $0.toolbar.showSelectionTool = sender.state == .on } }

    @objc private func changeTheme(_ sender: NSPopUpButton) {
        let values = ["system", "light", "dark"]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.appearance.theme = values[index] }
        AppearanceRuntime.apply()
    }

    @objc private func changeReduceTransparency(_ sender: NSPopUpButton) {
        let values = ["system", "always", "never"]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.appearance.reduceTransparency = values[index] }
    }

    @objc private func changeReduceMotion(_ sender: NSPopUpButton) {
        let values = ["system", "always", "never"]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.appearance.reduceMotion = values[index] }
    }

    @objc private func toggleSystemAccent(_ sender: GlassSwitch) {
        update { $0.appearance.followSystemAccent = sender.state == .on }
    }

    @objc private func toggleHoverNames(_ sender: GlassSwitch) {
        update { $0.toolbar.showHoverNames = sender.state == .on }
    }

    @objc private func changeStyleBarPosition(_ sender: NSPopUpButton) {
        let values = ["automatic", "below", "above"]
        let index = min(max(0, sender.indexOfSelectedItem), values.count - 1)
        update { $0.toolbar.styleBarPosition = values[index] }
    }

    @objc private func resetGlassTone() {
        update {
            $0.toolbar.toneLightSheen = 0.06
            $0.toolbar.toneDarkSmoke = 0.36
            $0.toolbar.toneFloorVeil = 0.16
        }
        // 必须重建页面：滑杆的位置和数值标签是构建时定的，只写设置不动 UI，
        // 看起来就是"点了没反应"（同 resetToolbarOrder 的处理）
        renderPage()
    }

    @objc private func changeMenuBarStyle(_ sender: NSPopUpButton) {
        update { $0.menuBar.iconStyle = sender.indexOfSelectedItem == 1 ? "iconAndText" : "icon" }
    }

    @objc private func resetToolbarOrder() {
        update {
            $0.toolbar.order = []
            $0.toolbar.hidden = []
        }
        renderPage()
    }
    @objc private func toggleSystemAudio(_ sender: GlassSwitch) { update { $0.recording.systemAudio = sender.state == .on } }
    @objc private func toggleMicrophone(_ sender: GlassSwitch) { update { $0.recording.microphone = sender.state == .on } }
    @objc private func toggleRecordCursor(_ sender: GlassSwitch) { update { $0.recording.showCursor = sender.state == .on } }
    @objc private func toggleClickHighlight(_ sender: GlassSwitch) { update { $0.recording.clickHighlight = sender.state == .on } }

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
        // 「同时存一份」只在复制/钉图下出现
        renderPage()
    }

    @objc private func toggleSaveAlongside(_ sender: GlassSwitch) {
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
        case .appearance:
            update {
                $0.appearance = AppearanceSettings()
                $0.toolbar = ToolbarSettings()
                $0.menuBar = MenuBarSettings()
            }
            AppearanceRuntime.apply()
        case .shortcuts:
            KeyboardShortcuts.reset(.capture, .record)
        case .capture:
            update { $0.capture = CaptureSettings() }
        case .annotate:
            update {
                $0.annotation = AnnotationDefaults()
            }
        case .output:
            update { $0.output = OutputSettings() }
        case .recording:
            update { $0.recording = RecordingSettings() }
        case .diagnostics, .about:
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
    @objc private func openAppearancePage() { select(page: .appearance) }

    private var probeLabel: NSTextField?
    private var volcAKField: NSTextField?
    private var volcSKField: NSTextField?
    private var volcStatusLabel: NSTextField?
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
        let slider = GlassSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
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

    // MARK: 翻译接口

    @objc private func saveVolcKeys() {
        do {
            try VolcTranslateClient.shared.save(accessKey: volcAKField?.stringValue ?? "",
                                                secretKey: volcSKField?.stringValue ?? "")
            volcStatusLabel?.stringValue = "已保存：翻译走火山引擎"
        } catch {
            volcStatusLabel?.stringValue = error.localizedDescription
        }
    }

    @objc private func changeTranslationEngine(_ sender: NSPopUpButton) {
        let index = max(0, min(sender.indexOfSelectedItem, TranslationEngine.allCases.count - 1))
        TranslationEngine.selected = TranslationEngine.allCases[index]
        volcStatusLabel?.stringValue = "翻译引擎已切到：\(TranslationEngine.selected.title)"
    }

    @objc private func testVolcKeys() {
        saveVolcKeys()
        guard VolcTranslateClient.shared.isConfigured else { return }
        volcStatusLabel?.stringValue = "正在测试…"
        Task { @MainActor in
            do {
                let result = try await VolcTranslateClient.shared.translate(["Hello, world"], to: "zh")
                self.volcStatusLabel?.stringValue = "连接正常：\(result.lines.first ?? "")"
            } catch {
                self.volcStatusLabel?.stringValue = "失败：\(error.localizedDescription)"
            }
        }
    }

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
class SettingsRowView: NSStackView {}

/// 一组设置的卡片：圆角底 + 发丝边，行与行之间一条分隔线。
final class SettingsCardView: NSView {

    private let stack = NSStackView()
    private var rowCount = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        // 双层投影由外层 SettingsContentStack 统一画：卡片自己 draw 里的 NSShadow 会被
        // view 边界裁掉，CALayer 又只能挂一层影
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
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25),
                                xRadius: Theme.Radius.panel, yRadius: Theme.Radius.panel)
        Theme.Palette.cardFill.setFill()
        path.fill()
        // 0.5pt 亮边：白底上靠它把卡片边咬出来
        Theme.Palette.cardEdge.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

/// 设置页的内容栈：在卡片底下统一画两层投影。
///
/// 影必须画在卡片「下面」，而卡片自己是半透明面，NSShadow 又会被子视图边界裁掉，
/// 所以放到父栈的 draw 里，并且把卡片内部挖空——只让影落在卡片外圈。
final class SettingsContentStack: NSStackView {

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for card in arrangedSubviews.compactMap({ $0 as? SettingsCardView }) {
            let rect = card.convert(card.bounds, to: self)
            guard rect.insetBy(dx: -30, dy: -30).intersects(dirtyRect) else { continue }
            drawShadow(around: rect)
        }
    }

    private func drawShadow(around rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: Theme.Radius.panel, yRadius: Theme.Radius.panel)

        NSGraphicsContext.saveGraphicsState()
        // 挖掉卡片内部：影只留在外侧，卡片自己的半透明面才不会被二次压暗
        let clip = NSBezierPath(rect: bounds)
        clip.windingRule = .evenOdd
        clip.append(path)
        clip.addClip()

        drawPass(path, color: Theme.Palette.cardShadowTight, offset: 1, blur: 3)
        drawPass(path, color: Theme.Palette.cardShadowWide, offset: 8, blur: 22)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawPass(_ path: NSBezierPath, color: NSColor, offset: CGFloat, blur: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = color
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = NSSize(width: 0, height: -offset)
        shadow.set()
        // 填充只用来投影，内部已被裁掉，颜色不参与显示
        NSColor.white.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 卡片里的分隔线：贴左右边，比系统 separator 更淡
final class SeparatorLine: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.Palette.separator.setFill()
        NSRect(x: 0, y: bounds.midY, width: bounds.width, height: 1).fill()
    }
}

// MARK: - 液态控件

/// 设置页的滑杆：轨道 4pt 不变，已填充改成半透明高亮，圆柄加 1pt 白圈和一点扩散影。
/// 只重画，不接管交互——NSSlider 自己的拖拽/键盘逻辑原样保留。
final class GlassSlider: NSSlider {

    private let railHeight: CGFloat = 4
    /// 系统默认圆柄 18pt，这里保持一致，只换材质
    private let knobDiameter: CGFloat = 18

    override func draw(_ dirtyRect: NSRect) {
        let knob = min(knobDiameter, bounds.height)
        let y = bounds.midY
        let rail = NSRect(x: knob / 2, y: y - railHeight / 2,
                          width: max(bounds.width - knob, railHeight), height: railHeight)

        Theme.Palette.sliderRail.setFill()
        NSBezierPath(roundedRect: rail, xRadius: railHeight / 2, yRadius: railHeight / 2).fill()

        let span = max(maxValue - minValue, 0.0001)
        let progress = CGFloat(min(max((doubleValue - minValue) / span, 0), 1))
        let filledWidth = rail.width * progress
        if filledWidth > 0.5 {
            let filled = NSRect(x: rail.minX, y: rail.minY,
                                width: max(filledWidth, railHeight), height: railHeight)
            Theme.Palette.sliderRailFilled.setFill()
            NSBezierPath(roundedRect: filled, xRadius: railHeight / 2, yRadius: railHeight / 2).fill()
        }

        let knobRect = NSRect(x: rail.minX + filledWidth - knob / 2, y: y - knob / 2,
                              width: knob, height: knob)

        // 影只铺在圆柄外侧，别把圆柄画成实心块
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knobRect).fill()
        NSGraphicsContext.restoreGraphicsState()

        let ring = NSBezierPath(ovalIn: knobRect.insetBy(dx: 0.5, dy: 0.5))
        NSColor.white.withAlphaComponent(0.85).setStroke()
        ring.lineWidth = 1
        ring.stroke()
    }
}

/// 设置页的开关：轨道半透明强调色 + 1pt 内高光，圆点纯白带 1pt 轻影。
///
/// 不复用 `NSSwitch`：系统开关的底在非 key window 下会自己变灰、还带一圈聚焦环，
/// 从外面盖图层压不住。这里整块自绘，点击只需翻转 state 再发一次 action。
class GlassSwitch: NSControl {

    var state: NSControl.StateValue = .off {
        didSet { refresh(animated: true) }
    }

    private let track = CALayer()
    private let knob = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        track.masksToBounds = true
        layer?.addSublayer(track)
        knob.shadowColor = NSColor.black.cgColor
        knob.shadowOpacity = 0.12
        knob.shadowRadius = 1
        knob.shadowOffset = CGSize(width: 0, height: -0.5)
        layer?.addSublayer(knob)
        refresh(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        // 和系统开关同档位，列表里的 .mini 才不会突然变胖
        switch controlSize {
        case .mini: return NSSize(width: 32, height: 18)
        case .small: return NSSize(width: 34, height: 20)
        default: return NSSize(width: 38, height: 22)
        }
    }
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        refresh(animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh(animated: false)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        state = state == .on ? .off : .on
        sendAction(action, to: target)
    }

    override func keyDown(with event: NSEvent) {
        // 空格切换，和系统开关的手感对齐
        guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
        state = state == .on ? .off : .on
        sendAction(action, to: target)
    }

    private func refresh(animated: Bool) {
        guard let host = layer, bounds.width > 2, bounds.height > 2 else { return }
        let height = bounds.height - 2
        let trackRect = CGRect(x: 0, y: 1, width: bounds.width, height: height)
        let knobDiameter = height - 4
        let isOn = state == .on
        let knobX = isOn ? bounds.width - knobDiameter - 2 : 2

        var trackColor = NSColor.clear
        var rim = NSColor.clear
        effectiveAppearance.performAsCurrentDrawingAppearance {
            trackColor = isOn ? Theme.Palette.switchTrackOn : Theme.Palette.switchTrackOff
            rim = isOn ? Theme.Palette.switchRim : .clear
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.16 : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        track.frame = trackRect
        track.cornerRadius = height / 2
        track.backgroundColor = trackColor.cgColor
        track.borderWidth = isOn ? 1 : 0
        track.borderColor = rim.cgColor
        knob.frame = CGRect(x: knobX, y: (bounds.height - knobDiameter) / 2,
                            width: knobDiameter, height: knobDiameter)
        knob.cornerRadius = knobDiameter / 2
        knob.backgroundColor = NSColor.white.cgColor
        CATransaction.commit()
        _ = host
    }

    override func accessibilityValue() -> Any? { state == .on ? 1 : 0 }

    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
}

/// 窗口的玻璃面：左上 → 右下的微渐变，玻璃自带受光/背光，不靠背景给色
final class GlassSurfaceView: NSView {

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let gradient = NSGradient(starting: Theme.Palette.glassTop,
                                        ending: Theme.Palette.glassBottom) else { return }
        gradient.draw(in: bounds, angle: -45)
    }
}

/// 窗口边缘的双层描边：
/// 外圈 0.5pt 冷灰发丝线（白底上把边界咬住），内圈 1pt 垂直渐变高光（模拟曲面折射）。
/// 都按窗口圆角走，否则方角会从圆角玻璃外壳里露出来。
final class SettingsWindowEdgeView: NSView {

    private let radius: CGFloat = 10

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        // 外轮廓：贴最外沿，0.5pt
        let outlineWidth: CGFloat = 0.5
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: outlineWidth / 2, dy: outlineWidth / 2),
                                   xRadius: radius, yRadius: radius)
        Theme.Palette.windowOutline.setStroke()
        outline.lineWidth = outlineWidth
        outline.stroke()

        // 内高光：从外框内侧起 1pt，垂直渐变
        let inset = outlineWidth
        let highlightWidth: CGFloat = 1
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                                 xRadius: radius - inset, yRadius: radius - inset)
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: inset + highlightWidth,
                                                            dy: inset + highlightWidth),
                                 xRadius: radius - inset - highlightWidth,
                                 yRadius: radius - inset - highlightWidth)
        let ring = NSBezierPath()
        ring.windingRule = .evenOdd
        ring.append(outer)
        ring.append(inner)

        NSGraphicsContext.saveGraphicsState()
        ring.addClip()
        NSGradient(starting: Theme.Palette.windowInnerTop,
                   ending: Theme.Palette.windowInnerBottom)?.draw(in: bounds, angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 侧栏选中底托：只调低不透明度，位置和圆角沿用系统那一块
final class SettingsSidebarRowView: NSTableRowView {

    /// 行号由 `rowViewForRow` 注入：`.plain` 表里 `isSelected` 也不一定及时刷新，
    /// 选中态一律拿 `selectedRow` 现场比对，避免底托跟不上点选。
    var rowIndex: Int = -1

    override func draw(_ dirtyRect: NSRect) {
        guard let table = superview as? NSTableView, table.selectedRow == rowIndex else { return }
        let rect = bounds.insetBy(dx: 10, dy: 0)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        Theme.Palette.sidebarSelectionFill.setFill()
        path.fill()
        Theme.Palette.sidebarSelectionBorder.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }
}

/// 顶部对齐的容器：设置页内容永远从顶端往下排
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - 工具条顺序/显隐编辑

/// 外观页里的工具列表：按住行拖动换位置，右侧开关控制显隐。
/// 用 NSTableView 而不是一堆堆叠行，是因为拖拽重排是它自带的能力，不用手写命中判定。
final class ToolbarOrderView: NSView, NSTableViewDataSource, NSTableViewDelegate {

    private let table = NSTableView()
    private let scroll = NSScrollView()
    private var ids: [String] = []
    private var hiddenIDs: Set<String> = []
    var onChange: (([String], [String]) -> Void)?

    private let rowHeight: CGFloat = 30

    init(order: [String], hidden: [String]) {
        super.init(frame: .zero)
        self.ids = ToolbarOrder.normalizedOrder(order)
        self.hiddenIDs = Set(hidden)
        translatesAutoresizingMaskIntoConstraints = false

        table.dataSource = self
        table.delegate = self
        table.headerView = nil
        table.rowHeight = rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.style = .plain
        table.registerForDraggedTypes([.string])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.draggingDestinationFeedbackStyle = .gap
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tool"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)

        scroll.documentView = table
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // 和上面的设置卡片同一张脸：半透明亮面 + 发丝边，列表才不会像浮在页面上
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = Theme.Radius.panel
        box.borderWidth = 1
        box.borderColor = Theme.Palette.border
        box.fillColor = Theme.Palette.cardFill
        box.translatesAutoresizingMaskIntoConstraints = false
        addSubview(box)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(ids.count) * rowHeight + 18)
    }

    // MARK: 数据

    func numberOfRows(in tableView: NSTableView) -> Int { ids.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard ids.indices.contains(row), let action = ToolbarAction(rawValue: ids[row]) else { return nil }
        let cell = NSTableCellView()

        let handle = NSImageView()
        handle.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .regular))
        handle.contentTintColor = .tertiaryLabelColor
        handle.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: action.accessibilityLabel)
        label.font = Theme.Typography.body
        label.translatesAutoresizingMaskIntoConstraints = false

        let toggle = ToolbarOrderSwitch()
        toggle.toolID = action.rawValue
        toggle.state = hiddenIDs.contains(action.rawValue) ? .off : .on
        toggle.controlSize = .mini
        toggle.target = self
        toggle.action = #selector(toggleVisibility(_:))
        toggle.setAccessibilityLabel("在工具条上显示\(action.accessibilityLabel)")
        toggle.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(handle)
        cell.addSubview(icon)
        cell.addSubview(label)
        cell.addSubview(toggle)
        NSLayoutConstraint.activate([
            handle.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            handle.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            handle.widthAnchor.constraint(equalToConstant: 14),
            icon.leadingAnchor.constraint(equalTo: handle.trailingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            toggle.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            toggle.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -8)
        ])
        return cell
    }

    // MARK: 拖拽

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard ids.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(ids[row], forType: .string)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard dropOperation == .above else { return [] }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let id = info.draggingPasteboard.string(forType: .string),
              let from = ids.firstIndex(of: id) else { return false }
        let target = row > from ? row - 1 : row
        ids = ToolbarOrder.move(order: ids, from: from, to: target)
        table.reloadData()
        onChange?(ids, ids.filter { hiddenIDs.contains($0) })
        return true
    }

    @objc private func toggleVisibility(_ sender: ToolbarOrderSwitch) {
        guard let id = sender.toolID else { return }
        if sender.state == .off {
            // 全隐会让工具条剩一条空玻璃，最后一个可见项不允许关
            guard hiddenIDs.count + 1 < ids.count else {
                sender.state = .on
                NSSound.beep()
                return
            }
            hiddenIDs.insert(id)
        } else {
            hiddenIDs.remove(id)
        }
        onChange?(ids, ids.filter { hiddenIDs.contains($0) })
    }
}

private final class ToolbarOrderSwitch: GlassSwitch {
    var toolID: String?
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

