import AppKit

/// 单块显示器上的冻结画面 + 选区 + 标注绘制。事件一律换算成 quartz 全局点后交给 CaptureSession。
final class SelectionOverlayView: NSView {

    weak var session: CaptureSession?
    private let captured: CapturedDisplay
    private var trackingAreaRef: NSTrackingArea?
    private var cachedBackground: NSImage?
    private var textEditor: AnnotationTextView?
    private var scrollStepConsumed = false
    private var lastScrollStepTime: TimeInterval = 0
    private var editingObjectID: UUID?

    init(frame: NSRect, captured: CapturedDisplay, session: CaptureSession) {
        self.captured = captured
        self.session = session
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursorForCurrentState())
    }

    private func cursorForCurrentState() -> NSCursor {
        guard let session else { return .crosshair }
        return session.currentTool == .select && session.document.selectedID != nil ? .arrow : .crosshair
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

    // MARK: - 坐标换算

    /// 画布 (0,0) 在本视图中的位置（AppKit，y 向上）
    private var canvasOrigin: CGPoint {
        guard let session, let window, let selection = session.selection else { return .zero }
        let global = session.geometry.appKitRect(fromQuartz: selection)
        return CGPoint(x: global.minX - window.frame.minX,
                       y: global.maxY - window.frame.minY)
    }

    private func localRect(_ quartz: CGRect) -> CGRect {
        guard let session, let window else { return .zero }
        let global = session.geometry.appKitRect(fromQuartz: quartz)
        return CGRect(x: global.minX - window.frame.minX,
                      y: global.minY - window.frame.minY,
                      width: global.width,
                      height: global.height)
    }

    // MARK: - 绘制

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let session, let context = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        if cachedBackground?.size != bounds.size { cachedBackground = NSImage(cgImage: captured.image, size: bounds.size) }
        cachedBackground?.draw(in: bounds)

        let dim = CGFloat(session.dimOpacity)
        if session.dimEnabled {
            if let selection = session.selection {
                let local = localRect(selection)
                let mask = NSBezierPath(rect: bounds)
                mask.append(NSBezierPath(rect: local))
                mask.windingRule = .evenOdd
                NSColor.black.withAlphaComponent(dim).setFill()
                mask.fill()
            } else {
                NSColor.black.withAlphaComponent(dim).setFill()
                bounds.fill()
            }
        }

        if let hover = session.hoverWindow, session.selection == nil || !session.isDragging {
            let local = localRect(hover)
            Theme.selectionBlue.withAlphaComponent(0.10).setFill()
            local.fill()
            Theme.selectionBlue.withAlphaComponent(0.9).setStroke()
            let border = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            border.stroke()
        }

        guard let selection = session.selection else { return }
        let local = localRect(selection)
        guard !local.isEmpty else { return }

        // 标注内容（裁剪在选区内）
        context.saveGState()
        context.clip(to: local)
        let sourceScale = bounds.width > 0 ? CGFloat(captured.image.width) / bounds.width : 1
        for object in session.document.objects {
            // 正在编辑的文字由 NSTextView 自己显示，底层再画一遍就成重影
            if object.id == editingObjectID { continue }
            AnnotationPreviewDrawer.draw(object,
                                         in: context,
                                         canvasOrigin: canvasOrigin,
                                         sourceImage: captured.image,
                                         sourceScale: sourceScale)
        }
        context.restoreGState()

        if session.currentTool == .select {
            if let object = session.document.selectedObject {
                drawObjectSelection(object)
            }
            Theme.selectionBlue.setStroke()
            let border = NSBezierPath(rect: local.insetBy(dx: Theme.selectionBorderWidth / 2,
                                                          dy: Theme.selectionBorderWidth / 2))
            border.lineWidth = Theme.selectionBorderWidth
            border.stroke()

            if session.showAnchors {
                drawAnchors(in: local, diameter: Theme.anchorDiameter)
            }
            if session.showSizeHint {
                drawSizeHint(for: selection, near: local)
            }
        } else {
            Theme.selectionBlue.withAlphaComponent(0.55).setStroke()
            let border = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            border.stroke()
        }

        if let editingID = editingObjectID,
           let object = session.document.objects.first(where: { $0.id == editingID }),
           !(object.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drawEditingFrame(object)
        }
    }

    /// 编辑中的文字：细蓝框 + 四角小方点 + 旋转柄，框子随文字尺寸走
    private func drawEditingFrame(_ object: AnnotationObject) {
        let corners = objectCornerPoints(object)
        guard corners.count == 4 else { return }

        let frame = NSBezierPath()
        frame.lineWidth = 1
        Theme.selectionBlue.setStroke()
        frame.move(to: corners[0])
        for point in corners.dropFirst() { frame.line(to: point) }
        frame.close()
        frame.stroke()

        for point in corners {
            let rect = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
            let handle = NSBezierPath(rect: rect)
            NSColor.white.setFill()
            handle.fill()
            handle.lineWidth = 1
            Theme.selectionBlue.setStroke()
            handle.stroke()
        }

        drawRotateHandle(for: object)
    }

    private func drawObjectSelection(_ object: AnnotationObject) {
        let corners = objectCornerPoints(object)
        guard corners.count == 4 else { return }

        Theme.selectionBlue.withAlphaComponent(0.95).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.move(to: corners[0])
        for point in corners.dropFirst() { path.line(to: point) }
        path.close()
        path.stroke()

        drawRotateHandle(for: object)

        guard object.tool == .rect || object.tool == .mosaic || object.tool == .text else { return }
        let anchors: [CGPoint] = object.tool == .text
            ? corners
            : anchorPoints(for: object)
        drawAnchors(at: anchors, diameter: 6)
    }

    /// 对象四角（考虑旋转）换算到视图坐标
    private func objectCornerPoints(_ object: AnnotationObject) -> [CGPoint] {
        let corners = [
            CGPoint(x: object.rect.minX, y: object.rect.minY),
            CGPoint(x: object.rect.maxX, y: object.rect.minY),
            CGPoint(x: object.rect.maxX, y: object.rect.maxY),
            CGPoint(x: object.rect.minX, y: object.rect.maxY)
        ]
        return corners.map { viewPoint(fromCanvas: rotate($0, around: object.center, by: object.rotation)) }
    }

    /// 八个控制点（考虑旋转）
    private func anchorPoints(for object: AnnotationObject) -> [CGPoint] {
        let r = object.rect
        let points = [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)
        ]
        return points.map { viewPoint(fromCanvas: rotate($0, around: object.center, by: object.rotation)) }
    }

    private func viewPoint(fromCanvas point: CGPoint) -> CGPoint {
        AnnotationPreviewDrawer.viewPoint(point, canvasOrigin: canvasOrigin)
    }

    private func rotate(_ point: CGPoint, around center: CGPoint, by angle: CGFloat) -> CGPoint {
        guard angle != 0 else { return point }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let cosA = cos(angle)
        let sinA = sin(angle)
        return CGPoint(x: center.x + dx * cosA - dy * sinA,
                       y: center.y + dx * sinA + dy * cosA)
    }

    private func drawRotateHandle(for object: AnnotationObject) {
        guard let session else { return }
        let center = viewPoint(fromCanvas: session.rotateHandleCanvasPoint(for: object))
        let rect = CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)
        let circle = NSBezierPath(ovalIn: rect)
        NSColor.white.setFill()
        circle.fill()
        Theme.selectionBlue.setStroke()
        circle.lineWidth = 1.2
        circle.stroke()

        // 顺时针旋转箭头
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: 4.4, startAngle: 40, endAngle: 320, clockwise: true)
        arc.lineWidth = 1.2
        arc.lineCapStyle = .round
        arc.stroke()

        let tip = CGPoint(x: center.x + 4.4 * cos(40 * .pi / 180), y: center.y + 4.4 * sin(40 * .pi / 180))
        let head = NSBezierPath()
        head.move(to: tip)
        head.line(to: CGPoint(x: tip.x - 2.6, y: tip.y + 1.4))
        head.line(to: CGPoint(x: tip.x + 1.6, y: tip.y + 2.4))
        head.close()
        head.fill()
    }

    private func drawAnchors(at points: [CGPoint], diameter: CGFloat) {
        for point in points {
            let handle = CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2,
                                width: diameter, height: diameter)
            let dot = NSBezierPath(ovalIn: handle.insetBy(dx: Theme.anchorStrokeWidth / 2,
                                                          dy: Theme.anchorStrokeWidth / 2))
            Theme.selectionBlue.setFill()
            dot.fill()
            NSColor.white.setStroke()
            dot.lineWidth = Theme.anchorStrokeWidth
            dot.stroke()
        }
    }

    private func drawAnchors(in rect: CGRect, diameter: CGFloat, cornersOnly: Bool = false) {
        var points: [CGPoint] = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)
        ]
        if cornersOnly {
            points = [points[0], points[2], points[5], points[7]]
        }
        for point in points {
            let handle = CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2,
                                width: diameter, height: diameter)
            let dot = NSBezierPath(ovalIn: handle.insetBy(dx: Theme.anchorStrokeWidth / 2,
                                                          dy: Theme.anchorStrokeWidth / 2))
            Theme.selectionBlue.setFill()
            dot.fill()
            NSColor.white.setStroke()
            dot.lineWidth = Theme.anchorStrokeWidth
            dot.stroke()
        }
    }

    private func drawSizeHint(for selection: CGRect, near local: CGRect) {
        let text = "\(Int(selection.width.rounded())) × \(Int(selection.height.rounded())) pt"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.labelFont,
            .foregroundColor: Theme.labelText
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        var origin = CGPoint(x: local.minX, y: local.maxY + 6)
        if origin.y + textSize.height > bounds.maxY {
            origin.y = local.maxY - textSize.height - 6
        }
        if origin.y < bounds.minY {
            origin.y = local.minY + 6
        }
        let box = CGRect(x: origin.x,
                         y: origin.y,
                         width: textSize.width + Theme.labelPadding.width * 2,
                         height: textSize.height + Theme.labelPadding.height * 2)
        let bg = NSBezierPath(roundedRect: box,
                              xRadius: Theme.labelCornerRadius,
                              yRadius: Theme.labelCornerRadius)
        Theme.labelBackground.setFill()
        bg.fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + Theme.labelPadding.width,
                                            y: box.minY + Theme.labelPadding.height),
                                withAttributes: attributes)
    }

    // MARK: - 文字编辑

    func beginTextEditing(objectID: UUID, canvasRect: CGRect) {
        endTextEditing(commit: true)
        guard let session,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }

        let rect = AnnotationPreviewDrawer.viewRect(canvasRect, canvasOrigin: canvasOrigin)
        let editorFrame = CGRect(x: rect.minX,
                                 y: rect.minY,
                                 width: max(rect.width + 40, 600),
                                 height: max(rect.height, object.style.fontSize * 1.6))
        let editor = AnnotationTextView(frame: editorFrame)
        editor.string = object.text ?? ""
        editor.font = object.style.monospaced
            ? NSFont.monospacedSystemFont(ofSize: object.style.fontSize, weight: object.style.bold ? .bold : .regular)
            : NSFont.systemFont(ofSize: object.style.fontSize, weight: object.style.bold ? .bold : .regular)
        editor.textColor = NSColor(srgbRed: CGFloat(object.style.color.red),
                                   green: CGFloat(object.style.color.green),
                                   blue: CGFloat(object.style.color.blue),
                                   alpha: 1)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.textContainerInset = NSSize(width: 2, height: 1)
        // 只按文字量尺寸，别让容器宽度把文字挤换行
        editor.isHorizontallyResizable = true
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        editor.maxSize = NSSize(width: 100_000, height: 100_000)
        editor.onTextChanged = { [weak self] text in
            self?.textDidChange(text, objectID: objectID)
        }
        editor.onCommit = { [weak self] in self?.endTextEditing(commit: true) }
        editor.onCancel = { [weak self] in self?.endTextEditing(commit: true) }
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        textEditor = editor
        editingObjectID = objectID
        // 打开就按已有文字量一次尺寸，避免旧框比文字大一圈
        textDidChange(editor.string, objectID: objectID)
    }

    /// 输入即量尺寸：编辑框与对象矩形都贴着文字走（用户 2026-12-04 要求）
    private func textDidChange(_ text: String, objectID: UUID) {
        guard let session,
              let editor = textEditor,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }
        let font = editor.font ?? NSFont.systemFont(ofSize: object.style.fontSize)
        let measure = (text.isEmpty ? " " : text) as NSString
        let size = measure.size(withAttributes: [.font: font])
        let width = max(object.style.fontSize * 0.8, ceil(size.width) + 6)
        let height = max(ceil(size.height) + 2, object.style.fontSize * 1.25)
        session.resizeTextObject(id: objectID, to: CGSize(width: width, height: height))
        var frame = editor.frame
        frame.size = CGSize(width: max(width + 40, 600), height: height)
        editor.frame = frame
        session.ensureStylePanelVisible()
        needsDisplay = true
    }

    /// 样式面板改字号/字体/颜色时，编辑框要跟着变
    func applyStyleToEditor(_ style: AnnotationStyle) {
        guard let editor = textEditor else { return }
        let weight: NSFont.Weight = style.bold ? .bold : .regular
        if style.monospaced {
            editor.font = NSFont.monospacedSystemFont(ofSize: style.fontSize, weight: weight)
        } else if let name = style.fontName, let custom = NSFont(name: name, size: style.fontSize) {
            editor.font = NSFontManager.shared.convert(custom, toHaveTrait: style.bold ? .boldFontMask : [])
        } else {
            editor.font = NSFont.systemFont(ofSize: style.fontSize, weight: weight)
        }
        editor.textColor = NSColor(srgbRed: CGFloat(style.color.red),
                                   green: CGFloat(style.color.green),
                                   blue: CGFloat(style.color.blue),
                                   alpha: 1)
        var frame = editor.frame
        frame.size.height = max(frame.height, style.fontSize * 1.6)
        editor.frame = frame
        needsDisplay = true
    }

    func endTextEditing(commit: Bool) {
        guard let editor = textEditor else { return }
        let text = editor.string
        let id = editingObjectID
        textEditor = nil
        editingObjectID = nil
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        if let id, commit {
            session?.commitText(objectID: id, text: text)
        }
        needsDisplay = true
    }

    // MARK: - 事件

    private func currentQuartzPoint() -> CGPoint {
        guard let session else { return .zero }
        return session.geometry.quartzPoint(fromAppKit: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        // 点在编辑框里就不要打断输入（否则双击编辑会立刻被提交，看起来像闪一下又没了）
        if let editor = textEditor,
           editor.frame.insetBy(dx: -2, dy: -2).contains(convert(event.locationInWindow, from: nil)) {
            return
        }
        window?.makeFirstResponder(self)
        if textEditor != nil { endTextEditing(commit: true) }
        session?.handleMouseDown(at: currentQuartzPoint(), clickCount: event.clickCount)
        window?.invalidateCursorRects(for: self)
    }

    override func rightMouseDown(with event: NSEvent) {
        if textEditor != nil {
            endTextEditing(commit: true)
            return
        }
        session?.handleRightMouseDown(at: currentQuartzPoint())
    }

    override func mouseDragged(with event: NSEvent) {
        session?.handleMouseDragged(to: currentQuartzPoint())
    }

    override func mouseUp(with event: NSEvent) {
        session?.handleMouseUp(at: currentQuartzPoint())
        window?.invalidateCursorRects(for: self)
    }

    override func mouseMoved(with event: NSEvent) {
        session?.handleMouseMoved(at: currentQuartzPoint())
    }

    override func scrollWheel(with event: NSEvent) {
        // 触控板一次滑动手势只跳一档，否则滚一下就从最细蹦到最粗（用户 2026-12-04）
        guard abs(event.scrollingDeltaY) > 0.2 else { return }
        if event.hasPreciseScrollingDeltas {
            // 同一次手势里事件密密麻麻，按时间节流：120ms 内只认一次，之后继续滑还能接着走
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastScrollStepTime > 0.12 else { return }
            lastScrollStepTime = now
        }
        session?.handleScroll(delta: event.scrollingDeltaY > 0 ? 1 : -1)
    }

    override func keyDown(with event: NSEvent) {
        guard let session, session.handleKeyDown(event) else {
            super.keyDown(with: event)
            return
        }
    }
}

/// 覆盖层里的原生文字输入框：无背景、Esc 结束编辑、⌘Return 结束编辑。
final class AnnotationTextView: NSTextView {

    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTextChanged: ((String) -> Void)?

    override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
