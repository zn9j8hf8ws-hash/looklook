import AppKit

/// 原截图上的文字选择层：铺在选区之上，负责命中、拖选、悬停反馈与选区绘制。
///
/// 它只认归一化坐标（Vision 那套，原点左下），换算到视图坐标只发生在绘制与命中两处，
/// 避免和截图会话的 quartz / appKit 两套全局坐标搅在一起。
final class OCROverlayView: NSView {

    let model: OCRSelectionModel

    /// 右键菜单与快捷键需要的动作，由 CaptureSession 注入
    var onCopySelection: (() -> Void)?
    var onCopyAll: (() -> Void)?
    var onPinText: (() -> Void)?
    var onToggleList: (() -> Void)?
    var onShowTable: (() -> Void)?
    var onExit: (() -> Void)?
    var onTranslate: (() -> Void)?

    /// 文字层是否接管鼠标：选择工具下才接；按 ⌥ 时一律让位给框选/移选区
    var isTextLayerActive: (() -> Bool)?

    private(set) var selectionRange: ClosedRange<Int>?
    /// 竖向拖动时锚点所在列；非空时只高亮/复制这一列，避免线性区间把邻列的字一起带进来
    private var selectionColumn: Int?
    /// 按下时的位置（归一化）：判拖动方向用，避免同列竖向拖动被末字的位置带偏
    private var anchorPoint: CGPoint?
    private var anchorIndex: Int?
    private var hoverIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    init(frame: NSRect, model: OCRSelectionModel) {
        self.model = model
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        // ⌥ 按住时文字层已让位，光标也必须跟着变回框选，不然「看着能选、点了却拖框」
        guard !NSEvent.modifierFlags.contains(.option) else { return }
        // 标注工具激活时文字层整体让位，同样不能铺 iBeam
        guard isTextLayerActive?() ?? true else { return }
        // 只给文字行铺 iBeam：空白处应当是框选的十字，不能整块都显示文本光标
        for box in model.lineBoxes {
            let rect = viewRect(box).insetBy(dx: -2, dy: -1)
            guard !rect.isEmpty else { continue }
            addCursorRect(rect, cursor: .iBeam)
        }
    }

    /// 命中判定：只有「OCR 文字选择模式」下、且落在文字行上才接鼠标，其余一律交给下面的框选层
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        guard OCRHitPolicy.acceptsMouse(lineBoxes: model.lineBoxes,
                                        normalizedPoint: normalized(local),
                                        textLayerActive: isTextLayerActive?() ?? false) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - 文本

    var selectedText: String {
        guard let selectionRange else { return "" }
        return model.text(in: selectionRange, column: selectionColumn)
    }

    var allText: String { model.text }

    /// 翻译用：按段落切开（段内软换行已拼好，段间保留断开）
    var selectedParagraphs: [String] {
        guard let selectionRange else { return [] }
        return model.paragraphs(in: selectionRange, column: selectionColumn)
    }

    /// 复制用：把容器折行的软换行拼回段落（中文不加空格，英文补空格）
    var selectedTextReflowed: String {
        guard let selectionRange else { return "" }
        return model.reflowedText(in: selectionRange, column: selectionColumn)
    }

    var allTextReflowed: String {
        guard !model.chars.isEmpty else { return "" }
        return model.reflowedText(in: 0...(model.chars.count - 1))
    }

    func selectAll() {
        guard let first = model.chars.indices.first, let last = model.chars.indices.last else { return }
        selectionRange = first...last
        selectionColumn = nil
        needsDisplay = true
    }

    /// 供自检与单测直接设定选区（真实交互走鼠标）
    func select(range: ClosedRange<Int>) {
        selectionRange = range
        selectionColumn = nil
        needsDisplay = true
    }

    func clearSelection() {
        selectionRange = nil
        selectionColumn = nil
        anchorPoint = nil
        anchorIndex = nil
        needsDisplay = true
    }

    // MARK: - 坐标

    // 视图是 y 向上（AppKit 默认），Vision 也是 y 向上，两边同向，直接线性映射即可。
    // 之前按 flipped 视图写成了 maxY - y，结果高亮整块掉到选区底部。
    private func normalized(_ point: CGPoint) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(x: (point.x - bounds.minX) / bounds.width,
                       y: (point.y - bounds.minY) / bounds.height)
    }

    private func viewRect(_ normalized: CGRect) -> CGRect {
        CGRect(x: bounds.minX + normalized.minX * bounds.width,
               y: bounds.minY + normalized.minY * bounds.height,
               width: normalized.width * bounds.width,
               height: normalized.height * bounds.height)
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        // 普通截图模式：数据留着但不画，避免看着像还处于选字状态
        guard isTextLayerActive?() ?? false else { return }
        // 悬停：轻量反馈，只给一个字大小的淡蓝底，不描边不闪
        if let hoverIndex, model.chars.indices.contains(hoverIndex) {
            let char = model.chars[hoverIndex]
            if char.rect.width > 0 {
                Theme.Palette.accent.withAlphaComponent(0.14).setFill()
                viewRect(char.rect).fill()
            }
        }

        guard let selectionRange else { return }
        for rect in model.rects(in: selectionRange, column: selectionColumn) {
            let local = viewRect(rect)
            Theme.Palette.accent.withAlphaComponent(0.32).setFill()
            local.fill()
            Theme.Palette.accent.withAlphaComponent(0.75).setStroke()
            let border = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            border.stroke()
        }
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = model.characterIndex(at: normalized(point)) else {
            clearSelection()
            return
        }
        anchorIndex = index
        anchorPoint = normalized(point)
        selectionColumn = nil
        selectionRange = index...index
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let anchor = anchorIndex else { return }
        guard let index = model.characterIndex(at: normalized(point)) else { return }
        selectionRange = model.selectedRange(anchor: anchor, current: index)
        if let start = anchorPoint {
            selectionColumn = model.selectionColumn(anchor: anchor, from: start, to: normalized(point))
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let range = selectionRange, range.lowerBound == range.upperBound else { return }
        // 单击选一个字：保留高亮，方便直接 ⌘C
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = model.characterIndex(at: normalized(point))
        if index != hoverIndex {
            hoverIndex = index
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverIndex != nil {
            hoverIndex = nil
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        NSMenu.popUpContextMenu(makeMenu(), with: event, for: self)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "复制选中文字", action: #selector(copySelection), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = selectedText.isEmpty == false
        menu.addItem(copyItem)
        let allItem = NSMenuItem(title: "复制全部文字", action: #selector(copyAll), keyEquivalent: "")
        allItem.target = self
        menu.addItem(allItem)
        let translateItem = NSMenuItem(title: "翻译", action: #selector(translate), keyEquivalent: "")
        translateItem.target = self
        translateItem.isEnabled = selectedText.isEmpty == false
        menu.addItem(translateItem)
        menu.addItem(.separator())
        let pinItem = NSMenuItem(title: "贴为文字", action: #selector(pinText), keyEquivalent: "")
        pinItem.target = self
        menu.addItem(pinItem)
        let tableItem = NSMenuItem(title: "表格模式", action: #selector(showTable), keyEquivalent: "")
        tableItem.target = self
        menu.addItem(tableItem)
        let listItem = NSMenuItem(title: "文字列表模式", action: #selector(toggleList), keyEquivalent: "")
        listItem.target = self
        menu.addItem(listItem)
        menu.addItem(.separator())
        let exitItem = NSMenuItem(title: "退出选字", action: #selector(exitMode), keyEquivalent: "")
        exitItem.target = self
        menu.addItem(exitItem)
        return menu
    }

    @objc private func copySelection() { onCopySelection?() }
    @objc private func copyAll() { onCopyAll?() }
    @objc private func pinText() { onPinText?() }
    @objc private func toggleList() { onToggleList?() }
    @objc private func showTable() { onShowTable?() }
    @objc private func exitMode() { onExit?() }
    @objc private func translate() { onTranslate?() }

    /// 从外层转发右键时用：在指定点弹出同一份菜单
    func popUpMenu(at localPoint: CGPoint) {
        let menu = makeMenu()
        menu.popUp(positioning: nil, at: localPoint, in: self)
    }
}
