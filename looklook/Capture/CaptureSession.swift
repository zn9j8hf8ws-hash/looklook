import AppKit

/// 一次截图会话：冻结画面 → 框选 → 标注 → 复制/保存/取消。
/// 选区用 quartz 全局坐标，标注用「画布坐标」（选区左上角为原点、y 向下）。
@MainActor
final class CaptureSession {

    private enum Mode {
        case idle
        case creatingSelection(anchor: CGPoint)
        case resizingSelection(anchor: SelectionMath.Anchor, original: CGRect)
        case movingSelection(origin: CGPoint, original: CGRect)
        case drawing(anchor: CGPoint)
        case movingObject(origin: CGPoint, original: AnnotationObject)
        case resizingObject(anchor: SelectionMath.Anchor, original: AnnotationObject)
    }

    let result: CaptureResult
    let settings: AppSettings
    let document: AnnotationDocument

    private(set) var selection: CGRect?
    private(set) var hoverWindow: CGRect?
    private(set) var isDragging = false
    private(set) var toolbarVisible = false
    private(set) var currentTool: AnnotationTool = .select

    var onFinish: (() -> Void)?
    var onError: ((String) -> Void)?
    /// 请求进入文字编辑（由覆盖层挂载原生文本控件）
    var onRequestTextEditing: ((AnnotationObject) -> Void)?

    private var mode: Mode = .idle
    private var overlayWindows: [SelectionOverlayWindow] = []
    private var toolbar: CaptureToolbarPanel?
    private var stylePanel: StylePanel?
    private var didFinish = false
    private var drawingObject: AnnotationObject?
    private var styles: [AnnotationTool: AnnotationStyle] = [:]
    private var lastPenPoint: CGPoint?

    private static let lastSelectionKey = "looklook.lastSelection"

    init(result: CaptureResult, settings: AppSettings) {
        self.result = result
        self.settings = settings
        self.document = AnnotationDocument(canvasSize: .zero)
        document.onChange = { [weak self] in self?.refresh() }
        for tool in AnnotationTool.allCases {
            styles[tool] = .default(for: tool)
        }
    }

    var geometry: ScreenGeometry { result.geometry }
    var dimEnabled: Bool { settings.capture.dimOutsideSelection }
    var dimOpacity: Double { settings.capture.dimOpacity }
    var showAnchors: Bool { settings.capture.showAnchors }
    var showSizeHint: Bool { settings.capture.showSizeHint }
    var canvasSize: CGSize { selection?.size ?? .zero }
    var isStylePanelVisible: Bool { stylePanel != nil }

    private var screenBounds: CGRect {
        result.displays.dropFirst().reduce(result.displays[0].quartzFrame) { $0.union($1.quartzFrame) }
    }

    // MARK: - 生命周期

    func start() {
        onRequestTextEditing = { [weak self] object in
            self?.beginTextEditing(object)
        }
        for display in result.displays {
            let appKitFrame = geometry.appKitRect(fromQuartz: display.quartzFrame)
            let window = SelectionOverlayWindow(frame: appKitFrame)
            let view = SelectionOverlayView(frame: CGRect(origin: .zero, size: appKitFrame.size),
                                            captured: display,
                                            session: self)
            window.contentView = view
            window.orderFrontRegardless()
            overlayWindows.append(window)
        }

        NSApp.activate(ignoringOtherApps: true)
        let mouseQuartz = geometry.quartzPoint(fromAppKit: NSEvent.mouseLocation)
        let keyWindow = overlayWindows.first {
            geometry.quartzRect(fromAppKit: $0.frame).contains(mouseQuartz)
        } ?? overlayWindows.first
        keyWindow?.makeKeyAndOrderFront(nil)

        if settings.capture.rememberLastSelection,
           let saved = Self.loadLastSelection(),
           let clamped = SelectionMath.clamped(saved, to: screenBounds) {
            selection = clamped
            showToolbar()
        } else {
            UserDefaults.standard.removeObject(forKey: Self.lastSelectionKey)
        }
        refresh()
    }

    func finish() {
        guard !didFinish else { return }
        didFinish = true
        hideStylePanel()
        hideToolbar()
        for window in overlayWindows {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        overlayWindows.removeAll()
        NSCursor.arrow.set()
        onFinish?()
    }

    // MARK: - 坐标

    func canvasPoint(fromQuartz point: CGPoint) -> CGPoint {
        guard let selection else { return .zero }
        return CGPoint(x: point.x - selection.minX, y: point.y - selection.minY)
    }

    func quartzPoint(fromCanvas point: CGPoint) -> CGPoint {
        guard let selection else { return .zero }
        return CGPoint(x: selection.minX + point.x, y: selection.minY + point.y)
    }

    private func clampToCanvas(_ rect: CGRect) -> CGRect {
        rect.intersection(CGRect(origin: .zero, size: canvasSize))
    }

    // MARK: - 鼠标

    func handleMouseDown(at point: CGPoint, clickCount: Int) {
        guard let selection else {
            mode = .creatingSelection(anchor: point)
            selection = nil
            refresh()
            return
        }

        let canvas = canvasPoint(fromQuartz: point)

        // 文字对象双击 → 编辑
        if clickCount >= 2,
           let object = document.object(at: canvas), object.tool == .text {
            document.select(object.id)
            onRequestTextEditing?(object)
            return
        }

        // 普通截图语义：选择工具下双击空白选区 = 复制并关闭
        if clickCount >= 2, currentTool == .select, selection.contains(point),
           document.object(at: canvas) == nil {
            performCopy()
            return
        }

        // 绘制工具
        if currentTool != .select {
            beginDrawing(at: canvas)
            return
        }

        // 选择工具：对象锚点 → 对象 → 选区锚点 → 选区内 → 新建选区
        if let selected = document.selectedObject,
           let anchor = objectAnchor(at: canvas, in: selected) {
            document.beginMutation()
            mode = .resizingObject(anchor: anchor, original: selected)
            isDragging = true
            hideStylePanel()
            return
        }
        if let object = document.object(at: canvas) {
            document.beginMutation()
            document.select(object.id)
            mode = .movingObject(origin: canvas, original: object)
            isDragging = true
            hideStylePanel()
            return
        }
        document.select(nil)

        if let anchor = SelectionMath.anchor(at: point, in: selection, tolerance: 5) {
            mode = .resizingSelection(anchor: anchor, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }
        if selection.contains(point) {
            mode = .movingSelection(origin: point, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }

        mode = .creatingSelection(anchor: point)
        isDragging = false
        self.selection = nil
        hoverWindow = nil
        hideToolbar()
        hideStylePanel()
        refresh()
    }

    func handleMouseDragged(to point: CGPoint) {
        isDragging = true
        switch mode {
        case .creatingSelection(let anchor):
            selection = SelectionMath.clamped(SelectionMath.normalized(from: anchor, to: point), to: screenBounds)

        case .resizingSelection(let anchor, let original):
            let resized = SelectionMath.resized(original, anchor: anchor, to: point, bounds: screenBounds)
            selection = SelectionMath.clamped(resized, to: screenBounds)

        case .movingSelection(let origin, let original):
            let moved = original.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
            selection = SelectionMath.nudged(moved, dx: 0, dy: 0, bounds: screenBounds)

        case .drawing(let anchor):
            updateDrawing(from: anchor, to: canvasPoint(fromQuartz: point))

        case .movingObject(let origin, let original):
            let canvas = canvasPoint(fromQuartz: point)
            var moved = original
            let dx = canvas.x - origin.x
            let dy = canvas.y - origin.y
            moved.rect = original.rect.offsetBy(dx: dx, dy: dy)
            moved.points = original.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            document.update(moved)

        case .resizingObject(let anchor, let original):
            let canvas = canvasPoint(fromQuartz: point)
            var resized = original
            let bounds = CGRect(origin: .zero, size: original.tool == .arrow ? canvasSize : canvasSize)
            switch original.tool {
            case .rect, .mosaic, .text:
                resized.rect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
            case .arrow:
                if original.points.count >= 2 {
                    var points = original.points
                    let isStart = hypot(canvas.x - points[0].x, canvas.y - points[0].y)
                        < hypot(canvas.x - points[1].x, canvas.y - points[1].y)
                    if isStart { points[0] = canvas } else { points[1] = canvas }
                    resized.points = points
                    resized.rect = AnnotationObject.bounds(tool: .arrow, points: points, rect: resized.rect)
                }
            case .pen, .select:
                break
            }
            document.update(resized)

        case .idle:
            break
        }
        refresh()
    }

    func handleMouseUp(at point: CGPoint) {
        var wasCreatingSelection = false
        if case .creatingSelection = mode { wasCreatingSelection = true }
        var wasDrawing = false
        if case .drawing = mode { wasDrawing = true }

        if wasCreatingSelection {
            let dragged = (selection?.width ?? 0) > 2 || (selection?.height ?? 0) > 2
            if !dragged {
                selection = nil
                if settings.capture.autoDetectWindow,
                   let window = WindowDetector.window(at: point, in: result.windows) {
                    selection = window.quartzFrame
                    hoverWindow = nil
                }
            }
        }

        if wasDrawing {
            finalizeDrawing()
        }

        mode = .idle
        isDragging = false

        if let current = selection,
           let clamped = SelectionMath.clamped(current, to: screenBounds),
           clamped.width >= 2, clamped.height >= 2 {
            selection = clamped
            saveLastSelection(clamped)
            showToolbar()
            if currentTool != .select { showStylePanel() }
        } else {
            selection = nil
            hideToolbar()
            hideStylePanel()
        }
        refresh()
    }

    func handleMouseMoved(at point: CGPoint) {
        guard !isDragging, selection == nil else { return }
        guard settings.capture.autoDetectWindow,
              let window = WindowDetector.window(at: point, in: result.windows) else {
            if hoverWindow != nil {
                hoverWindow = nil
                refresh()
            }
            return
        }
        if hoverWindow != window.quartzFrame {
            hoverWindow = window.quartzFrame
            refresh()
        }
    }

    // MARK: - 绘制对象

    private func beginDrawing(at canvas: CGPoint) {
        let style = self.style(for: currentTool)
        var object: AnnotationObject
        switch currentTool {
        case .text:
            let width = max(60, canvasSize.width - canvas.x)
            let height = style.fontSize * 1.6
            object = AnnotationObject(tool: .text,
                                      rect: clampToCanvas(CGRect(x: canvas.x, y: canvas.y, width: width, height: height)),
                                      text: "",
                                      style: style)
        case .pen:
            object = AnnotationObject(tool: .pen,
                                      rect: CGRect(x: canvas.x, y: canvas.y, width: 1, height: 1),
                                      points: [canvas],
                                      style: style)
        case .arrow:
            object = AnnotationObject(tool: .arrow,
                                      rect: CGRect(x: canvas.x, y: canvas.y, width: 1, height: 1),
                                      points: [canvas, canvas],
                                      style: style)
        default:
            object = AnnotationObject(tool: currentTool,
                                      rect: CGRect(x: canvas.x, y: canvas.y, width: 1, height: 1),
                                      style: style)
        }

        // add() 自身会压一条撤销快照，这里不再重复压栈
        mode = .drawing(anchor: canvas)
        lastPenPoint = canvas
        isDragging = false
        document.add(object)
        drawingObject = document.selectedObject
        if currentTool == .text {
            // 文字先落一个空对象，等编辑器提交
            onRequestTextEditing?(object)
        }
        refresh()
    }

    private func updateDrawing(from anchor: CGPoint, to canvas: CGPoint) {
        guard var object = drawingObject else { return }
        switch object.tool {
        case .rect, .mosaic:
            object.rect = clampToCanvas(SelectionMath.normalized(from: anchor, to: canvas))
        case .arrow:
            object.points = [anchor, canvas]
            object.rect = AnnotationObject.bounds(tool: .arrow, points: object.points, rect: object.rect)
        case .pen:
            if let last = lastPenPoint, hypot(canvas.x - last.x, canvas.y - last.y) < 1.5 { return }
            object.points.append(canvas)
            object.rect = AnnotationObject.bounds(tool: .pen, points: object.points, rect: object.rect)
            lastPenPoint = canvas
        case .text, .select:
            break
        }
        drawingObject = object
        document.update(object)
    }

    private func finalizeDrawing() {
        guard let object = drawingObject else { return }
        drawingObject = nil
        lastPenPoint = nil

        if object.tool == .text { return } // 由文本编辑器提交
        if object.isDegenerate {
            document.discard(object.id)
            return
        }
        document.update(object)
    }

    /// 文字编辑器提交
    func commitText(objectID: UUID, text: String) {
        guard var object = document.objects.first(where: { $0.id == objectID }) else { return }
        object.text = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.discard(objectID)
            return
        }
        if object.rect.height < object.style.fontSize * 1.4 {
            object.rect.size.height = object.style.fontSize * 1.6
        }
        document.update(object)
        document.select(objectID)
        refresh()
    }

    // MARK: - 对象命中

    private func objectAnchor(at canvas: CGPoint, in object: AnnotationObject) -> SelectionMath.Anchor? {
        guard object.tool == .rect || object.tool == .mosaic || object.tool == .text else { return nil }
        return SelectionMath.anchor(at: canvas, in: object.rect, tolerance: 5)
    }

    // MARK: - 工具与样式

    func setTool(_ tool: AnnotationTool) {
        guard currentTool != tool else {
            // 再次点击同一工具 → 回到选择状态（隐藏选择工具时的兜底入口）
            if tool != .select {
                setTool(.select)
            }
            return
        }
        currentTool = tool
        if tool == .select {
            hideStylePanel()
        } else {
            document.select(nil)
            showStylePanel()
        }
        refreshToolbarState()
        refresh()
    }

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        styles[tool] ?? .default(for: tool)
    }

    func updateStyle(_ style: AnnotationStyle, for tool: AnnotationTool) {
        styles[tool] = style
        if let selected = document.selectedObject, selected.tool == tool {
            var updated = selected
            updated.style = style
            document.beginMutation()
            document.update(updated)
        }
    }

    // MARK: - 键盘

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch event.keyCode {
        case 53: // Esc：分层退出
            if isStylePanelVisible {
                hideStylePanel()
                return true
            }
            if case .drawing = mode {
                cancelCurrentDrawing()
                return true
            }
            if document.selectedID != nil {
                document.select(nil)
                return true
            }
            finish()
            return true

        case 6: // Z
            if flags.contains(.command) {
                if flags.contains(.shift) { document.redo() } else { document.undo() }
                return true
            }
            return false

        case 51, 117: // Delete / Forward Delete
            if document.selectedID != nil {
                document.removeSelected()
                return true
            }
            return true

        case 36, 76: // Return
            if document.selectedID == nil, selection != nil {
                performCopy()
                return true
            }
            return false

        case 123, 124, 125, 126: // 方向键：无对象时微调选区
            if document.selectedID == nil, let selection {
                let step: CGFloat = flags.contains(.shift) ? 10 : 1
                let dx: CGFloat = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
                let dy: CGFloat = event.keyCode == 126 ? -step : (event.keyCode == 125 ? step : 0)
                self.selection = SelectionMath.nudged(selection, dx: dx, dy: dy, bounds: screenBounds)
                if toolbarVisible { showToolbar() }
                refresh()
                return true
            }
            return false

        default:
            return false
        }
    }

    private func cancelCurrentDrawing() {
        if let object = drawingObject, document.selectedObject?.id == object.id {
            document.removeSelected()
        }
        drawingObject = nil
        lastPenPoint = nil
        mode = .idle
        refresh()
    }

    // MARK: - 工具条

    private func showToolbar() {
        guard let selection else {
            hideToolbar()
            return
        }
        let wasVisible = toolbarVisible
        hideToolbar(keepStylePanel: false)

        var actions: [ToolbarAction] = []
        if settings.toolbar.showSelectionTool { actions.append(.select) }
        actions.append(contentsOf: ToolbarAction.defaultActions)

        let panel = CaptureToolbarPanel(actions: actions, iconSize: CGFloat(settings.toolbar.iconSize))
        panel.onAction = { [weak self] action in self?.handle(action: action) }
        let size = panel.frame.size
        let screens = result.displays.map(\.quartzFrame)
        let quartzFrame = ToolbarLayout.frame(selection: selection, size: size, screens: screens)
        panel.setFrame(geometry.appKitRect(fromQuartz: quartzFrame), display: true)
        panel.orderFrontRegardless()
        toolbar = panel
        toolbarVisible = true

        if wasVisible, currentTool != .select { showStylePanel() }
    }

    private func hideToolbar(keepStylePanel: Bool = false) {
        toolbar?.orderOut(nil)
        toolbar?.close()
        toolbar = nil
        toolbarVisible = false
        if !keepStylePanel { hideStylePanel() }
    }

    private func refreshToolbarState() {
        toolbar?.updateActiveAction(currentTool.toolbarAction)
    }

    private func handle(action: ToolbarAction) {
        switch action {
        case .select: setTool(.select)
        case .rect: setTool(.rect)
        case .arrow: setTool(.arrow)
        case .pen: setTool(.pen)
        case .mosaic: setTool(.mosaic)
        case .text: setTool(.text)
        case .save: saveImage()
        default:
            Log.capture.debug("unimplemented toolbar action: \(action.rawValue, privacy: .public)")
        }
    }

    // MARK: - 样式面板

    private func showStylePanel() {
        guard let selection, currentTool != .select else { return }
        let anchorFrame: CGRect
        if let action = currentTool.toolbarAction,
           let buttonFrame = toolbar?.screenFrame(for: action) {
            anchorFrame = buttonFrame
        } else {
            anchorFrame = geometry.appKitRect(fromQuartz: selection)
        }

        hideStylePanel()
        let panel = StylePanel(tool: currentTool, style: style(for: currentTool))
        panel.onChange = { [weak self] style in
            guard let self else { return }
            self.updateStyle(style, for: self.currentTool)
        }
        let size = panel.frame.size
        var origin = CGPoint(x: anchorFrame.minX, y: anchorFrame.minY - size.height - 6)
        let screen = NSScreen.screens.first { $0.frame.intersects(anchorFrame) }?.frame ?? anchorFrame
        if origin.x + size.width > screen.maxX - 8 { origin.x = screen.maxX - 8 - size.width }
        if origin.x < screen.minX + 8 { origin.x = screen.minX + 8 }
        if origin.y < screen.minY + 8 { origin.y = anchorFrame.maxY + 6 }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        stylePanel = panel
    }

    private func hideStylePanel() {
        stylePanel?.orderOut(nil)
        stylePanel?.close()
        stylePanel = nil
    }

    // MARK: - 结果输出

    private func composeFinalImage() -> CGImage? {
        guard let selection,
              let base = CompositeComposer.compose(selection: selection, displays: result.displays) else {
            return nil
        }
        let scale = CGFloat(base.width) / max(1, selection.width)
        return AnnotationRenderer.render(base: base,
                                         canvasSize: selection.size,
                                         objects: document.objects,
                                         scale: scale)
    }

    private func performCopy() {
        guard selection != nil else { return }
        guard let image = composeFinalImage() else {
            Log.output.error("compose failed: \(ErrorCode.captureFailed, privacy: .public)")
            onError?("无法生成截图图像，请重试。")
            return
        }
        do {
            try ClipboardService.copyImage(image)
            if settings.capture.playSoundOnCopy { NSSound(named: "Tink")?.play() }
            Log.output.info("image copied to clipboard: \(image.width)x\(image.height)")
            finish()
        } catch {
            Log.output.error("clipboard write failed: \(ErrorCode.clipboardWriteFailed, privacy: .public)")
            onError?("复制到剪贴板失败，截图内容已保留，可重试。")
        }
    }

    private func saveImage() {
        guard selection != nil else { return }
        guard let image = composeFinalImage() else {
            onError?("无法生成截图图像，请重试。")
            return
        }
        let output = settings.output
        let directory: URL
        if let custom = output.quickSaveDirectory, !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        }
        let format = ImageEncoder.Format(rawValue: output.imageFormat) ?? .png

        var index = 1
        var url = directory.appendingPathComponent("tmp")
        repeat {
            let name = NamingTemplate.render(template: output.namingTemplate,
                                             date: Date(),
                                             index: index,
                                             appName: nil,
                                             windowTitle: nil)
            url = directory.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
            index += 1
        } while FileManager.default.fileExists(atPath: url.path) && index < 1000

        do {
            try ImageEncoder.write(image, to: url, format: format, quality: output.jpegQuality)
            Log.output.info("image saved: \(url.lastPathComponent, privacy: .public)")
            finish()
        } catch {
            Log.output.error("save failed: \(ErrorCode.saveFailed, privacy: .public)")
            onError?("保存失败：\(error.localizedDescription)\n内容已保留，可重试或换目录。")
        }
    }

    // MARK: - 辅助

    /// 在包含该文字对象的覆盖层上挂载原生输入框
    private func beginTextEditing(_ object: AnnotationObject) {
        let origin = quartzPoint(fromCanvas: object.rect.origin)
        let quartzRect = CGRect(origin: origin, size: object.rect.size)
        let target = overlayWindows.first {
            geometry.quartzRect(fromAppKit: $0.frame).intersects(quartzRect)
        } ?? overlayWindows.first
        guard let view = target?.contentView as? SelectionOverlayView else { return }
        view.beginTextEditing(objectID: object.id, canvasRect: object.rect)
    }

    private func refresh() {
        if let selection {
            document.setCanvasSize(selection.size)
        }
        for window in overlayWindows {
            window.contentView?.needsDisplay = true
        }
    }

    private func saveLastSelection(_ rect: CGRect) {
        guard settings.capture.rememberLastSelection else { return }
        UserDefaults.standard.set([rect.minX, rect.minY, rect.width, rect.height],
                                  forKey: Self.lastSelectionKey)
    }

    private static func loadLastSelection() -> CGRect? {
        guard let values = UserDefaults.standard.array(forKey: lastSelectionKey) as? [Double],
              values.count == 4 else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}
