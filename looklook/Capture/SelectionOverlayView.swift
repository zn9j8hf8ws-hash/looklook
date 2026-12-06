import AppKit
import QuartzCore

/// 单块显示器上的冻结画面 + 选区 + 标注绘制。事件一律换算成 quartz 全局点后交给 CaptureSession。
final class SelectionOverlayView: NSView {

    static var drawCount = 0
    static var lastDrawMs: Double = 0
    /// 上一次已经画过的选区装饰区域（用于只失效必要范围，别整屏重画）
    private var lastChrome: CGRect = .null
    weak var session: CaptureSession?
    private let captured: CapturedDisplay
    private var trackingAreaRef: NSTrackingArea?
    /// 当前铺着的文字选择层（右键菜单要转发给它）
    private(set) weak var installedOCROverlay: NSView?
    private var cachedBackground: NSImage?
    /// 取色放大镜的状态：像素块 + 中心色 + 光标在视图里的位置。
    /// 画在本视图里而不是另开窗口——遮罩也是本视图画的，同一个视图不存在谁压谁的问题。
    private var colorPickState: (patch: ColorSampler.Patch, color: RGBAColor, point: CGPoint)?
    static let loupeMagnification: CGFloat = 8
    static let loupePatchSide = 15
    private var textEditor: AnnotationTextView?
    private var scrollStepConsumed = false
    private var scrollGate = ScrollStepGate()
    private var editingObjectID: UUID?
    /// ⌥ 是切换键：按下只记一笔，松开时才切一次，且中途按了别的键就作废（不能吃掉 ⌥+其他快捷键）
    private var optionTap = OptionTapDetector()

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
        // 八个手柄各自一块 20×20 光标区；先边后角，重叠时后加的优先，角点永远压过边
        guard let session, session.currentTool == .select, let selection = session.selection else { return }
        let rect = localRect(selection).intersection(bounds)
        guard rect.width > 0, rect.height > 0 else { return }
        let order: [SelectionMath.Anchor] = [.top, .bottom, .left, .right,
                                             .topLeft, .topRight, .bottomLeft, .bottomRight]
        let half: CGFloat = 10
        for anchor in order {
            let center = Self.point(for: anchor, in: rect)
            let box = CGRect(x: center.x - half, y: center.y - half,
                             width: half * 2, height: half * 2).intersection(bounds)
            guard !box.isEmpty else { continue }
            addCursorRect(box, cursor: Self.cursor(for: anchor))
        }
    }

    /// 锚点在视图里的位置（AppKit，y 向上）
    private static func point(for anchor: SelectionMath.Anchor, in rect: CGRect) -> CGPoint {
        switch anchor {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .top: return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    /// 方向光标：上下/左右用系统光标，斜向自绘（系统没有公开的四向斜角光标，14 上也不能用 15 的新 API）
    private static func cursor(for anchor: SelectionMath.Anchor) -> NSCursor {
        switch anchor {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .bottomRight: return diagonalCursor
        case .topRight, .bottomLeft: return antiDiagonalCursor
        }
    }

    private static let diagonalCursor = makeDiagonalCursor(rising: false)
    private static let antiDiagonalCursor = makeDiagonalCursor(rising: true)

    /// 双向箭头光标：白色描边 + 黑色细线，深浅背景都看得见
    private static func makeDiagonalCursor(rising: Bool) -> NSCursor {
        let side: CGFloat = 24
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        defer { image.unlockFocus() }

        // rising = 左下→右上（用于右上/左下角）；否则左上→右下
        let p0 = CGPoint(x: 4, y: rising ? 4 : 20)
        let p1 = CGPoint(x: 20, y: rising ? 20 : 4)
        let path = NSBezierPath()
        path.move(to: p0)
        path.line(to: p1)
        path.lineCapStyle = .round

        func arrow(at tip: CGPoint, from other: CGPoint) {
            let dx = tip.x - other.x, dy = tip.y - other.y
            let len = max(0.001, sqrt(dx * dx + dy * dy))
            let ux = dx / len, uy = dy / len
            let head: CGFloat = 5
            let wing: CGFloat = 3.6
            path.move(to: tip)
            path.line(to: CGPoint(x: tip.x - ux * head + uy * wing, y: tip.y - uy * head - ux * wing))
            path.move(to: tip)
            path.line(to: CGPoint(x: tip.x - ux * head - uy * wing, y: tip.y - uy * head + ux * wing))
        }
        arrow(at: p0, from: p1)
        arrow(at: p1, from: p0)

        NSColor.white.setStroke()
        path.lineWidth = 3.4
        path.stroke()
        NSColor.black.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    private func cursorForCurrentState() -> NSCursor {
        guard let session else { return .crosshair }
        return session.currentTool == .select && session.document.selectedID != nil ? .arrow : .crosshair
    }

    /// ⌥ 是「切换键」不是「长按键」：按一下切一次，按住不放不会反复切。
    /// 按下时只记账，松开时才真正切换——这样 ⌥ 参与的组合键（⌥+数字、⌥+字母、⌥+点击）不会误触发。
    override func flagsChanged(with event: NSEvent) {
        if optionTap.optionChanged(isDown: event.modifierFlags.contains(.option)) {
            session?.toggleOCRTextMode()
        }
        window?.invalidateCursorRects(for: self)
        if let ocr = installedOCROverlay { window?.invalidateCursorRects(for: ocr) }
        super.flagsChanged(with: event)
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

    /// 选区/悬停变化时只失效装饰所在区域；整屏重画会让拖动明显发黏
    func refreshChrome() {
        guard let session else {
            setNeedsDisplay(bounds)
            return
        }
        var target: CGRect = .null
        if let selection = session.selection {
            target = localRect(selection).insetBy(dx: -92, dy: -64)
        } else if let hover = session.hoverWindow {
            target = localRect(hover).insetBy(dx: -8, dy: -8)
        }
        guard !target.isNull else {
            // 回到「没有选区也没有悬停」：上一次的装饰得整屏抹掉
            if !lastChrome.isNull {
                lastChrome = .null
                setNeedsDisplay(bounds)
            }
            return
        }
        let dirty = lastChrome.isNull ? target : lastChrome.union(target)
        lastChrome = target
        setNeedsDisplay(dirty.intersection(bounds))
        // 选区一动，八个手柄的光标区跟着重算；拖动中不重算，否则光标会在方向间跳
        if !session.isDragging {
            window?.invalidateCursorRects(for: self)
        }
    }

    func invalidateAll() {
        lastChrome = .null
        setNeedsDisplay(bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        let drawStart = CACurrentMediaTime()
        defer { SelectionOverlayView.lastDrawMs = (CACurrentMediaTime() - drawStart) * 1000 }
        SelectionOverlayView.drawCount += 1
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

        // 悬停高亮只在还没有选区时出现；一旦框住，背景必须回到原始截图
        if let hover = session.hoverWindow, session.selection == nil {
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

        if session.currentTool == .select || session.currentTool == .text {
            // 正在编辑的那条文字只画编辑框（正的），不要再叠一圈旋转的虚线框
            if let object = session.document.selectedObject, editingObjectID != object.id {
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

        if let state = colorPickState {
            drawColorLoupe(state)
        }
    }

    /// 8× 放大镜：像素块 + 网格 + 中心像素描边 + HEX/RGB，跟随光标、贴边自动翻向
    private func drawColorLoupe(_ state: (patch: ColorSampler.Patch, color: RGBAColor, point: CGPoint)) {
        let side = CGFloat(Self.loupePatchSide) * Self.loupeMagnification
        let width = side + 16
        let height = side + 50
        var origin = CGPoint(x: state.point.x + 18, y: state.point.y + 18)
        if origin.x + width > bounds.maxX { origin.x = state.point.x - width - 18 }
        if origin.y + height > bounds.maxY { origin.y = state.point.y - height - 18 }
        origin.x = min(max(origin.x, bounds.minX + 4), bounds.maxX - width - 4)
        origin.y = min(max(origin.y, bounds.minY + 4), bounds.maxY - height - 4)
        let panelRect = CGRect(origin: origin, size: CGSize(width: width, height: height))
        let clipRect = panelRect.intersection(bounds)
        guard !clipRect.isEmpty else { return }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: clipRect, xRadius: 10, yRadius: 10).addClip()
        NSColor(white: 0.08, alpha: 0.96).setFill()
        clipRect.fill()

        let patchRect = CGRect(x: panelRect.minX + 8, y: panelRect.maxY - 8 - side, width: side, height: side)
        let cell = side / CGFloat(Self.loupePatchSide)
        for row in 0..<state.patch.height {
            for column in 0..<state.patch.width {
                guard let color = state.patch.color(dx: column, dy: row) else { continue }
                NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
                // 图像第 0 行在最上面，视图坐标 y 向上，所以从顶往下排
                CGRect(x: patchRect.minX + CGFloat(column) * cell,
                       y: patchRect.maxY - CGFloat(row + 1) * cell,
                       width: cell, height: cell).fill()
            }
        }

        NSColor(white: 0, alpha: 0.20).setStroke()
        let grid = NSBezierPath()
        for index in 0...Self.loupePatchSide {
            let x = patchRect.minX + CGFloat(index) * cell
            grid.move(to: CGPoint(x: x, y: patchRect.minY))
            grid.line(to: CGPoint(x: x, y: patchRect.maxY))
            let y = patchRect.minY + CGFloat(index) * cell
            grid.move(to: CGPoint(x: patchRect.minX, y: y))
            grid.line(to: CGPoint(x: patchRect.maxX, y: y))
        }
        grid.lineWidth = 0.5
        grid.stroke()

        let centerRow = 1 + (state.patch.height - 1) / 2
        let centerColumn = 1 + (state.patch.width - 1) / 2
        let centerRect = CGRect(x: patchRect.minX + CGFloat(centerColumn - 1) * cell,
                                y: patchRect.maxY - CGFloat(centerRow) * cell,
                                width: cell, height: cell).insetBy(dx: 0.75, dy: 0.75)
        NSColor.black.setStroke()
        let outer = NSBezierPath(rect: centerRect.insetBy(dx: -1, dy: -1))
        outer.lineWidth = 2
        outer.stroke()
        NSColor.white.setStroke()
        let inner = NSBezierPath(rect: centerRect)
        inner.lineWidth = 1.5
        inner.stroke()

        // 读数区在像素块下方
        let color = state.color
        let swatch = CGRect(x: patchRect.minX, y: panelRect.minY + 8, width: 16, height: 16)
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
        NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3).fill()
        NSColor(white: 1, alpha: 0.3).setStroke()
        let border = NSBezierPath(roundedRect: swatch, xRadius: 3, yRadius: 3)
        border.lineWidth = 1
        border.stroke()

        let hexRect = CGRect(x: swatch.maxX + 6, y: swatch.maxY - 14, width: width - 34, height: 16)
        (color.hexString as NSString).draw(in: hexRect, withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let rgbText = "R\(Int((color.red * 255).rounded())) G\(Int((color.green * 255).rounded())) B\(Int((color.blue * 255).rounded()))"
        (rgbText as NSString).draw(in: CGRect(x: swatch.maxX + 6, y: swatch.maxY - 30, width: width - 34, height: 14),
                                   withAttributes: [
                                       .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                       .foregroundColor: NSColor(white: 1, alpha: 0.65)
                                   ])
    }

    /// 编辑中的文字：细蓝框 + 四角小方点 + 旋转柄，框子随文字尺寸走
    private func drawEditingFrame(_ object: AnnotationObject) {
        // 编辑期间输入框是正的（原生 NSTextView 不能旋转），框也按未旋转画，避免框斜字正
        let corners = unrotatedCornerPoints(object)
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
        // 文字也给八个点：四角改字号、左右边中改宽度（定宽换行）
        drawAnchors(at: anchorPoints(for: object), diameter: 6)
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

    /// 只做画布→视图换算，不带旋转（编辑态用）
    private func unrotatedCornerPoints(_ object: AnnotationObject) -> [CGPoint] {
        let r = object.rect
        return [CGPoint(x: r.minX, y: r.minY),
                CGPoint(x: r.maxX, y: r.minY),
                CGPoint(x: r.maxX, y: r.maxY),
                CGPoint(x: r.minX, y: r.maxY)].map { viewPoint(fromCanvas: $0) }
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

    // MARK: - OCR 文字选择层

    /// 把 OCR 选择层铺在选区上；坐标换算只在这里做一次，选择层自己只认归一化坐标
    func installOCROverlay(_ overlay: NSView, selection: CGRect) {
        overlay.frame = localRect(selection)
        addSubview(overlay)
        installedOCROverlay = overlay
        needsDisplay = true
    }

    func removeOCROverlay(_ overlay: NSView) {
        if installedOCROverlay === overlay { installedOCROverlay = nil }
        overlay.removeFromSuperview()
        needsDisplay = true
    }

    // MARK: - 文字编辑

    func beginTextEditing(objectID: UUID, canvasRect: CGRect) {
        endTextEditing(commit: true)
        guard let session,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }

        let rect = AnnotationPreviewDrawer.viewRect(object.rect, canvasOrigin: canvasOrigin)
        let size = TextLayoutEngine.measure(text: object.text ?? "",
                                            style: object.style,
                                            mode: object.layoutMode)
        let editorFrame = CGRect(x: rect.minX,
                                 y: rect.maxY - size.height,
                                 width: max(size.width, 1) + (object.layoutMode.isAuto ? 2 : 0),
                                 height: size.height)

        let editor = makeEditor(object: object, frame: editorFrame)
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        textEditor = editor
        editingObjectID = objectID
        textDidChange(editor.string, objectID: objectID)
    }

    private func makeEditor(object: AnnotationObject, frame: CGRect) -> AnnotationTextView {
        let editor = AnnotationTextView(frame: frame)
        let attributes = TextMetrics.attributes(for: object.style)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isEditable = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        // 容器宽度就是排版宽度：自动模式下不限（不换行），定宽模式下等于用户拉的宽度
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = CGSize(width: object.layoutMode.fixedWidth ?? 1_000_000,
                                                     height: 1_000_000)
        editor.textContainerInset = .zero
        editor.typingAttributes = attributes
        editor.defaultParagraphStyle = TextMetrics.paragraph(for: object.style)
        editor.alignment = TextMetrics.paragraph(for: object.style).alignment
        editor.textStorage?.setAttributedString(NSAttributedString(string: object.text ?? "",
                                                                   attributes: attributes))
        editor.font = TextMetrics.font(for: object.style)
        editor.textColor = NSColor(srgbRed: CGFloat(object.style.color.red),
                                   green: CGFloat(object.style.color.green),
                                   blue: CGFloat(object.style.color.blue),
                                   alpha: 1)
        editor.onTextChanged = { [weak self] text in
            self?.textDidChange(text, objectID: object.id)
        }
        editor.onFinish = { [weak self] in self?.endTextEditing(commit: true) }
        return editor
    }

    /// 输入即量尺寸：宽高都来自统一排版；删除文字也会缩回去（用户 2026-12-04）
    private func textDidChange(_ text: String, objectID: UUID) {
        guard let session,
              let editor = textEditor,
              var object = session.document.objects.first(where: { $0.id == objectID }) else { return }
        let size = TextLayoutEngine.measure(text: text, style: object.style, mode: object.layoutMode)
        session.resizeTextObject(id: objectID, to: CGSize(width: max(size.width, 1),
                                                          height: max(size.height, 1)))
        object.rect.size = CGSize(width: max(size.width, 1), height: max(size.height, 1))

        var frame = CGRect(x: editor.frame.minX,
                           y: editor.frame.maxY - size.height,
                           width: max(size.width, 1) + (object.layoutMode.isAuto ? 2 : 0),
                           height: size.height)
        if let fixed = object.layoutMode.fixedWidth { frame.size.width = fixed }
        editor.frame = frame
        session.ensureStylePanelVisible()
        needsDisplay = true
    }

    /// 样式面板改字号/字体/颜色/粗斜体/对齐时，整段文字、光标输入属性、段落样式一起同步
    func applyStyleToEditor(_ style: AnnotationStyle) {
        guard let editor = textEditor, let id = editingObjectID else { return }
        let attributes = TextMetrics.attributes(for: style)
        let paragraph = TextMetrics.paragraph(for: style)
        editor.typingAttributes = attributes
        editor.defaultParagraphStyle = paragraph
        editor.alignment = paragraph.alignment
        if let storage = editor.textStorage {
            storage.beginEditing()
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
        }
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
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        if let id, commit {
            session?.commitText(objectID: id, text: text)
        }
        needsDisplay = true
    }

    // MARK: - 取色

    /// 把屏幕坐标（AppKit 底左原点）映射回这一屏截图的像素，取一块邻域。
    /// 像素坐标唯一真值就在这张图里，不经过选区、不经过 Retina 倍率推算。
    func colorPickSample(atScreen point: CGPoint, size: Int) -> (patch: ColorSampler.Patch, color: RGBAColor, local: CGPoint)? {
        guard let window,
              let image = cachedBackground?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              bounds.width > 0, bounds.height > 0 else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard bounds.contains(local) else { return nil }
        let scale = CGFloat(image.width) / bounds.width
        let px = Int((local.x * scale).rounded(.down))
        let py = Int(((bounds.maxY - local.y) * scale).rounded(.down))
        guard let patch = ColorSampler.patch(image, centerX: px, centerY: py, size: size),
              let color = patch.color(dx: px - patch.originX, dy: py - patch.originY) else { return nil }
        return (patch, color, local)
    }

    /// 光标移动时刷新放大镜（会话在取色模式下每帧调）
    func updateColorPick(atScreen point: CGPoint) {
        guard let sample = colorPickSample(atScreen: point, size: Self.loupePatchSide) else {
            clearColorPick()
            return
        }
        // 定时器每帧都会调，位置和颜色都没变就不重画整屏
        if let previous = colorPickState,
           previous.color == sample.color,
           abs(previous.point.x - sample.local.x) < 0.5,
           abs(previous.point.y - sample.local.y) < 0.5 {
            return
        }
        colorPickState = (sample.patch, sample.color, sample.local)
        setNeedsDisplay(bounds)
    }

    func clearColorPick() {
        guard colorPickState != nil else { return }
        colorPickState = nil
        setNeedsDisplay(bounds)
    }

    // MARK: - 事件

    private func currentQuartzPoint() -> CGPoint {
        guard let session else { return .zero }
        return session.geometry.quartzPoint(fromAppKit: NSEvent.mouseLocation)
    }

    /// 编辑框命中：编辑态不旋转，直接判矩形
    private func isPointInEditor(_ point: CGPoint) -> Bool {
        guard let editor = textEditor else { return false }
        return editor.frame.insetBy(dx: -2, dy: -2).contains(point)
    }

    override func mouseDown(with event: NSEvent) {
        // ⌥+点击属于组合操作，不能顺带切换模式
        optionTap.cancelPending()
        // OCR 文字选择模式：只有文字行归文字层，空白区什么都不做——绝不允许在这里拖动截图框
        if session?.isOCRTextMode == true { return }
        let pointInView = convert(event.locationInWindow, from: nil)
        if textEditor != nil {
            // 编辑中点到四角/旋转柄：先提交，再把这次点击交给会话去拖动手柄
            let canvas = session.map { $0.canvasPoint(fromQuartz: currentQuartzPoint()) } ?? .zero
            let onHandle = session?.isPointOnEditingHandle(canvas) ?? false
            if !onHandle && isPointInEditor(pointInView) {
                return      // 点在输入框里：继续打字，不要打断
            }
            endTextEditing(commit: true)
        }
        window?.makeFirstResponder(self)
        session?.handleMouseDown(at: currentQuartzPoint(), clickCount: event.clickCount)
        window?.invalidateCursorRects(for: self)
    }

    override func rightMouseDown(with event: NSEvent) {
        optionTap.cancelPending()
        if textEditor != nil {
            endTextEditing(commit: true)
            return
        }
        // OCR 文字选择模式下右键一律给文字层菜单（含翻译）；普通模式走原来的截图菜单
        if let ocr = installedOCROverlay as? OCROverlayView, session?.isOCRTextMode == true {
            let local = convert(event.locationInWindow, from: nil)
            guard let selection = session?.selection,
                  localRect(selection).contains(local) else { return }
            ocr.popUpMenu(at: ocr.convert(local, from: self))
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
        // 任何实体按键都说明 ⌥ 不是单独按下的，取消这次待切换
        optionTap.cancelPending()
        guard let session, session.handleKeyDown(event) else {
            super.keyDown(with: event)
            return
        }
    }
}

/// 覆盖层里的原生文字输入框：无背景、Esc 结束编辑（保留内容）、⌘Return 结束编辑、Return 换行。
final class AnnotationTextView: NSTextView {

    var onFinish: (() -> Void)?
    var onTextChanged: ((String) -> Void)?

    override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
    }

    override func keyDown(with event: NSEvent) {
        // Esc / ⌘Return = 结束编辑并保留内容；Enter 走默认换行
        if event.keyCode == 53 {
            onFinish?()
            return
        }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onFinish?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onFinish?()
    }
}
