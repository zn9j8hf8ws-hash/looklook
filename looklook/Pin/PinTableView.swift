import AppKit

/// 表格钉图的内容视图：底层是 `TableGrid` 二维数据，不是渲染好的位图。
///
/// 交互（手册 §8）：
/// - 单击选格、拖动/Range 选区域、⌘C 复制选区 TSV；
/// - 双击单元格改字，回车提交、Esc 取消；
/// - 普通滚轮滚内容（表比窗口高时）、⌘+滚轮缩放字号、⌥+滚轮透明度；
/// - 右键复制选区 / 复制整表 / 关闭。
final class PinTableView: NSView {

    private weak var pin: PinWindow?
    private(set) var grid: TableGrid
    private var displayScale: CGFloat = 1
    private var zoomGate = PinZoomGate()
    private var scrollOffset: CGFloat = 0

    private var selection: (rows: ClosedRange<Int>, columns: ClosedRange<Int>)?
    private var dragAnchor: (row: Int, column: Int)?
    private var editor: NSTextField?
    private var editingCell: (row: Int, column: Int)?

    static let padding: CGFloat = 8
    static let minimumFontSize: CGFloat = 11

    init(frame: CGRect, window: PinWindow?, grid: TableGrid) {
        self.pin = window
        self.grid = grid
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setDisplayScale(_ value: CGFloat) {
        displayScale = min(3, max(0.5, value))
        needsDisplay = true
    }

    // MARK: - 几何

    private var contentRect: CGRect {
        bounds.insetBy(dx: Self.padding, dy: Self.padding)
    }

    /// 各列在视图里的 x 边界（从左到右），最后一个直接贴右边
    private var columnEdges: [CGFloat] {
        let rect = contentRect
        let edges = [rect.minX] + grid.columnDividers.map { rect.minX + $0 * rect.width } + [rect.maxX]
        return edges
    }

    /// 各行在视图里的 y 边界（从上到下，AppKit y 向上所以先大后小）
    private func rowEdges() -> [CGFloat] {
        let rect = contentRect
        return [rect.maxY] + grid.rowDividers.map { rect.minY + $0 * rect.height } + [rect.minY]
    }

    private func cellRect(row: Int, columns range: ClosedRange<Int>) -> CGRect? {
        let columns = columnEdges
        let rows = rowEdges()
        guard rows.indices.contains(row), rows.indices.contains(row + 1),
              columns.indices.contains(range.lowerBound), columns.indices.contains(range.upperBound + 1) else { return nil }
        let top = rows[row], bottom = rows[row + 1]
        let left = columns[range.lowerBound], right = columns[range.upperBound + 1]
        return CGRect(x: left, y: bottom, width: max(0, right - left), height: max(0, top - bottom))
    }

    private func cellRect(row: Int, column: Int) -> CGRect? {
        cellRect(row: row, columns: column...column)
    }

    /// 一行里实际的格子：跨列格子合成一块，被盖住的列不再单独画
    private func cellsInRow(_ row: Int) -> [(columns: ClosedRange<Int>, rect: CGRect)] {
        var result: [(ClosedRange<Int>, CGRect)] = []
        var column = 0
        while column < grid.columnCount {
            if let span = grid.span(coveringRow: row, column: column) {
                if let rect = cellRect(row: row, columns: span.columns) {
                    result.append((span.columns, rect))
                }
                column = span.columns.upperBound + 1
            } else {
                if let rect = cellRect(row: row, column: column) {
                    result.append((column...column, rect))
                }
                column += 1
            }
        }
        return result
    }

    private func cell(at point: CGPoint) -> (row: Int, column: Int)? {
        for row in 0..<grid.rowCount {
            for item in cellsInRow(row) where item.rect.contains(point) {
                return (row, item.columns.lowerBound)
            }
        }
        return nil
    }

    /// 选到被合并单元格盖住的格子时，归到左上角那一格
    private func anchorCell(_ cell: (row: Int, column: Int)) -> (row: Int, column: Int) {
        guard let span = grid.span(coveringRow: cell.row, column: cell.column) else { return cell }
        return (span.rows.lowerBound, span.columns.lowerBound)
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()

        let lineColor = NSColor.separatorColor
        lineColor.setStroke()
        let columns = columnEdges
        let rows = rowEdges()
        let path = NSBezierPath()
        path.lineWidth = 1
        // 竖线分段画：跨列格子的内部不画线
        for row in 0..<grid.rowCount {
            guard rows.indices.contains(row + 1) else { break }
            let top = rows[row], bottom = rows[row + 1]
            for divider in grid.columnDividers.indices {
                let left = divider, right = divider + 1
                if grid.span(coveringRow: row, column: left) != nil,
                   grid.span(coveringRow: row, column: right) != nil { continue }
                let x = columns[divider + 1]
                path.move(to: CGPoint(x: x, y: bottom))
                path.line(to: CGPoint(x: x, y: top))
            }
        }
        for y in rows {
            path.move(to: CGPoint(x: contentRect.minX, y: y))
            path.line(to: CGPoint(x: contentRect.maxX, y: y))
        }
        path.stroke()

        drawSelection()

        let font = NSFont.systemFont(ofSize: max(Self.minimumFontSize, 12 * displayScale))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        context?.clip(to: contentRect)
        for row in 0..<grid.rowCount {
            for item in cellsInRow(row) {
                let rect = item.rect
                let text = grid.rows[row][item.columns.lowerBound]
                guard !text.isEmpty else { continue }
                let inset = rect.insetBy(dx: 5, dy: 2)
                let offsetY = scrollOffset
                let drawRect = inset.offsetBy(dx: 0, dy: offsetY)
                guard drawRect.maxY > contentRect.minY, drawRect.minY < contentRect.maxY else { continue }
                (text as NSString).draw(in: drawRect, withAttributes: attributes)
            }
        }
        context?.restoreGState()
    }

    private func drawSelection() {
        guard let selection else { return }
        var union: CGRect = .null
        for row in selection.rows {
            for item in cellsInRow(row) where item.columns.overlaps(selection.columns) {
                union = union.isNull ? item.rect : union.union(item.rect)
            }
        }
        guard !union.isNull else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        union.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
        let border = NSBezierPath(rect: union.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    // MARK: - 选择

    override func mouseDown(with event: NSEvent) {
        guard editor == nil else { return }
        pin?.orderFrontRegardless()
        pin?.makeKey()
        window?.makeFirstResponder(self)

        guard let hit = cell(at: convert(event.locationInWindow, from: nil)) else {
            selection = nil
            needsDisplay = true
            return
        }
        let anchor = anchorCell(hit)
        if event.clickCount == 2 {
            beginEditing(row: anchor.row, column: anchor.column)
            return
        }
        selection = (anchor.row...anchor.row, anchor.column...anchor.column)
        dragAnchor = event.modifierFlags.contains(.shift) ? dragAnchor : anchor
        if dragAnchor == nil { dragAnchor = anchor }
        if event.modifierFlags.contains(.shift), let start = dragAnchor {
            selection = (min(start.row, anchor.row)...max(start.row, anchor.row),
                         min(start.column, anchor.column)...max(start.column, anchor.column))
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard editor == nil, let start = dragAnchor,
              let hit = cell(at: convert(event.locationInWindow, from: nil)) else { return }
        let anchor = anchorCell(hit)
        selection = (min(start.row, anchor.row)...max(start.row, anchor.row),
                     min(start.column, anchor.column)...max(start.column, anchor.column))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if editor == nil { dragAnchor = selection.map { ($0.rows.lowerBound, $0.columns.lowerBound) } }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
            copySelection()
            return
        }
        if event.keyCode == 53 {
            selection = nil
            needsDisplay = true
            return
        }
        super.keyDown(with: event)
    }

    func copySelection() {
        guard let text = selectedTSV(), !text.isEmpty else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func selectedTSV() -> String? {
        guard let selection else { return nil }
        return grid.tsv(rowRange: selection.rows, columnRange: selection.columns)
    }

    // MARK: - 编辑

    private func beginEditing(row: Int, column: Int) {
        let columns = grid.span(coveringRow: row, column: column)?.columns ?? (column...column)
        guard let rect = cellRect(row: row, columns: columns) else { return }
        let field = NSTextField(frame: rect.insetBy(dx: 1, dy: 1))
        field.stringValue = grid.rows[row][column]
        field.font = NSFont.systemFont(ofSize: max(Self.minimumFontSize, 12 * displayScale))
        field.isBordered = true
        field.drawsBackground = true
        field.target = self
        field.action = #selector(commitField)
        addSubview(field)
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        editor = field
        editingCell = (row, column)
    }

    @objc private func commitField() {
        guard let field = editor, let cell = editingCell else { return }
        grid.rows[cell.row][cell.column] = field.stringValue
        finishEditing()
    }

    private func finishEditing() {
        editor?.removeFromSuperview()
        editor = nil
        editingCell = nil
        needsDisplay = true
        pin?.tableDidChange(grid)
    }

    // MARK: - 滚轮 / 右键

    override func scrollWheel(with event: NSEvent) {
        let steps = zoomGate.steps(now: event.timestamp,
                                   phase: event.phase,
                                   momentumPhase: event.momentumPhase,
                                   isPrecise: event.hasPreciseScrollingDeltas,
                                   delta: event.scrollingDeltaY)
        guard steps != 0 else { return }
        if event.modifierFlags.contains(.command) {
            guard let pin else { return }
            pin.applyScale(PinGeometry.scaled(pin.scale, steps: steps))
        } else if event.modifierFlags.contains(.option) {
            guard let pin else { return }
            pin.applyOpacity(PinGeometry.opacity(pin.imageOpacity, steps: steps))
        } else {
            let overflow = max(0, bounds.height - contentRect.height)
            guard overflow > 0 else { return }
            scrollOffset = min(overflow, max(0, scrollOffset - CGFloat(steps) * 24))
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "复制选中单元格", action: #selector(copySelectionAction), keyEquivalent: "").target = self
        menu.addItem(withTitle: "复制整表（TSV）", action: #selector(copyAllAction), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关闭这张钉图", action: #selector(closePin), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copySelectionAction() { copySelection() }

    @objc private func copyAllAction() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(grid.tsv(), forType: .string)
    }

    @objc private func closePin() {
        guard let pin else { return }
        PinManager.shared.close(pin)
    }
}
