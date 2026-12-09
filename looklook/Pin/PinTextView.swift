import AppKit

/// 文字钉图的内容视图：排版走 `TextLayoutEngine`（和标注文字同一套），不把文字烧成位图。
///
/// 交互约定（手册 §7 第 8 条）：
/// - 普通滚轮：内容滚动（文字比窗口高时）
/// - ⌘+滚轮：缩放（改字号，窗口跟着变）
/// - ⌥+滚轮：透明度
/// - 双击：进入编辑，Esc / ⌘Return 结束并保留
final class PinTextView: NSView, NSTextViewDelegate {

    static let padding: CGFloat = 10
    static let maxWidth: CGFloat = 360
    static let maxHeight: CGFloat = 520

    private unowned let pin: PinWindow
    private var text: String
    private var style: AnnotationStyle
    private var displayScale: CGFloat = 1
    private var scrollOffset: CGFloat = 0
    private var editor: NSTextView?
    private var zoomGate = PinZoomGate()

    /// 文字钉图不靠窗口拉伸缩放：改字号，再按新尺寸重排窗口
    func setDisplayScale(_ value: CGFloat) {
        displayScale = min(3, max(0.5, value))
        relayout()
    }

    init(frame: CGRect, window: PinWindow, text: String, style: AnnotationStyle) {
        self.pin = window
        self.text = text
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - 排版

    /// 当前按字号缩放后的样式
    private var effectiveStyle: AnnotationStyle {
        var style = self.style
        style.fontSize *= displayScale
        return style
    }

    private var layoutMode: TextLayoutMode {
        let natural = TextLayoutEngine.measure(text: text, style: effectiveStyle, mode: .autoWidth)
        return natural.width > Self.maxWidth ? .fixedWidth(Self.maxWidth) : .autoWidth
    }

    private var contentSize: CGSize {
        TextLayoutEngine.measure(text: text, style: effectiveStyle, mode: layoutMode)
    }

    var currentText: String { text }

    private func relayout() {
        guard let window = self.window else { return }
        let content = contentSize
        let size = CGSize(width: ceil(content.width) + Self.padding * 2,
                          height: min(ceil(content.height) + Self.padding * 2, Self.maxHeight))
        scrollOffset = min(scrollOffset, max(0, content.height - (size.height - Self.padding * 2)))
        let oldFrame = window.frame
        let top = oldFrame.maxY
        window.setFrame(CGRect(x: oldFrame.minX, y: top - size.height, width: size.width, height: size.height),
                        display: true)
        frame = CGRect(origin: .zero, size: size)
        needsDisplay = true
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        path.fill()

        guard !text.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // TextLayoutEngine 要求“原点左上、y 向下”的上下文
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        TextLayoutEngine.draw(text: text,
                              style: effectiveStyle,
                              mode: layoutMode,
                              topLeft: CGPoint(x: Self.padding, y: Self.padding - scrollOffset),
                              in: context)
        context.restoreGState()
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        if editor != nil { return }
        pin.orderFrontRegardless()
        pin.makeKey()
        if event.clickCount == 2 {
            beginEditing()
            return
        }
        guard !pin.isLocked else { return }
        pin.performDrag(with: event)
    }

    // MARK: - 滚轮

    override func scrollWheel(with event: NSEvent) {
        guard !pin.isLocked else { return }
        let steps = zoomGate.steps(now: event.timestamp,
                                   phase: event.phase,
                                   momentumPhase: event.momentumPhase,
                                   isPrecise: event.hasPreciseScrollingDeltas,
                                   delta: event.scrollingDeltaY)
        guard steps != 0 else { return }

        if event.modifierFlags.contains(.command) {
            displayScale = min(3, max(0.5, displayScale * pow(1.1, CGFloat(steps))))
            relayout()
        } else if event.modifierFlags.contains(.option) {
            pin.applyOpacity(PinGeometry.opacity(pin.imageOpacity, steps: steps))
        } else {
            let maxOffset = max(0, contentSize.height - (bounds.height - Self.padding * 2))
            scrollOffset = min(maxOffset, max(0, scrollOffset - CGFloat(steps) * 24))
            needsDisplay = true
        }
    }

    // MARK: - 编辑

    private func beginEditing() {
        guard editor == nil else { return }
        let editorHeight = max(bounds.height, contentSize.height + Self.padding * 2)
        let editor = NSTextView(frame: CGRect(x: Self.padding, y: Self.padding,
                                              width: bounds.width - Self.padding * 2,
                                              height: editorHeight - Self.padding * 2))
        editor.string = text
        editor.isRichText = false
        editor.font = TextMetrics.font(for: effectiveStyle)
        editor.textColor = NSColor(srgbRed: CGFloat(style.color.red),
                                  green: CGFloat(style.color.green),
                                  blue: CGFloat(style.color.blue),
                                  alpha: CGFloat(style.color.alpha))
        editor.drawsBackground = false
        editor.delegate = self
        editor.isVerticallyResizable = true
        editor.textContainerInset = .zero
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        self.editor = editor
    }

    private func endEditing(commit: Bool) {
        guard let editor else { return }
        if commit { text = editor.string }
        editor.removeFromSuperview()
        self.editor = nil
        relayout()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            endEditing(commit: true)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Enter 换行；⌘Return 结束编辑
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                endEditing(commit: true)
                return true
            }
            return false
        default:
            return false
        }
    }
}
