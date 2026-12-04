import AppKit

/// 单块显示器上的冻结画面 + 选区 + 标注绘制。事件一律换算成 quartz 全局点后交给 CaptureSession。
final class SelectionOverlayView: NSView {

    weak var session: CaptureSession?
    private let captured: CapturedDisplay
    private var trackingAreaRef: NSTrackingArea?
    private var cachedBackground: NSImage?
    private var textEditor: AnnotationTextView?
    private var scrollStepConsumed = false
    private var scrollGate = ScrollStepGate()
    private var editingRotation: CGFloat = 0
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

        let rect = AnnotationPreviewDrawer.viewRect(object.rect, canvasOrigin: canvasOrigin)
        let text = object.text ?? ""
        let size = TextMetrics.size(of: text,
                                    style: object.style,
                                    maxWidth: object.textAutoSize ? nil : max(20, rect.width))
        // 编辑框顶边 = 文字顶边：和预览绘制共用同一个原点，所以进编辑不会跳
        let height = max(size.height, TextMetrics.lineHeight(for: object.style))
        let width = object.textAutoSize ? max(max(rect.width, size.width) + 60, 120) : max(rect.width, 40)
        let editorFrame = CGRect(x: rect.minX,
                                 y: rect.maxY - height,
                                 width: width,
                                 height: height)

        let editor = AnnotationTextView(frame: editorFrame)
        editor.string = text
        editor.font = TextMetrics.font(for: object.style)
        editor.textColor = NSColor(srgbRed: CGFloat(object.style.color.red),
                                   green: CGFloat(object.style.color.green),
                                   blue: CGFloat(object.style.color.blue),
                                   alpha: 1)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.isHorizontallyResizable = true
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        editor.maxSize = NSSize(width: 100_000, height: 100_000)
        editor.onTextChanged = { [weak self] text in
            self?.textDidChange(text, objectID: objectID)
        }
        editor.onCommit = { [weak self] in self?.endTextEditing(commit: true) }
        editor.onCancel = { [weak self] in self?.endTextEditing(commit: true) }
        editingRotation = object.rotation
        applyEditorRotation(object.rotation, to: editor, frame: editorFrame)
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        textEditor = editor
        editingObjectID = objectID
        textDidChange(editor.string, objectID: objectID)
    }

    /// 旋转过的文字也能编辑：编辑框跟着一起转，锚点取中心，视觉位置与绘制重合
    private func applyEditorRotation(_ angle: CGFloat, to editor: NSTextView, frame: CGRect) {
        guard angle != 0 else { return }
        editor.wantsLayer = true
        editor.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        editor.layer?.position = CGPoint(x: frame.midX, y: frame.midY)
        editor.layer?.transform = CATransform3DMakeRotation(-angle, 0, 0, 1)
    }

    /// 输入即量尺寸：编辑框与对象矩形都贴着文字走（用户 2026-12-04 要求）
    private func textDidChange(_ text: String, objectID: UUID) {
        guard let session,
              let editor = textEditor,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }
        let maxWidth: CGFloat? = object.textAutoSize ? nil : max(20, editor.frame.width)
        let size = TextMetrics.size(of: text, style: object.style, maxWidth: maxWidth)
        let height = max(size.height, TextMetrics.lineHeight(for: object.style))
        session.resizeTextObject(id: objectID, to: size)

        var frame = editor.frame
        frame.origin.y = frame.maxY - height   // 顶边固定，只往下长
        frame.size.height = height
        if object.textAutoSize {
            frame.size.width = max(size.width + 60, frame.width)
        }
        editor.frame = frame
        if object.rotation != 0 {
            editor.layer?.position = CGPoint(x: frame.midX, y: frame.midY)
        }
        session.ensureStylePanelVisible()
        needsDisplay = true
    }

    /// 样式面板改字号/字体/颜色时，编辑框要跟着变（尺寸也重算，别让框停在旧字号）
    func applyStyleToEditor(_ style: AnnotationStyle) {
        guard let editor = textEditor, let id = editingObjectID else { return }
        editor.font = TextMetrics.font(for: style)
        editor.textColor = NSColor(srgbRed: CGFloat(style.color.red),
                                   green: CGFloat(style.color.green),
                                   blue: CGFloat(style.color.blue),
                                   alpha: 1)
        textDidChange(editor.string, objectID: id)
    }

    func endTextEditing(commit: Bool) {
        guard let editor = textEditor else { return }
        let text = editor.string
        let id = editingObjectID
        textEditor = nil
        editingObjectID = nil
        editingRotation = 0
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

    /// 编辑框命中：旋转过的编辑框用反旋转判断，避免点在自己看得见的文字上却把编辑关掉
    private func isPointInEditor(_ point: CGPoint) -> Bool {
        guard let editor = textEditor else { return false }
        let frame = editor.frame.insetBy(dx: -2, dy: -2)
        guard editingRotation != 0 else { return frame.contains(point) }
        let center = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        for angle in [editingRotation, -editingRotation] {
            let cosA = cos(angle)
            let sinA = sin(angle)
            let local = CGPoint(x: center.x + dx * cosA - dy * sinA,
                                y: center.y + dx * sinA + dy * cosA)
            if frame.contains(local) { return true }
        }
        return false
    }

    override func mouseDown(with event: NSEvent) {
        // 点在编辑框里就不要打断输入（否则双击编辑会立刻被提交，看起来像闪一下又没了）
        if isPointInEditor(convert(event.locationInWindow, from: nil)) {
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
        // 一次滑动一档，判定全在 ScrollStepGate（有单测盯着）
        guard let step = scrollGate.step(now: ProcessInfo.processInfo.systemUptime,
                                         phase: event.phase,
                                         momentumPhase: event.momentumPhase,
                                         isPrecise: event.hasPreciseScrollingDeltas,
                                         delta: event.scrollingDeltaY) else { return }
        if ProcessInfo.processInfo.environment["LOOKLOOK_SCROLL_DEBUG"] != nil {
            // 现场取证用：设了环境变量就把真实事件写进 /tmp/looklook-scroll.log
            let line = "phase=\(event.phase.rawValue) momentum=\(event.momentumPhase.rawValue)"
                + " precise=\(event.hasPreciseScrollingDeltas) delta=\(event.scrollingDeltaY)"
                + " step=\(step)\n"
            if let data = line.data(using: .utf8) {
                let url = URL(fileURLWithPath: "/tmp/looklook-scroll.log")
                if let handle = try? FileHandle(forWritingTo: url) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                } else {
                    try? data.write(to: url)
                }
            }
        }
        session?.handleScroll(delta: step)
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
