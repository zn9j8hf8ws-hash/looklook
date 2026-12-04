import AppKit

/// 截图里的候选表格预览：只画行列分隔线，不接收鼠标，不改动截图像素。
final class TableOverlayView: NSView {

    let grid: TableGrid

    init(frame: NSRect, grid: TableGrid) {
        self.grid = grid
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        // 只画内部分隔线：外框位置没法从文字推断，画了就是假边界
        let columnEdges = grid.columnDividers.map { bounds.minX + $0 * bounds.width }
        let rowEdges = grid.rowDividers.map { bounds.minY + $0 * bounds.height }

        Theme.Palette.accent.withAlphaComponent(0.42).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        // 每行单独画竖线：跨列格子的内部不画线
        for row in 0..<grid.rowCount {
            guard rowEdges.count > row + 1 else { break }
            let top = rowEdges[row], bottom = rowEdges[row + 1]
            for index in grid.columnDividers.indices {
                if grid.span(coveringRow: row, column: index) != nil,
                   grid.span(coveringRow: row, column: index + 1) != nil { continue }
                let x = columnEdges[index]
                path.move(to: CGPoint(x: x, y: bottom))
                path.line(to: CGPoint(x: x, y: top))
            }
        }
        for y in rowEdges {
            path.move(to: CGPoint(x: bounds.minX, y: y))
            path.line(to: CGPoint(x: bounds.maxX, y: y))
        }
        path.stroke()
    }
}

/// 截图界面内的表格面板：预览二维数据、改单元格、复制 TSV、贴成表格。
///
/// 不是独立结果窗口：和文字面板一样属于本次截图会话，退出截图即消失。
final class TablePanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate {

    var onGridChange: ((TableGrid) -> Void)?
    var onCopyTSV: (() -> Void)?
    var onPinTable: (() -> Void)?
    var onRetry: (() -> Void)?
    var onSwitchToText: (() -> Void)?
    var onCollapse: (() -> Void)?
    /// Esc：从表格模式退回文字选字，识别结果不丢
    var onEscape: (() -> Void)?

    private(set) var grid: TableGrid
    private var tableView: NSTableView?
    private var headerLabel: NSTextField?
    private var warningLabel: NSTextField?

    private static let width: CGFloat = 520
    private static let height: CGFloat = 360

    init(grid: TableGrid) {
        self.grid = grid
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        buildContent()
        applyGrid()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func update(grid: TableGrid) {
        self.grid = grid
        applyGrid()
    }

    private func applyGrid() {
        let low = grid.isLowConfidence
        headerLabel?.stringValue = "表格 · \(grid.rowCount) 行 × \(grid.columnCount) 列"
            + (low ? " · 结构不确定，请核对" : "")
        headerLabel?.textColor = low ? .systemOrange : .secondaryLabelColor
        if let warning = grid.warnings.first {
            warningLabel?.stringValue = warning
            warningLabel?.textColor = .systemOrange
        } else if !grid.spans.isEmpty {
            warningLabel?.stringValue = "含 \(grid.spans.count) 处跨列合并"
            warningLabel?.textColor = .secondaryLabelColor
        } else {
            warningLabel?.stringValue = ""
        }
        tableView?.reloadData()
    }

    // MARK: - 布局

    private func buildContent() {
        let root = NSView()
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = Theme.Radius.panel
        container.layer?.masksToBounds = true

        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = Theme.Palette.elevated.cgColor
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(backdrop)

        let border = HairlineBorder(cornerRadius: Theme.Radius.panel)
        border.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(border)

        let header = NSTextField(labelWithString: "表格")
        header.font = Theme.Typography.section
        header.textColor = .secondaryLabelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        let warning = NSTextField(labelWithString: "")
        warning.font = Theme.Typography.caption
        warning.textColor = .systemOrange
        warning.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let table = NSTableView()
        table.style = .plain
        table.rowHeight = 24
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        // 系统交替行色比抬升面暗一大截，在新面板上会变成"黑井"；改由 TableRowBackground 自己铺
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.headerView = TableHeaderView()
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = table

        let rows = NSStackView(views: [
            rowStack([makeButton("复制 TSV", #selector(copyTSV)),
                      makeButton("贴为表格", #selector(pinTable)),
                      makeButton("重新识别", #selector(retry)),
                      makeButton("切回文字", #selector(switchToText))]),
            rowStack([spacer(), makeButton("收起", #selector(collapse))]),
        ])
        rows.orientation = .vertical
        rows.spacing = Theme.Spacing.s
        rows.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(header)
        container.addSubview(warning)
        container.addSubview(scroll)
        container.addSubview(rows)
        root.addSubview(container)
        container.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: container.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            border.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            border.topAnchor.constraint(equalTo: container.topAnchor),
            border.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.topAnchor.constraint(equalTo: root.topAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            header.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),

            warning.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            warning.leadingAnchor.constraint(equalTo: header.trailingAnchor, constant: 8),
            warning.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -12),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Theme.Spacing.s),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: rows.topAnchor, constant: -Theme.Spacing.s),

            rows.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            rows.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            rows.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
        ])

        contentView = root
        headerLabel = header
        warningLabel = warning
        tableView = table
        rebuildColumns()
    }

    private func rebuildColumns() {
        guard let table = tableView else { return }
        for column in table.tableColumns { table.removeTableColumn(column) }
        for index in 0..<grid.columnCount {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(index)"))
            column.title = "列 \(index + 1)"
            column.headerCell.font = Theme.Typography.caption
            column.width = 96
            table.addTableColumn(column)
        }
        table.frame = NSRect(x: 0, y: 0,
                            width: CGFloat(grid.columnCount) * 96,
                            height: CGFloat(grid.rowCount) * table.rowHeight)
        fitHeightToContent()
    }

    /// 高度跟着内容走：标题 12+17+8 / 表格行 / 8 / 两排按钮 / 12 底边。
    /// 行数少时不再留一大块空，行数多时最多长到 520 再滚动（用户 2026-12-04 认可方向）
    private func fitHeightToContent() {
        // 37 标题 / 表头 24 / 表格与按钮之间 8 / 按钮两排 26+8+24 / 底边 12
        let chrome: CGFloat = 37 + 24 + 8 + 26 + 8 + 24 + 12
        let rowsHeight = CGFloat(grid.rowCount) * 24
        let height = min(520, max(200, chrome + rowsHeight))
        setContentSize(NSSize(width: Self.width, height: height))
        contentView?.layoutSubtreeIfNeeded()
    }

    private func rowStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        return stack
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?(); return }
        super.keyDown(with: event)
    }

    // MARK: - 表格数据

    func numberOfRows(in tableView: NSTableView) -> Int { grid.rowCount }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = TableRowBackground()
        view.stripe = row % 2 == 1
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let identifier = tableColumn?.identifier.rawValue,
              let column = Int(identifier.dropFirst()) else { return nil }
        let cell = TableCellView()
        let field = cell.field
        field.stringValue = grid.rows[row][column]
        field.tag = row * 1000 + column
        field.target = self
        field.action = #selector(commitCell(_:))
        return cell
    }

    @objc private func commitCell(_ sender: NSTextField) {
        let row = sender.tag / 1000
        let column = sender.tag % 1000
        guard grid.rows.indices.contains(row), grid.rows[row].indices.contains(column) else { return }
        grid.rows[row][column] = sender.stringValue
        onGridChange?(grid)
    }

    // MARK: - 动作

    @objc private func copyTSV() {
        onGridChange?(grid)
        onCopyTSV?()
    }

    @objc private func pinTable() {
        onGridChange?(grid)
        onPinTable?()
    }

    @objc private func retry() { onRetry?() }
    @objc private func switchToText() { onSwitchToText?() }
    @objc private func collapse() { onCollapse?() }
}


/// 表格面板里的可编辑单元格：一个点一下就能改的 NSTextField。
///
/// 用约束钉住，而不是 frame + autoresizing：后者在 NSTableView 复用单元格时
/// 拿不到最终高度，文字会贴在格子顶上（用户 2026-12-04 指出的就是这个问题）。
/// 表头：NSTableHeaderView 默认铺系统深灰，在新面板上是一条黑带；
/// 改成铺同一个抬升面 + 发丝线，文字走 caption 令牌。
private final class TableHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.Palette.elevated.setFill()
        bounds.fill()
        Theme.Palette.borderSubtle.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()

        guard let table = tableView else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.Typography.caption,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for (index, column) in table.tableColumns.enumerated() {
            let rect = headerRect(ofColumn: index)
            guard rect.width > 4 else { continue }
            let title = column.headerCell.stringValue as NSString
            let size = title.size(withAttributes: attributes)
            title.draw(at: NSPoint(x: rect.minX + Theme.Spacing.s,
                                   y: rect.midY - size.height / 2),
                       withAttributes: attributes)
        }
    }
}

/// 行底：铺面板的抬升面，奇数行只叠 3% 白，隔行仍可辨认
private final class TableRowBackground: NSTableRowView {
    var stripe = false

    override func drawBackground(in dirtyRect: NSRect) {
        Theme.Palette.elevated.setFill()
        dirtyRect.fill()
        guard stripe else { return }
        NSColor.white.withAlphaComponent(0.03).setFill()
        dirtyRect.fill()
    }
}

final class TableCellView: NSView {

    let field: NSTextField

    override init(frame frameRect: NSRect) {
        field = NSTextField(frame: .zero)
        super.init(frame: frameRect)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.font = Theme.Typography.caption
        field.lineBreakMode = .byTruncatingTail
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            field.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
