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

    private(set) var selectionRange: ClosedRange<Int>?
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
        addCursorRect(bounds, cursor: .iBeam)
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
        return model.text(in: selectionRange)
    }

    var allText: String { model.text }

    /// 复制用：把容器折行的软换行拼回段落（中文不加空格，英文补空格）
    var selectedTextReflowed: String {
        guard let selectionRange else { return "" }
        return model.reflowedText(in: selectionRange)
    }

    var allTextReflowed: String {
        guard !model.chars.isEmpty else { return "" }
        return model.reflowedText(in: 0...(model.chars.count - 1))
    }

    func selectAll() {
        guard let first = model.chars.indices.first, let last = model.chars.indices.last else { return }
        selectionRange = first...last
        needsDisplay = true
    }

    /// 供自检与单测直接设定选区（真实交互走鼠标）
    func select(range: ClosedRange<Int>) {
        selectionRange = range
        needsDisplay = true
    }

    func clearSelection() {
        selectionRange = nil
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
        // 悬停：轻量反馈，只给一个字大小的淡蓝底，不描边不闪
        if let hoverIndex, model.chars.indices.contains(hoverIndex) {
            let char = model.chars[hoverIndex]
            if char.rect.width > 0 {
                Theme.Palette.accent.withAlphaComponent(0.14).setFill()
                viewRect(char.rect).fill()
            }
        }

        guard let selectionRange else { return }
        for rect in model.rects(in: selectionRange) {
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
        selectionRange = index...index
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let anchor = anchorIndex else { return }
        guard let index = model.characterIndex(at: normalized(point)) else { return }
        selectionRange = model.selectedRange(anchor: anchor, current: index)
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
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "复制选中文字", action: #selector(copySelection), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = selectedText.isEmpty == false
        menu.addItem(copyItem)
        let allItem = NSMenuItem(title: "复制全部文字", action: #selector(copyAll), keyEquivalent: "")
        allItem.target = self
        menu.addItem(allItem)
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
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copySelection() { onCopySelection?() }
    @objc private func copyAll() { onCopyAll?() }
    @objc private func pinText() { onPinText?() }
    @objc private func toggleList() { onToggleList?() }
    @objc private func showTable() { onShowTable?() }
    @objc private func exitMode() { onExit?() }
}
