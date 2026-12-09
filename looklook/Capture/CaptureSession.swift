import AppKit
import Foundation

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
        case rotatingObject(original: AnnotationObject)
    }

    let result: CaptureResult
    let settings: AppSettings
    let document: AnnotationDocument
    /// 叠层截图里的层号：0 = 第一层，1 = 压在它上面的第二层
    let layerDepth: Int

    private(set) var selection: CGRect?
    private(set) var hoverWindow: CGRect?
    private(set) var isDragging = false
    private(set) var toolbarVisible = false
    private(set) var currentTool: AnnotationTool = .select
    /// 正在编辑的文字对象；有值时样式面板作用于它，而不是「下次默认样式」
    private(set) var editingTextID: UUID?

    var onFinish: (() -> Void)?
    /// 工具条上点「录屏」：把当前选区交给外层直接开录，不再让用户框第二次
    var onRecordRequest: ((CGRect) -> Void)?
    /// 长截图：把当前选区交给滚动采集，截图界面随即收掉
    var onScrollCapture: ((CGRect) -> Void)?
    var onError: ((String) -> Void)?
    /// 请求进入文字编辑（由覆盖层挂载原生文本控件）
    var onRequestTextEditing: ((AnnotationObject) -> Void)?

    private var mode: Mode = .idle
    private var overlayWindows: [SelectionOverlayWindow] = []
    private var toolbar: CaptureToolbarPanel?
    private var stylePanel: StylePanel?
    private var didFinish = false
    private var ocrTask: Task<Void, Never>?
    private var ocrOverlay: OCROverlayView?
    private var ocrPanel: OCRTextPanel?
    private var ocrStatus: OCRStatusHUD?
    private var ocrResult: OCRResult?
    private var ocrChip: OCRListChip?
    private var translationPanel: OCRTranslationPanel?
    /// 整页 OCR 文本判出来的源语言：预热和翻译共用，避免两边判出不同语言
    private var ocrSourceLanguage: Locale.Language?
    private var translationTask: Task<Void, Never>?
    /// 用户主动「退出选字」后不再自动铺层，直到重新框选
    private var ocrAutoSuppressed = false
    private var tableGrid: TableGrid?
    private var tableOverlay: TableOverlayView?
    private var tablePanel: TablePanel?

    // MARK: 后台预识别（框完就悄悄算，点 OCR 直接用）
    private struct OCRJob {
        let token: Int
        let image: CGImage
        let rect: CGRect
        let pointSize: CGSize
    }
    private struct OCRPrefetched {
        let token: Int
        let rect: CGRect
        let pointSize: CGSize
        let result: OCRResult
    }
    private var ocrPendingJob: OCRJob?
    private var ocrPrefetching = false
    private var ocrPrefetchToken = 0
    private var ocrPrefetched: OCRPrefetched?
    /// 唯一的交互模式源：视图、命中判定、键盘路由都读它，不各自猜
    private(set) var ocrMode: OCRInteractionMode = .normal
    /// 取色模式：只读画布像素、写剪贴板，不改任何标注对象
    private(set) var colorPickMode = false
    private let recentColors = RecentColors()
    /// 取色期间的跟手定时器：不依赖 mouseMoved（面板抢到 key 后遮罩收不到移动事件）
    private var colorPickTimer: Timer?
    private var beautifyController: BeautifyWindowController?
    /// ocrResult 对应的选区；选区一变就作废，绝不能把旧结果套到新区域上
    private var ocrResultRect: CGRect?
    /// 上一次识别为空的选区：同一选区不再自动重试，避免每次 ⌥ 都重跑一遍
    private var ocrEmptyRect: CGRect?
    var isOCRTextMode: Bool { ocrMode == .text }
    var isOCRMode: Bool { ocrOverlay != nil || tableOverlay != nil }
    var isTableMode: Bool { tableOverlay != nil }
    private var drawingObject: AnnotationObject?
    private var styles: [AnnotationTool: AnnotationStyle] = [:]
    private var lastPenPoint: CGPoint?

    private static let lastSelectionKey = "looklook.lastSelection"

    init(result: CaptureResult, settings: AppSettings, layerDepth: Int = 0) {
        self.result = result
        self.settings = settings
        self.layerDepth = layerDepth
        self.document = AnnotationDocument(canvasSize: .zero)
        document.onChange = { [weak self] in self?.refresh() }
        // 画笔/箭头从设置里的「全局默认样式」起步；其余工具沿用各工具的出厂默认。
        // 这里只读默认值，截图内改样式仍然只落在本次会话的 styles 里，不回写设置。
        let defaults = settings.annotation
        for tool in AnnotationTool.allCases {
            var style = AnnotationStyle.default(for: tool)
            switch tool {
            case .pen:
                style.penStyle = PenStyle(rawValue: defaults.penStyle) ?? .standard
                style.color = defaults.penColor
                style.lineWidth = Self.clampWidth(defaults.penWidth)
            case .arrow:
                let preset = ArrowPreset.from(defaults.arrowPreset)
                style.arrowHead = preset.head
                style.shaftStyle = preset.shaft
                style.color = defaults.arrowColor
                style.lineWidth = Self.clampWidth(defaults.arrowWidth)
            default:
                break
            }
            styles[tool] = style
        }
    }

    private static func clampWidth(_ width: Double) -> Double {
        min(AnnotationStyle.maxLineWidth, max(AnnotationStyle.minLineWidth, width))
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
        // 上一轮长截图的收尾条如果还在屏上，先收掉：它的 Esc 监听会抢走这次的键
        ScrollCaptureController.shared.dismissExitPanel()
        // 一进来就把键盘交给覆盖层：不设第一响应者时，还没按下鼠标拖过的那段时间 Esc 无人接收
        keyWindow?.makeFirstResponder(keyWindow?.contentView)

        // 第二层不恢复上次选区：一进来就画出个框，正好盖住第一层的工具条
        if settings.capture.rememberLastSelection,
           layerDepth == 0,
           let saved = Self.loadLastSelection(),
           let clamped = SelectionMath.clamped(saved, to: screenBounds) {
            selection = clamped
            showToolbar()
            scheduleOCRPrefetch()
        } else {
            UserDefaults.standard.removeObject(forKey: Self.lastSelectionKey)
        }
        refresh()
    }

    /// 上面那层退出后，把键盘和绘制权收回这一层：不重设第一响应者，Esc 会没人接
    func resumeAfterUncover() {
        guard !didFinish else { return }
        // 每条工具条各判各的底片，回到这一层时按当前 frame 重铺一次即可
        if let toolbar {
            toolbar.applyBackdrop(ToolbarBackdrop.blurred(from: result,
                                                          quartzRect: geometry.quartzRect(fromAppKit: toolbar.frame)))
        }
        if let stylePanel {
            stylePanel.applyBackdrop(ToolbarBackdrop.blurred(from: result,
                                                             quartzRect: geometry.quartzRect(fromAppKit: stylePanel.frame)))
        }
        let key = overlayWindows.first { $0.isKeyWindow } ?? overlayWindows.first
        key?.makeKeyAndOrderFront(nil)
        key?.makeFirstResponder(key?.contentView)
        refresh()
    }

    func finish() {
        guard !didFinish else { return }
        didFinish = true
        exitOCRMode()
        translationTask?.cancel()
        translationTask = nil
        translationPanel?.orderOut(nil)
        translationPanel?.close()
        translationPanel = nil
        ocrPanel?.orderOut(nil)
        ocrPanel?.close()
        ocrPanel = nil
        ocrChip?.orderOut(nil)
        ocrChip?.close()
        ocrChip = nil
        ocrStatus?.orderOut(nil)
        ocrStatus = nil
        hideStylePanel()
        hideToolbar()
        colorPickMode = false
        colorPickTimer?.invalidate()
        colorPickTimer = nil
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
        if colorPickMode {
            pickColor(at: point)
            return
        }
        // OCR 文字选择模式：鼠标只归文字层，空白处什么都不做（不允许移框/调框）
        if ocrMode == .text { return }
        guard let selection else {
            ocrAutoSuppressed = false
            suspendOCRVisuals()
            mode = .creatingSelection(anchor: point)
            selection = nil
            refresh()
            return
        }

        let canvas = canvasPoint(fromQuartz: point)
        hoverWindow = nil

        // 删除按钮优先命中
        if isPointInDeleteButton(canvas) {
            deleteSelectedWithRenumber()
            hideStylePanel()
            refresh()
            return
        }

        // 旋转柄
        if isPointInRotateHandle(canvas), let selected = document.selectedObject {
            document.beginMutation()
            mode = .rotatingObject(original: selected)
            isDragging = true
            hideStylePanel()
            return
        }

        // 选区边角：任何工具下都优先被 8 个手柄接住（用户 2026-12-06）。
        // 只放 8 个点，内侧整体移动仍然只在选择工具下生效——不然贴边想画框会变成拖选区。
        if let anchor = SelectionMath.anchor(at: point, in: selection, tolerance: 12) {
            suspendOCRVisuals()
            mode = .resizingSelection(anchor: anchor, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }

        // 文字对象双击 → 编辑
        if clickCount >= 2,
           let object = document.object(at: canvas), object.tool == .text {
            document.select(object.id)
            onRequestTextEditing?(object)
            return
        }

        // 双击选区 = 完成截图。任何工具下都生效，但仍优先让文字对象进入编辑。
        if clickCount >= 2, selection.contains(point) {
            completeCapture()
            return
        }

        // 文本工具：先抓已有文字的柄、再拖框，点空白才新建（用户 2026-12-04）
        if currentTool == .text {
            // 双击左右边中 = 恢复自动宽度（否则手动定宽后没法回到包里）
            if clickCount >= 2,
               let selected = document.selectedObject, selected.tool == .text,
               let anchor = objectAnchor(at: canvas, in: selected),
               anchor == .left || anchor == .right {
                var updated = selected
                document.beginMutation()
                updated.layoutMode = .autoWidth
                updated.rect.size = TextLayoutEngine.measure(text: updated.text ?? "",
                                                             style: updated.style,
                                                             mode: .autoWidth)
                document.update(updated)
                document.select(updated.id)
                refresh()
                return
            }
            if let selected = document.selectedObject, selected.tool == .text,
               let anchor = objectAnchor(at: canvas, in: selected) {
                document.beginMutation()
                mode = .resizingObject(anchor: anchor, original: selected)
                isDragging = true
                hideStylePanel()
                return
            }
            if let object = document.object(at: canvas), object.tool == .text {
                document.beginMutation()
                document.select(object.id)
                mode = .movingObject(origin: canvas, original: object)
                isDragging = true
                showStylePanel()
                return
            }
            beginDrawing(at: canvas)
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
            if object.tool == .text {
                showStylePanel()
            } else {
                hideStylePanel()
            }
            return
        }
        document.select(nil)

        if let anchor = SelectionMath.anchor(at: point, in: selection, tolerance: 8) {
            suspendOCRVisuals()
            mode = .resizingSelection(anchor: anchor, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }
        if selection.contains(point) {
            suspendOCRVisuals()
            mode = .movingSelection(origin: point, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }

        ocrAutoSuppressed = false
        suspendOCRVisuals()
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

        case .rotatingObject(let original):
            let canvas = canvasPoint(fromQuartz: point)
            var updated = original
            let center = original.center
            var angle = atan2(canvas.y - center.y, canvas.x - center.x) + .pi / 2
            if NSEvent.modifierFlags.contains(.shift) {
                let step = CGFloat.pi / 12
                angle = (angle / step).rounded() * step
            }
            updated.rotation = angle
            document.update(updated)

        case .resizingObject(let anchor, let original):
            let canvas = original.unrotated(canvasPoint(fromQuartz: point))
            var resized = original
            let bounds = CGRect(origin: .zero, size: original.tool == .arrow ? canvasSize : canvasSize)
            switch original.tool {
            case .rect, .mosaic:
                resized.rect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
            case .number:
                // 编号等比缩放：边长取缩放后高度的均值，保持方形
                let newRect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
                let side = min(newRect.width, newRect.height)
                resized.rect = NumberBadge.rect(center: CGPoint(x: newRect.midX, y: newRect.midY),
                                                size: Double(side), canvas: canvasSize)
            case .text:
                let newRect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
                var updated = original
                if anchor == .left || anchor == .right {
                    // 左右边中：定宽换行，宽度就是用户拉到的宽度
                    let width = max(20, newRect.width)
                    updated.layoutMode = .fixedWidth(width)
                    let size = TextLayoutEngine.measure(text: original.text ?? "",
                                                        style: original.style,
                                                        mode: updated.layoutMode)
                    updated.rect = CGRect(x: newRect.minX,
                                          y: original.rect.minY,
                                          width: width,
                                          height: max(size.height, TextLayoutEngine.lineHeight(for: original.style)))
                } else {
                    // 四角与上下边中：等比放大字号，定宽模式连宽度一起等比缩放，对角固定
                    let ratio = original.rect.height > 1 ? newRect.height / original.rect.height : 1
                    updated.style.fontSize = min(200, max(6, original.style.fontSize * ratio))
                    if let fixed = original.layoutMode.fixedWidth {
                        updated.layoutMode = .fixedWidth(max(20, fixed * ratio))
                    }
                    let size = TextLayoutEngine.measure(text: original.text ?? "",
                                                        style: updated.style,
                                                        mode: updated.layoutMode)
                    let w = max(size.width, 20)
                    let h = max(size.height, TextLayoutEngine.lineHeight(for: updated.style))
                    var origin = CGPoint(x: newRect.minX, y: newRect.minY)
                    switch anchor {
                    case .topLeft: origin = CGPoint(x: newRect.maxX - w, y: newRect.maxY - h)
                    case .topRight: origin = CGPoint(x: newRect.minX, y: newRect.maxY - h)
                    case .bottomLeft: origin = CGPoint(x: newRect.maxX - w, y: newRect.minY)
                    case .bottomRight: origin = CGPoint(x: newRect.minX, y: newRect.minY)
                    case .top: origin = CGPoint(x: newRect.minX, y: newRect.maxY - h)
                    case .bottom: origin = CGPoint(x: newRect.minX, y: newRect.minY)
                    default: break
                    }
                    updated.rect = CGRect(origin: origin, size: CGSize(width: w, height: h))
                }
                resized = updated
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
        var wasAdjustingSelection = wasCreatingSelection
        switch mode {
        case .resizingSelection, .movingSelection: wasAdjustingSelection = true
        default: break
        }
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
        hoverWindow = nil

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

        // 框选完成或调过框：悄悄识别一次，用户点 OCR 时零等待
        if wasAdjustingSelection {
            scheduleOCRPrefetch()
        }
    }

    func handleMouseMoved(at point: CGPoint) {
        if colorPickMode {
            updateColorLoupe(at: point)
            return
        }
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

    // MARK: - 美化

    /// 带着当前标注结果进独立工作区；截图主链路不动，关窗即回到编辑
    private func openBeautifyWorkspace() {
        guard let image = composeFinalImage() else {
            onError?("无法生成截图图像，请重试。")
            return
        }
        if let existing = beautifyController {
            existing.show()
            return
        }
        let controller = BeautifyWindowController(base: image)
        controller.onClose = { [weak self] in
            self?.beautifyController = nil
        }
        beautifyController = controller
        controller.show()
    }

    // MARK: - 编号

    /// 删编号时后续自动连号，删除与重排压在同一条撤销记录里
    private func deleteSelectedWithRenumber() {
        guard let selected = document.selectedObject else { return }
        guard selected.tool == .number else {
            document.removeSelected()
            refresh()
            return
        }
        document.beginMutation()
        document.removeSilently(selected.id)
        for (id, value) in NumberBadge.renumbered(document.objects) {
            guard var object = document.objects.first(where: { $0.id == id }),
                  object.numberValue != value else { continue }
            object.numberValue = value
            document.update(object)
        }
        document.select(nil)
        refresh()
    }

    // MARK: - 绘制对象

    private func beginDrawing(at canvas: CGPoint) {
        let style = self.style(for: currentTool)
        var object: AnnotationObject
        switch currentTool {
        case .text:
            // 画布 y 向下，点击点就是文字左上角；初始只有一行高，宽度跟着第一个字符长
            let height = TextLayoutEngine.lineHeight(for: style)
            object = AnnotationObject(tool: .text,
                                      rect: clampToCanvas(CGRect(x: canvas.x, y: canvas.y, width: 1, height: height)),
                                      text: "",
                                      style: style,
                                      layoutMode: .autoWidth)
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
        case .number:
            // 编号是点一下就落一个，不拖拽
            let rect = NumberBadge.rect(center: canvas,
                                        size: style.numberSize,
                                        canvas: CGSize(width: canvasSize.width, height: canvasSize.height))
            let object = AnnotationObject(tool: .number,
                                          rect: rect,
                                          numberValue: NumberBadge.nextValue(in: document.objects),
                                          style: style)
            document.add(object)
            refresh()
            return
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
            beginTextEditing(object, isNew: true)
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
            object.rect = AnnotationObject.bounds(tool: object.tool, points: object.points, rect: object.rect)
            lastPenPoint = canvas
        case .text, .select, .number:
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
        // 用户 2026-12-04：画完一笔要留在当前工具、二级条不关、样式保持，方便连续画
        if stylePanel == nil { showStylePanel() }
    }

    /// 文字编辑器提交
    func commitText(objectID: UUID, text: String) {
        editingTextID = nil
        guard var object = document.objects.first(where: { $0.id == objectID }) else { return }
        object.text = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.discard(objectID)
            return
        }
        object.rect.size = TextLayoutEngine.measure(text: text, style: object.style, mode: object.layoutMode)
        document.update(object)
        // 保留选中：这样提交后四角/旋转柄还能继续抓；点空白仍然会新建文字
        currentTool = .text
        refreshToolbarState()
        refresh()
        showStylePanel()
    }

    // MARK: - 对象命中

    private func objectAnchor(at canvas: CGPoint, in object: AnnotationObject) -> SelectionMath.Anchor? {
        guard object.tool == .rect || object.tool == .mosaic || object.tool == .text else { return nil }
        return SelectionMath.anchor(at: object.unrotated(canvas), in: object.rect, tolerance: 5)
    }

    /// 旋转柄位置（画布坐标）：对象上边中点沿旋转方向外移 26pt
    func rotateHandleCanvasPoint(for object: AnnotationObject) -> CGPoint {
        let center = object.center
        let local = CGPoint(x: object.rect.midX, y: object.rect.minY - 26)
        let dx = local.x - center.x
        let dy = local.y - center.y
        let cosA = cos(object.rotation)
        let sinA = sin(object.rotation)
        return CGPoint(x: center.x + dx * cosA - dy * sinA,
                       y: center.y + dx * sinA + dy * cosA)
    }

    /// 编辑中点到手柄：覆盖层据此决定「先提交再把点击交出去」
    func isPointOnEditingHandle(_ canvasPoint: CGPoint) -> Bool {
        guard let object = document.selectedObject, object.tool == .text else { return false }
        if isPointInRotateHandle(canvasPoint) { return true }
        return objectAnchor(at: canvasPoint, in: object) != nil
    }

    func isPointInRotateHandle(_ canvasPoint: CGPoint) -> Bool {
        guard currentTool == .select || currentTool == .text,
              let object = document.selectedObject else { return false }
        let handle = rotateHandleCanvasPoint(for: object)
        return hypot(canvasPoint.x - handle.x, canvasPoint.y - handle.y) <= 11
    }

    // MARK: - 工具与样式

    func setTool(_ tool: AnnotationTool) {
        if colorPickMode { leaveColorPick() }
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
        // 文字层接不接鼠标由 currentTool 决定，工具一变光标区就得重算
        if let overlay = ocrOverlay {
            overlay.window?.invalidateCursorRects(for: overlay)
        }
    }

    // MARK: - 取色

    private func toggleColorPick() {
        if colorPickMode { leaveColorPick() } else { beginColorPick() }
    }

    /// 从工具条或样式面板的吸管进来。面板不关：取完色还要接着调粗细
    func beginColorPick() {
        guard selection != nil else { return }
        colorPickMode = true
        toolbar?.updateActiveAction(.colorPick)
        for window in overlayWindows {
            if let view = window.contentView as? SelectionOverlayView { view.clearColorPick() }
        }
        // 点面板/工具条上的吸管会把 key 抢到那个窗口，遮罩就收不到 mouseMoved。
        // 两件事一起做：把光标下的遮罩设成 key，再用定时器跟手，彻底不靠移动事件。
        let mouse = NSEvent.mouseLocation
        if let window = overlayWindows.first(where: { $0.frame.contains(mouse) }) {
            window.makeKeyAndOrderFront(nil)
        }
        updateColorLoupe(at: geometry.quartzPoint(fromAppKit: mouse))
        colorPickTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self, self.colorPickMode else { return }
            self.updateColorLoupe(at: self.geometry.quartzPoint(fromAppKit: NSEvent.mouseLocation))
        }
        RunLoop.main.add(timer, forMode: .common)
        colorPickTimer = timer
    }

    private func leaveColorPick() {
        guard colorPickMode else { return }
        colorPickMode = false
        colorPickTimer?.invalidate()
        colorPickTimer = nil
        for window in overlayWindows {
            if let view = window.contentView as? SelectionOverlayView { view.clearColorPick() }
        }
        refreshToolbarState()
    }

    private func overlayView(containingAppKit point: CGPoint) -> SelectionOverlayView? {
        for window in overlayWindows where window.frame.contains(point) {
            if let view = window.contentView as? SelectionOverlayView { return view }
        }
        return nil
    }

    /// 放大镜画在遮罩视图自己身上（同一层，不会被蒙层盖住）
    private func updateColorLoupe(at quartz: CGPoint) {
        guard colorPickMode else { return }
        let appKit = geometry.appKitPoint(fromQuartz: quartz)
        for window in overlayWindows {
            guard let view = window.contentView as? SelectionOverlayView else { continue }
            if window.frame.contains(appKit) {
                view.updateColorPick(atScreen: appKit)
            } else {
                view.clearColorPick()
            }
        }
    }

    /// 一次取色：这一下就是"选中这个颜色"，不是复制色号。
    /// 当前是标注工具就设成它的颜色；在选择工具下则设为所有绘制工具的默认色，取完直接能画。
    private func pickColor(at quartz: CGPoint) {
        let appKit = geometry.appKitPoint(fromQuartz: quartz)
        guard let view = overlayView(containingAppKit: appKit),
              let sample = view.colorPickSample(atScreen: appKit, size: SelectionOverlayView.loupePatchSide) else { return }
        recentColors.remember(sample.color)
        applyPickedColor(sample.color)
        leaveColorPick()
        statusHUD().show("已取色 \(sample.color.hexString)", near: NSEvent.mouseLocation, autoHide: 1.0)
        if settings.capture.playSoundOnCopy {
            NSSound(named: "Tink")?.play()
        }
    }

    private func applyPickedColor(_ color: RGBAColor) {
        if let panel = stylePanel {
            panel.applyPickedColor(color)      // 面板开着：走面板的 onChange，样式和选中环一起更新
            return
        }
        let tools: [AnnotationTool] = currentTool == .select
            ? [.rect, .arrow, .pen, .mosaic, .text]
            : [currentTool]
        for tool in tools {
            var style = self.style(for: tool)
            style.color = color
            updateStyle(style, for: tool)
        }
    }

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        styles[tool] ?? .default(for: tool)
    }

    /// 只改「下一个要画的对象」的默认样式，不动已经画好的对象（用户 2026-12-04 明确要求）。
    func updateStyle(_ style: AnnotationStyle, for tool: AnnotationTool) {
        styles[tool] = style
    }

    /// 文字对象自身的样式编辑（字体/字号/粗细/颜色），必须作用在当前这个对象上。
    func applyStyle(_ style: AnnotationStyle, toObject id: UUID) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        object.style = style
        if object.tool == .text {
            object.rect.size = TextLayoutEngine.measure(text: object.text ?? "",
                                                        style: style,
                                                        mode: object.layoutMode)
        }
        document.beginMutation()
        document.update(object)
        if editingTextID == id {
            for window in overlayWindows {
                (window.contentView as? SelectionOverlayView)?.applyStyleToEditor(style)
            }
        }
        refresh()
    }

    // MARK: - 键盘

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // OCR 文字选择模式优先吃这三个键；Esc 只退模式，不关截图窗口
        if ocrMode == .text {
            if isTableMode {
                // 表格模式：Esc 退回文字选字；⌘C 复制整表 TSV，都不关截图
                if event.keyCode == 53 {
                    exitTableMode(restoreText: true)
                    return true
                }
                if event.keyCode == 8, flags.contains(.command) {
                    if let text = tableGrid?.tsv(), !text.isEmpty {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        flashCopyFeedback(text)
                    }
                    return true
                }
                return true
            }
            switch event.keyCode {
            case 53:                    // Esc
                leaveOCRTextMode()
                return true
            case 8 where flags.contains(.command):      // ⌘C
                copyOCRSelection()
                return true
            case 0 where flags.contains(.command):      // ⌘A
                ocrOverlay?.selectAll()
                return true
            default:
                break
            }
        }

        switch event.keyCode {
        case 53: // Esc：分层退出
            if colorPickMode {
                leaveColorPick()
                return true
            }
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
                deleteSelectedWithRenumber()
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
                scheduleOCRPrefetch()
                return true
            }
            return false

        default:
            return false
        }
    }

    /// 撤销 / 重做（工具条按钮与 ⌘Z / ⇧⌘Z 共用一条路径）
    func undo() {
        guard document.undo() else { return }
        refresh()
        refreshToolbarState()
    }

    func redo() {
        guard document.redo() else { return }
        refresh()
        refreshToolbarState()
    }

    /// 工具条的复制按钮：与双击选区同样的输出路径
    private func copyImage() {
        performCopy()
    }

    private func cancelCurrentDrawing() {
        if let object = drawingObject, document.selectedObject?.id == object.id {
            deleteSelectedWithRenumber()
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
        // 顺序与显隐来自外观设置：紧凑成一条，只保留真正要画的内联工具
        actions.append(contentsOf: ToolbarOrder.visibleActions(order: settings.toolbar.order,
                                                              hidden: settings.toolbar.hidden))
        let panel = CaptureToolbarPanel(actions: actions,
                                        iconSize: CGFloat(settings.toolbar.iconSize),
                                        includeSelector: settings.toolbar.showSelectionTool)
        panel.onAction = { [weak self] action in self?.handle(action: action) }
        panel.onToolSelect = { [weak self] action in self?.pickToolFromMenu(action) }
        panel.updateActiveAction(currentTool.toolbarAction)
        let size = panel.frame.size
        let screens = result.displays.map(\.quartzFrame)
        let quartzFrame = ToolbarLayout.frame(selection: selection, size: size, screens: screens,
                                              preferred: StyleBarPosition(rawValue: settings.toolbar.effectiveStyleBarPosition) ?? .automatic)
        panel.setFrame(geometry.appKitRect(fromQuartz: quartzFrame), display: true)
        panel.applyBackdrop(ToolbarBackdrop.blurred(from: result, quartzRect: quartzFrame))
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

    /// 选择块菜单：选中当前工具不应触发「再点一次回选择」的切换语义
    private func pickToolFromMenu(_ action: ToolbarAction) {
        if let tool = AnnotationTool.allCases.first(where: { $0.toolbarAction == action }) {
            if tool != currentTool { setTool(tool) }
        } else {
            handle(action: action)
        }
    }

    private func handle(action: ToolbarAction) {
        // OCR 文字模式下点任何非「选择」工具，先进回普通模式；文字层本身留着，下次 ⌥ 秒开
        let annotationTools: Set<ToolbarAction> = [.rect, .arrow, .pen, .mosaic, .text, .number]
        if ocrMode == .text, action != .select, action != .ocr {
            leaveOCRTextMode()
        }
        // 复制/保存/钉图/关闭/录屏/长截图才真正退出选字模式
        if action != .ocr, !annotationTools.contains(action), action != .select, ocrOverlay != nil {
            exitOCRMode()
        }
        // 工具类动作统一走映射：新增工具只要在 AnnotationTool 里挂上 toolbarAction 就能点，不用再来这里补一行
        if let tool = AnnotationTool.allCases.first(where: { $0.toolbarAction == action }) {
            setTool(tool)
            return
        }
        switch action {
        case .select: setTool(.select)
        case .rect: setTool(.rect)
        case .arrow: setTool(.arrow)
        case .pen: setTool(.pen)
        case .undo: undo()
        case .redo: redo()
        case .close: finish()
        case .copy: copyImage()
        case .mosaic: setTool(.mosaic)
        case .text: setTool(.text)
        case .pin: pinImage()
        case .ocr: runOCR()
        case .save: saveImage()
        case .record:
            // 截图界面里的录屏入口：当前截图不落盘，选区直接当录制区域
            let region = selection
            finish()
            if let region { onRecordRequest?(region) }
        case .beautify:
            openBeautifyWorkspace()
        case .colorPick:
            toggleColorPick()
        case .scrollCapture:
            // 长截图：同上，选区就是采集视口
            let region = selection
            finish()
            if let region { onScrollCapture?(region) }
        default:
            Log.capture.debug("unimplemented toolbar action: \(action.rawValue, privacy: .public)")
        }
    }

    // MARK: - 样式面板

    private func showStylePanel() {
        guard let selection else { return }

        // 选择工具下：只有选中文字对象时才出面板（文字内容要能改字重/字号/字体）；
        // 其它对象不弹面板，避免「改参数顺手改掉已画对象」。
        let tool: AnnotationTool
        let style: AnnotationStyle
        let targetObjectID: UUID?
        if let editingID = editingTextID,
           let editing = document.objects.first(where: { $0.id == editingID }) {
            tool = .text
            style = editing.style
            targetObjectID = editing.id
        } else if currentTool == .select {
            guard let object = document.selectedObject, object.tool == .text else {
                hideStylePanel()
                return
            }
            tool = .text
            style = object.style
            targetObjectID = object.id
        } else {
            tool = currentTool
            style = self.style(for: currentTool)
            targetObjectID = nil
        }

        let anchorFrame: CGRect
        if let action = tool.toolbarAction,
           let buttonFrame = toolbar?.screenFrame(for: action) {
            anchorFrame = buttonFrame
        } else {
            anchorFrame = geometry.appKitRect(fromQuartz: selection)
        }

        hideStylePanel()
        // 第二行按自身内容宽度，居中挂在第一行下方（2026-12-06 用户定的版式）。
        // 不再把两行拉成同宽：参数少时（画笔只有粗细+颜色）会空出一大片。
        let panel = StylePanel(tool: tool, style: style)
        panel.onPickColor = { [weak self] in self?.beginColorPick() }
        // 换工具/换字体会重建内容、变宽变窄；此时必须按新宽度重新居中，
        // 否则宽度一缩，左边不动、右边缩回去，看着就成了左对齐。
        panel.onLayoutSize = { [weak self, weak panel] size in
            guard let self, let panel, panel.isVisible else { return }
            self.recenterStylePanel(panel, size: size)
        }
        panel.onChange = { [weak self] newStyle in
            guard let self else { return }
            if let id = targetObjectID {
                self.applyStyle(newStyle, toObject: id)
            } else {
                self.updateStyle(newStyle, for: tool)
            }
        }
        let size = panel.frame.size
        placeStylePanel(panel, size: size, anchor: anchorFrame)

        // 进场：从工具条一侧轻轻滑出 + 渐显，别硬生生"啪"地出现
        let finalFrame = panel.frame
        let towardToolbar: CGFloat = (toolbar?.frame.midY ?? finalFrame.midY) > finalFrame.midY ? 8 : -8
        if AppearanceRuntime.isReduceMotionOn {
            panel.alphaValue = 1
            panel.setFrame(finalFrame, display: true)
            panel.orderFrontRegardless()
        } else {
            var startFrame = finalFrame
            startFrame.origin.y += towardToolbar
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(finalFrame, display: true)
            }
        }
        stylePanel = panel
    }

    /// 统一摆放：先按「工具条 + 二级条」的总高度决定放下面还是上面，再让二级条贴工具条同侧。
    /// 用户 2026-12-05：不许出现一个在框上一个在框下的混合状态。
    private func placeStylePanel(_ panel: StylePanel, size: CGSize, anchor: CGRect) {
        guard let selection else { return }
        let appKitSelection = geometry.appKitRect(fromQuartz: selection)

        if let toolbar {
            let screens = result.displays.map(\.quartzFrame)
            let preferred = StyleBarPosition(rawValue: settings.toolbar.effectiveStyleBarPosition) ?? .automatic
            let quartzFrame = ToolbarLayout.frame(selection: selection,
                                                  size: toolbar.frame.size,
                                                  screens: screens,
                                                  reserveBelow: StylePanelLayout.gap + size.height,
                                                  preferred: preferred)
            let appKitFrame = geometry.appKitRect(fromQuartz: quartzFrame)
            if appKitFrame != toolbar.frame {
                toolbar.setFrame(appKitFrame, display: true)
                // 位置变了必须重裁：否则玻璃透出来的是旧位置的画面
                toolbar.applyBackdrop(ToolbarBackdrop.blurred(from: result, quartzRect: quartzFrame))
            }
        }

        // 工具条上沿高于选区下沿 = 它已经被翻到上方，二级条必须跟着上去；
        // 用户固定了方向时，工具条和二级条一起固定，不再看空间
        let preferred = StyleBarPosition(rawValue: settings.toolbar.effectiveStyleBarPosition) ?? .automatic
        let side: PanelSide = preferred.side
            ?? ((toolbar?.frame.maxY ?? 0) > appKitSelection.minY + 1 ? .above : .below)
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) }?.frame ?? appKitSelection
        let reference = toolbar?.frame ?? appKitSelection
        var origin = CGPoint(x: reference.midX - size.width / 2,
                             y: side == .below ? reference.minY - StylePanelLayout.gap - size.height
                                               : reference.maxY + StylePanelLayout.gap)
        let clamped = StylePanelLayout.clamp(CGRect(origin: origin, size: size), screen: screen)
        origin = clamped.origin
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.applyBackdrop(ToolbarBackdrop.blurred(from: result,
                                                    quartzRect: geometry.quartzRect(fromAppKit: panel.frame)))
    }

    /// 只动水平位置：贴着第一行的中线居中，纵向间距和竖向位置都不碰
    private func recenterStylePanel(_ panel: StylePanel, size: CGSize) {
        let reference = toolbar?.frame ?? panel.frame
        let screen = NSScreen.screens.first { $0.frame.intersects(panel.frame) }?.frame ?? reference
        var frame = panel.frame
        frame.size = size
        frame.origin.x = reference.midX - size.width / 2
        let target = StylePanelLayout.clamp(frame, screen: screen)
        guard abs(target.origin.x - panel.frame.origin.x) > 0.5 else { return }
        panel.setFrame(target, display: true)
        // 位置变了，玻璃底要按新矩形重裁，否则模糊块和窗口对不上
        panel.applyBackdrop(ToolbarBackdrop.blurred(from: result,
                                                    quartzRect: geometry.quartzRect(fromAppKit: panel.frame)))
    }

    /// 二级条收起后，工具条按自身高度重算一次，回到默认的「选区下方」
    private func restoreToolbarPlacement() {
        guard let selection, let toolbar else { return }
        let screens = result.displays.map(\.quartzFrame)
        let preferred = StyleBarPosition(rawValue: settings.toolbar.effectiveStyleBarPosition) ?? .automatic
        let frame = ToolbarLayout.frame(selection: selection, size: toolbar.frame.size,
                                        screens: screens, preferred: preferred)
        let appKitFrame = geometry.appKitRect(fromQuartz: frame)
        if appKitFrame != toolbar.frame {
            toolbar.setFrame(appKitFrame, display: true)
            toolbar.applyBackdrop(ToolbarBackdrop.blurred(from: result, quartzRect: frame))
        }
    }

    /// 文字输入时按实际文字尺寸改对象矩形（不压撤销栈）
    func resizeTextObject(id: UUID, to size: CGSize) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        object.rect.size = CGSize(width: max(20, size.width), height: max(12, size.height))
        document.update(object)
        refresh()
    }

    /// 编辑文字期间二级条必须一直在
    func ensureStylePanelVisible() {
        if stylePanel == nil { showStylePanel() }
    }

    /// 滚轮改粗细/字号：连续等比步进，一格一小步，反向立即生效；选择工具下改当前选中的对象
    func handleScroll(delta: CGFloat) {
        guard delta != 0 else { return }

        if currentTool == .select {
            guard var object = document.selectedObject else { return }
            let step = Double(delta)
            switch object.tool {
            case .rect, .arrow, .pen:
                object.style.lineWidth = AnnotationStyle.adjustedWidth(from: object.style.lineWidth, step: step)
            case .text:
                object.style.fontSize = AnnotationStyle.adjustedFontSize(from: object.style.fontSize, step: step)
            case .mosaic:
                object.style.mosaicStrength = min(1, max(0.05, object.style.mosaicStrength + step * 0.05))
            case .number:
                var style = object.style
                style.numberSize = min(NumberBadge.sizeRange.upperBound,
                                       max(NumberBadge.sizeRange.lowerBound,
                                           style.numberSize + step * 2))
                object.style = style
                let side = CGFloat(style.numberSize)
                object.rect = NumberBadge.rect(center: object.center, size: style.numberSize, canvas: canvasSize)
                _ = side
            case .select:
                return
            }
            document.update(object)
            refresh()
            return
        }

        var updated = style(for: currentTool)
        let step = Double(delta)
        switch currentTool {
        case .rect, .arrow, .pen:
            updated.lineWidth = AnnotationStyle.adjustedWidth(from: updated.lineWidth, step: step)
        case .text:
            updated.fontSize = AnnotationStyle.adjustedFontSize(from: updated.fontSize, step: step)
        case .mosaic:
            updated.mosaicStrength = min(1, max(0.05, updated.mosaicStrength + step * 0.05))
        case .number:
            updated.numberSize = min(NumberBadge.sizeRange.upperBound,
                                     max(NumberBadge.sizeRange.lowerBound, updated.numberSize + step * 2))
        case .select:
            return
        }
        updateStyle(updated, for: currentTool)
        stylePanel?.update(style: updated)
        refresh()
    }

    /// 右键 = 结束当前这次操作（文字录入 → 正在绘制 → 选中态 → 退出截图）
    func handleRightMouseDown(at point: CGPoint) {
        if case .drawing = mode {
            cancelCurrentDrawing()
            return
        }
        if document.selectedID != nil {
            document.select(nil)
            hideStylePanel()
            return
        }
        finish()
    }

    /// 选中对象右上角的删除按钮（画布坐标）
    func deleteButtonCanvasRect(for object: AnnotationObject) -> CGRect {
        let side: CGFloat = 18
        // 贴住旋转后的右上角
        let corner = CGPoint(x: object.rect.maxX, y: object.rect.minY)
        let dx = corner.x - object.center.x
        let dy = corner.y - object.center.y
        let cosA = cos(object.rotation)
        let sinA = sin(object.rotation)
        var origin = CGPoint(x: object.center.x + dx * cosA - dy * sinA + 6,
                             y: object.center.y + dx * sinA + dy * cosA - side - 6)
        if origin.y < 0 { origin.y += side + 12 }
        if origin.x + side > canvasSize.width { origin.x -= side + 12 }
        return CGRect(x: origin.x, y: origin.y, width: side, height: side)
    }

    func isPointInDeleteButton(_ canvasPoint: CGPoint) -> Bool {
        guard currentTool == .select || currentTool == .text,
              let object = document.selectedObject else { return false }
        return deleteButtonCanvasRect(for: object).insetBy(dx: -3, dy: -3).contains(canvasPoint)
    }

    private func hideStylePanel() {
        let wasVisible = stylePanel != nil
        stylePanel?.orderOut(nil)
        stylePanel?.close()
        stylePanel = nil
        if wasVisible {
            let natural = CaptureToolbarPanel.size(for: [], iconSize: CGFloat(settings.toolbar.iconSize),
                                                   includeSelector: settings.toolbar.showSelectionTool).width
            toolbar?.setBarWidth(natural)
            restoreToolbarPlacement()
        }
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

    /// 双击选区完成截图：按设置分流到 复制 / 保存 / 钉图 / 什么都不做。
    /// 工具条上的复制、保存按钮是明确指令，不走这里。
    private func completeCapture() {
        switch settings.capture.effectiveAfterCaptureAction {
        case "save": quickSave()
        case "pin": pinImage()
        case "none": finish()
        default: performCopy()
        }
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
            saveCopyIfNeeded(image)
        } catch {
            Log.output.error("clipboard write failed: \(ErrorCode.clipboardWriteFailed, privacy: .public)")
            onError?("复制到剪贴板失败，截图内容已保留，可重试。")
        }
    }

    /// 「同时存一份」：剪贴板已经成功了，这里失败只记日志，不打断用户——
    /// 复制本身是主操作，不能因为磁盘权限问题把已经拿到的图变成一次报错。
    private func saveCopyIfNeeded(_ image: CGImage) {
        guard settings.capture.saveCopyAlongside else { return }
        writeImage(image) { result in
            if case .failure(let error) = result {
                Log.output.error("sidecar save failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// 「钉图」按钮：把当前选区（含标注）贴到桌面，然后结束本次截图
    private func pinImage() {
        guard let selection else { return }
        guard let image = composeFinalImage() else {
            onError?("无法生成钉图，请重试。")
            return
        }
        // 钉图窗口落在原选区位置：选区是 quartz 坐标（y 向下），PinWindow 用 appKit 坐标。
        let center = result.geometry.appKitPoint(fromQuartz: CGPoint(x: selection.midX, y: selection.midY))
        PinManager.shared.pin(image: image, pointSize: selection.size, at: center)
        finish()
        saveCopyIfNeeded(image)
    }

    /// 拖框/移框/调框开始时撤掉文字层画面，但**不丢识别结果**：
    /// 选区没变的话下次 ⌥ 立刻恢复，不重新识别；选区变了由 ocrResultRect 比对自然作废。
    private func suspendOCRVisuals() {
        ocrMode = .normal
        if let overlay = ocrOverlay {
            (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
        }
        ocrOverlay = nil
        ocrChip?.orderOut(nil)
        ocrPanel?.orderOut(nil)
        translationPanel?.orderOut(nil)
        exitTableMode(restoreText: false)
        ocrStatus?.hideNow()
        refreshOCRCursorRects()
    }

    // MARK: - 模式切换（⌥ 切换，不是长按）

    /// ⌥ 按一下：普通截图模式 ⇄ OCR 文字选择模式。返回是否真的切了。
    @discardableResult
    func toggleOCRTextMode() -> Bool {
        guard OCRModeSwitch.canToggle(toolIsSelect: currentTool == .select,
                                      isIdle: isIdleForModeSwitch,
                                      hasSelection: selection.map { $0.width >= 2 && $0.height >= 2 } ?? false) else {
            return false
        }
        if ocrMode == .text {
            leaveOCRTextMode()
        } else {
            enterOCRTextMode()
        }
        return true
    }

    private var isIdleForModeSwitch: Bool {
        if case .idle = mode { return true }
        return false
    }

    private func enterOCRTextMode() {
        guard let selection else { return }
        ocrMode = .text
        refreshOCRCursorRects()

        // 已有文字层：直接可交互，不再跑识别
        if ocrOverlay != nil { return }

        // 缓存命中（本次选区已算过）：直接铺，不重新识别
        if let result = ocrResult, ocrResultRect == selection {
            presentOCR(result, automatic: true)
            return
        }
        if let cached = ocrPrefetched, cached.rect == selection, cached.token == ocrPrefetchToken {
            ocrPrefetched = nil
            guard !cached.result.text.isEmpty else {
                let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
                statusHUD().show("没有识别到文字", near: anchor, autoHide: 2.4)
                return
            }
            presentOCR(cached.result, automatic: true)
            return
        }

        // 还在算：明确告诉用户，算完自动进入可选状态
        if ocrPrefetching || ocrTask != nil {
            let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
            statusHUD().show("正在识别…", near: anchor, autoHide: 3.0)
            return
        }

        // 这个选区已经识别过且为空：只说清楚，不反复重跑
        if ocrEmptyRect == selection {
            let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
            statusHUD().show("没有识别到文字，重新框选可再试", near: anchor, autoHide: 2.6)
            return
        }

        // 没缓存也没在跑：这一个选区只补识别一次
        startRecognition(presentWhenDone: true)
    }

    private func leaveOCRTextMode() {
        ocrMode = .normal
        // 结果、文字选择范围都留着，下次 ⌥ 立刻恢复，不重新识别；只是不再接鼠标、不再绘制
        refreshOCRCursorRects()
    }

    private func refreshOCRCursorRects() {
        for window in overlayWindows {
            if let view = window.contentView { window.invalidateCursorRects(for: view) }
            if let overlay = ocrOverlay { window.invalidateCursorRects(for: overlay) }
        }
    }

    // MARK: - OCR（原截图选字）

    /// 「文字识别」入口（工具条图标已按用户要求移除，此路径保留给自检/快捷键扩展）
    private func runOCR() {
        guard ocrTask == nil else { return }
        guard let selection, composeFinalImage() != nil else {
            onError?("无法生成识别用图像，请重试。")
            return
        }
        // 框完就已经悄悄算好了：直接铺层，零等待
        if let cached = ocrPrefetched,
           cached.token == ocrPrefetchToken,
           cached.rect == selection {
            ocrPrefetched = nil
            Log.ocr.info("ocr prefetch hit")
            presentOCR(cached.result)
            return
        }

        exitOCRMode()
        startRecognition(presentWhenDone: true)
    }

    /// 跑一次识别；presentWhenDone 为真时成功后直接铺层，否则只留在缓存里
    private func startRecognition(presentWhenDone: Bool) {
        guard ocrTask == nil else { return }
        guard let selection, let image = composeFinalImage() else {
            onError?("无法生成识别用图像，请重试。")
            return
        }

        let pointSize = selection.size
        let hud = statusHUD()
        let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
        hud.show("正在识别…", near: anchor, autoHide: 3.0)
        Log.ocr.info("ocr start: \(Int(pointSize.width))x\(Int(pointSize.height))")

        ocrTask = Task { [weak self] in
            do {
                let result = try await OCRService.recognize(image: image, options: OCROptions())
                await MainActor.run {
                    guard let self else { return }
                    self.ocrTask = nil
                    guard !result.text.isEmpty else {
                        hud.show("没有识别到文字，可重试", near: anchor, autoHide: 2.4)
                        return
                    }
                    hud.hideNow()
                    self.ocrEmptyRect = nil
                    if presentWhenDone {
                        self.presentOCR(result)
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.ocrTask = nil
                    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    Log.ocr.error("ocr failed: \(message, privacy: .public)")
                    hud.show(message, near: anchor, autoHide: 2.6)
                }
            }
        }
    }

    /// 预识别回来只做缓存；只有已经处在 OCR 文字选择模式时才自动铺层（普通模式绝不抢鼠标）
    private func autoPresentOCRIfReady(_ result: OCRResult, rect: CGRect) {
        guard ocrMode == .text,
              ocrAutoSuppressed == false,
              ocrOverlay == nil, tableOverlay == nil,
              currentTool == .select,
              selection == rect,
              case .idle = mode else { return }
        ocrStatus?.hideNow()
        guard !result.text.isEmpty else {
            let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: rect.minX, y: rect.maxY))
            statusHUD().show("没有识别到文字", near: anchor, autoHide: 2.4)
            return
        }
        presentOCR(result, automatic: true)
    }

    // MARK: - 翻译

    /// 右键「翻译」：只把选中的字符串发出去，不传图、不传整个选区
    private func requestTranslation() {
        guard let overlay = ocrOverlay, let selection else { return }
        let paragraphs = overlay.selectedParagraphs
        let text = paragraphs.joined(separator: "\n")
        let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
        guard !paragraphs.isEmpty else {
            statusHUD().show("先选中要翻译的文字", near: anchor, autoHide: 1.6)
            return
        }
        guard translationTask == nil else { return }

        // 先亮面板再翻译：引擎冷启动要几秒，干等会让用户以为没点上
        showTranslationPending(source: text)

        translationTask = Task { [weak self] in
            guard let self else { return }
            do {
                // 一次会话翻完所有段：逐段各开一次会话会把引擎冷启动重复 N 次（实测 20 秒）
                let outcome = try await OCRTranslator.translate(paragraphs: paragraphs,
                                                                source: self.ocrSourceLanguage)
                guard !Task.isCancelled else { return }
                self.translationTask = nil
                if outcome.translated.count == 1 {
                    let single = OCRTranslationOutcome(sourceLanguage: outcome.source,
                                                       targetLanguage: outcome.target,
                                                       translated: outcome.translated[0])
                    self.showTranslation(source: paragraphs[0], outcome: single)
                } else {
                    let pairs = zip(paragraphs, outcome.translated).map { (source: $0.0, translated: $0.1) }
                    self.showTranslation(pairs: pairs, sourceLanguage: outcome.source,
                                         targetLanguage: outcome.target)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.translationTask = nil
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.showTranslationFailure(source: text, message: message)
                Log.ocr.info("translate failed: \(message, privacy: .public)")
            }
        }
    }

    private func makeTranslationPanel() -> OCRTranslationPanel {
        let panel = OCRTranslationPanel()
        panel.onCopy = { [weak self] in
            guard let self, !self.translationPanelText.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.translationPanelText, forType: .string)
            self.flashCopyFeedback(self.translationPanelText)
        }
        panel.onClose = { [weak self] in
            self?.translationPanel?.orderOut(nil)
        }
        // 原文改完 1.5 秒自动重译：只改错字不用重新框选
        panel.onEditSource = { [weak self] text in
            self?.retranslate(edited: text)
        }
        panel.onOpenSettings = {
            // 系统翻译语言面板；老系统上没有这个深链就退回设置首页
            let deepLink = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")
            if let deepLink, !NSWorkspace.shared.open(deepLink) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
            }
        }
        return panel
    }

    private var translationPanelText: String {
        translationPanel?.translationText ?? ""
    }

    private func showTranslation(source: String, outcome: OCRTranslationOutcome) {
        guard let selection else { return }
        let panel = translationPanel ?? makeTranslationPanel()
        let wasVisible = panel.isVisible
        translationPanel = panel
        panel.update(source: source, outcome: outcome)
        if !wasVisible { panel.setFrameOrigin(panelOrigin(for: panel)) }
        panel.orderFrontRegardless()
        panel.makeKey()
        Log.ocr.info("translated \(outcome.sourceLanguage, privacy: .public)->\(outcome.targetLanguage, privacy: .public) chars=\(source.count, privacy: .public)")
    }

    /// 原文被改过后的重译：同一块面板原地刷新，不重开、不动选区
    private func retranslate(edited: String) {
        let trimmed = edited.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        translationTask?.cancel()
        translationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let outcome = try await OCRTranslator.translate(trimmed)
                guard !Task.isCancelled else { return }
                self.translationTask = nil
                self.showTranslation(source: trimmed, outcome: outcome)
            } catch {
                guard !Task.isCancelled else { return }
                self.translationTask = nil
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.showTranslationFailure(source: trimmed, message: message)
                Log.ocr.info("translate (edited) failed: \(message, privacy: .public)")
            }
        }
    }

    private func showTranslation(pairs: [(source: String, translated: String)],
                                 sourceLanguage: String, targetLanguage: String) {
        guard let selection else { return }
        let panel = translationPanel ?? makeTranslationPanel()
        let wasVisible = panel.isVisible
        translationPanel = panel
        panel.update(pairs: pairs, sourceLanguage: sourceLanguage, targetLanguage: targetLanguage)
        if !wasVisible { panel.setFrameOrigin(panelOrigin(for: panel)) }
        panel.orderFrontRegardless()
        panel.makeKey()
        Log.ocr.info("translated \(sourceLanguage, privacy: .public)->\(targetLanguage, privacy: .public) paragraphs=\(pairs.count, privacy: .public)")
    }

    private func showTranslationPending(source: String) {
        guard let selection else { return }
        let panel = translationPanel ?? makeTranslationPanel()
        let wasVisible = panel.isVisible
        translationPanel = panel
        panel.updatePending(source: source)
        if !wasVisible { panel.setFrameOrigin(panelOrigin(for: panel)) }
        panel.orderFrontRegardless()
    }

    private func showTranslationFailure(source: String, message: String) {
        guard let selection else { return }
        let panel = translationPanel ?? makeTranslationPanel()
        let wasVisible = panel.isVisible
        translationPanel = panel
        panel.updateFailure(source: source, message: message)
        if !wasVisible { panel.setFrameOrigin(panelOrigin(for: panel)) }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    // MARK: - 预识别

    /// 选区定下来就排一次后台识别；同一时刻只跑一个，新的覆盖旧的，结果只留最新的那次
    private func scheduleOCRPrefetch() {
        guard let selection, selection.width >= 2, selection.height >= 2 else {
            ocrPrefetched = nil
            return
        }
        if ocrEmptyRect != selection { ocrEmptyRect = nil }
        guard let image = composeFinalImage() else { return }
        ocrPrefetchToken += 1
        ocrPendingJob = OCRJob(token: ocrPrefetchToken,
                               image: image,
                               rect: selection,
                               pointSize: selection.size)
        if ocrPrefetched?.token != ocrPrefetchToken { ocrPrefetched = nil }
        startOCRPrefetchIfIdle()
    }

    private func startOCRPrefetchIfIdle() {
        guard !ocrPrefetching, let job = ocrPendingJob else { return }
        ocrPendingJob = nil
        ocrPrefetching = true
        // 低优先级：Vision 不能取消，那就让它慢慢跑，别跟画标注抢 CPU
        let started = Date()
        Task { [weak self] in
            guard let self else { return }
            let result = try? await OCRService.recognize(image: job.image, options: OCROptions())
            await MainActor.run {
                let cost = Int(Date().timeIntervalSince(started) * 1000)
                Log.ocr.info("prefetch done: \(cost, privacy: .public)ms lines=\(result?.lines.count ?? -1, privacy: .public)")
                if job.token == self.ocrPrefetchToken {
                    self.ocrStatus?.hideNow()
                    if let result, !result.text.isEmpty {
                        self.ocrEmptyRect = nil
                        self.ocrPrefetched = OCRPrefetched(token: job.token,
                                                           rect: job.rect,
                                                           pointSize: job.pointSize,
                                                           result: result)
                        self.autoPresentOCRIfReady(result, rect: job.rect)
                    } else {
                        // 这一版就是没字：记住，别再自动重试，等用户重新框选
                        self.ocrEmptyRect = job.rect
                    }
                }
                self.ocrPrefetching = false
                self.startOCRPrefetchIfIdle()
            }
        }
    }

    private func statusHUD() -> OCRStatusHUD {
        if let ocrStatus { return ocrStatus }
        let hud = OCRStatusHUD()
        ocrStatus = hud
        return hud
    }

    /// 把识别结果铺成选择层；失败或空结果时不会走到这里
    private func presentOCR(_ result: OCRResult, automatic: Bool = false) {
        guard let selection else { return }
        let model = OCRSelectionModel(result: result)
        ocrResult = result
        ocrResultRect = selection

        // 语言只在整页文本上判一次，存下来给预热和翻译共用：
        // 同一份内容判两次会出现“预热按 Romanian、翻译按 English”的分叉，两边语言对不同，预热等于白做
        let detected = OCRTranslator.detectSource(result.text)
        ocrSourceLanguage = detected
        // 铺文字层的同时预热翻译会话：右键翻译时就不用再等引擎冷启动
        if #available(macOS 15.0, *) {
            let source = detected ?? Locale.Language(identifier: "en")
            SystemTranslationHost.shared.warmUp(source: source, target: OCRTranslator.preferredTarget())
        }

        guard let target = overlayWindows.first(where: { geometry.quartzRect(fromAppKit: $0.frame).intersects(selection) })
                ?? overlayWindows.first,
              let view = target.contentView as? SelectionOverlayView else { return }

        let overlay = OCROverlayView(frame: .zero, model: model)
        overlay.onCopySelection = { [weak self] in self?.copyOCRSelection() }
        overlay.onCopyAll = { [weak self] in self?.copyAllOCRText() }
        overlay.onPinText = { [weak self] in self?.pinOCRText() }
        overlay.onToggleList = { [weak self] in self?.toggleOCRTextPanel() }
        overlay.onShowTable = { [weak self] in self?.showTableMode() }
        overlay.onExit = { [weak self] in self?.exitOCRMode() }
        overlay.onTranslate = { [weak self] in self?.requestTranslation() }
        // 只有 OCR 文字选择模式才让文字层接鼠标；普通模式一律不接
        overlay.isTextLayerActive = { [weak self] in self?.isOCRTextMode ?? false }
        view.installOCROverlay(overlay, selection: selection)
        ocrOverlay = overlay
        target.makeKey()
        target.makeFirstResponder(view)

        // 「文字列表」小按钮贴在选区右上角外沿，随时能展开面板
        let chip = ocrChip ?? makeOCRListChip()
        ocrChip = chip
        let appKitSelection = geometry.appKitRect(fromQuartz: selection)
        chip.setFrameOrigin(CGPoint(x: appKitSelection.minX, y: appKitSelection.maxY + 8))
        chip.orderFrontRegardless()

        if !automatic {
            let hud = statusHUD()
            let hint = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
            hud.show("拖选文字，⌘C 复制", near: hint, autoHide: 2.2)
        }
        Log.ocr.info("ocr overlay ready: chars=\(model.chars.count, privacy: .public) lines=\(result.lines.count, privacy: .public) automatic=\(automatic, privacy: .public)")
    }

    private func makeOCRListChip() -> OCRListChip {
        let chip = OCRListChip()
        chip.onToggle = { [weak self] in self?.toggleOCRTextPanel() }
        return chip
    }

    // MARK: - 表格模式

    /// 从当前 OCR 结果推断表格；识别不出结构就说清楚，不硬造
    private func showTableMode() {
        guard let result = ocrResult, let selection else { return }
        guard let grid = TableDetector.detect(from: result), !grid.isEmpty else {
            let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
            statusHUD().show("这块区域没识别出表格结构", near: anchor, autoHide: 1.8)
            return
        }
        presentTable(grid)
    }

    private func presentTable(_ grid: TableGrid) {
        guard let selection else { return }
        tableGrid = grid

        // 文字选择层让位给表格预览线，但识别结果留着，随时能切回去
        if let overlay = ocrOverlay {
            (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
            ocrOverlay = nil
        }
        guard let target = overlayWindows.first(where: { geometry.quartzRect(fromAppKit: $0.frame).intersects(selection) })
                ?? overlayWindows.first,
              let view = target.contentView as? SelectionOverlayView else { return }

        if let overlay = tableOverlay {
            (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
        }
        let overlay = TableOverlayView(frame: .zero, grid: grid)
        view.installOCROverlay(overlay, selection: selection)
        tableOverlay = overlay

        let panel = tablePanel ?? makeTablePanel()
        tablePanel = panel
        panel.update(grid: grid)
        panel.setFrameOrigin(panelOrigin(for: panel, selection: selection))
        panel.orderFrontRegardless()

        let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
        let hint = grid.isLowConfidence
            ? "识别出 \(grid.rowCount)×\(grid.columnCount) 表格，结构不确定，请核对"
            : "识别出 \(grid.rowCount)×\(grid.columnCount) 表格，可改单元格"
        statusHUD().show(hint, near: anchor, autoHide: 2.4)
        Log.ocr.info("table overlay ready: \(grid.rowCount)x\(grid.columnCount, privacy: .public) rows cols")
    }

    private func makeTablePanel() -> TablePanel {
        let panel = TablePanel(grid: tableGrid ?? TableGrid(rows: [], confidence: 0, warnings: [],
                                                           columnDividers: [], rowDividers: []))
        panel.onGridChange = { [weak self] grid in
            self?.tableGrid = grid
            if let overlay = self?.tableOverlay {
                (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
                self?.tableOverlay = nil
                if let selection = self?.selection { self?.presentTableKeepingPanel(grid, selection: selection) }
            }
        }
        panel.onCopyTSV = { [weak self] in
            guard let grid = self?.tableGrid else { return }
            let text = grid.tsv()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self?.flashCopyFeedback(text)
        }
        panel.onPinTable = { [weak self] in
            guard let self, let grid = self.tableGrid, let selection else { return }
            let center = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.midX, y: selection.midY))
            PinManager.shared.pin(table: grid, pointSize: selection.size, at: center)
            exitTableMode(restoreText: true)
        }
        panel.onRetry = { [weak self] in
            guard let self else { return }
            exitTableMode(restoreText: false)
            runOCR()
        }
        panel.onSwitchToText = { [weak self] in
            self?.exitTableMode(restoreText: true)
        }
        panel.onEscape = { [weak self] in
            self?.exitTableMode(restoreText: true)
        }
        panel.onCollapse = { [weak self] in
            self?.tablePanel?.orderOut(nil)
        }
        return panel
    }

    /// 改过单元格后只重画预览线，面板不重建，编辑不丢
    private func presentTableKeepingPanel(_ grid: TableGrid, selection: CGRect) {
        guard let target = overlayWindows.first(where: { geometry.quartzRect(fromAppKit: $0.frame).intersects(selection) })
                ?? overlayWindows.first,
              let view = target.contentView as? SelectionOverlayView else { return }
        let overlay = TableOverlayView(frame: .zero, grid: grid)
        view.installOCROverlay(overlay, selection: selection)
        tableOverlay = overlay
    }

    /// 退出表格模式；`restoreText` 为真时把文字选字层铺回来
    private func exitTableMode(restoreText: Bool) {
        if let overlay = tableOverlay {
            (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
        }
        tableOverlay = nil
        tableGrid = nil
        tablePanel?.orderOut(nil)
        if restoreText, let result = ocrResult {
            presentOCR(result)
        }
    }

    /// Esc / 切工具 / 结束截图时摘掉选择层；原截图与标注原样保留
    func exitOCRMode() {
        ocrAutoSuppressed = true
        ocrMode = .normal
        // 结果留着：选区没变时再按 ⌥ 直接恢复，不重新识别；选区一变 ocrResultRect 就对不上，自然作废
        translationTask?.cancel()
        translationTask = nil
        if let panel = translationPanel {
            panel.orderOut(nil)
        }
        if let overlay = ocrOverlay {
            (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
        }
        ocrOverlay = nil
        exitTableMode(restoreText: false)
        ocrResult = nil
        if let panel = ocrPanel {
            panel.orderOut(nil)
        }
        ocrChip?.orderOut(nil)
        ocrStatus?.hideNow()
        Log.ocr.info("ocr mode exited")
    }

    // MARK: - OCR 复制 / 钉图 / 面板

    private func copyOCRSelection() {
        guard let overlay = ocrOverlay else { return }
        let text = overlay.selectedTextReflowed
        guard !text.isEmpty else {
            let anchor = selection.map { geometry.appKitPoint(fromQuartz: CGPoint(x: $0.minX, y: $0.maxY)) } ?? .zero
            statusHUD().show("先选中文字再复制", near: anchor, autoHide: 1.4)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Log.ocr.info("copy selection: chars=\(text.count, privacy: .public)")
        flashCopyFeedback(text)
    }

    private func copyAllOCRText() {
        guard let overlay = ocrOverlay else { return }
        let text = overlay.allTextReflowed
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Log.ocr.info("copy all: chars=\(text.count, privacy: .public)")
        flashCopyFeedback(text)
    }

    /// 复制成功的即时反馈：鼠标旁一个小气泡 +（按设置）系统提示音。
    /// 只报字符数，不把复制内容写回界面或日志。
    private func flashCopyFeedback(_ text: String) {
        let count = text.count
        let message = count == 0 ? "已复制" : "已复制 \(count) 个字符"
        statusHUD().show(message, near: NSEvent.mouseLocation, autoHide: 1.2)
        if settings.capture.playSoundOnCopy {
            NSSound(named: "Tink")?.play()
        }
    }

    private func pinOCRText() {
        let text: String
        if let overlay = ocrOverlay, !overlay.selectedText.isEmpty {
            text = overlay.selectedTextReflowed
        } else if let panel = ocrPanel,
                  let selected = panel.textView?.selectedRange(), selected.length > 0,
                  let panelText = panel.textView?.string as NSString? {
            text = panelText.substring(with: selected)
        } else {
            text = ocrOverlay?.allTextReflowed ?? ""
        }
        guard !text.isEmpty, let selection else { return }
        var style = AnnotationStyle.default(for: .text)
        style.fontSize = 14
        let center = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.maxX + 12, y: selection.maxY))
        PinManager.shared.pin(text: text, style: style, at: center)
        Log.ocr.info("text pin from capture: chars=\(text.count, privacy: .public)")
    }

    /// 文字列表面板：默认收起，点「文字列表」或右键菜单才出现
    private func toggleOCRTextPanel() {
        guard let result = ocrResult, let selection else { return }
        if let panel = ocrPanel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let panel = ocrPanel ?? makeOCRTextPanel()
        ocrPanel = panel
        panel.configure(result: result, text: ocrOverlay?.allTextReflowed ?? result.text)
        panel.setFrameOrigin(panelOrigin(for: panel, selection: selection))
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func makeOCRTextPanel() -> OCRTextPanel {
        let panel = OCRTextPanel()
        panel.onCopyAll = { [weak self] in
            guard let text = self?.ocrPanel?.textView?.string, !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self?.flashCopyFeedback(text)
        }
        panel.onCopySelection = { [weak self] in
            guard let view = self?.ocrPanel?.textView else { return }
            let range = view.selectedRange()
            guard range.length > 0, let text = (view.string as NSString?)?.substring(with: range) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self?.flashCopyFeedback(text)
        }
        panel.onSelectAll = { [weak self] in
            self?.ocrPanel?.textView?.selectAll(nil)
        }
        panel.onPinText = { [weak self] in self?.pinOCRText() }
        panel.onExportTXT = { [weak self] in self?.exportOCRText(asMarkdown: false) }
        panel.onExportMarkdown = { [weak self] in self?.exportOCRText(asMarkdown: true) }
        panel.onRetry = { [weak self] in self?.runOCR() }
        panel.onShowTable = { [weak self] in self?.showTableMode() }
        panel.onCollapse = { [weak self] in self?.ocrPanel?.orderOut(nil) }
        return panel
    }

    /// 表格面板、OCR 文字面板继续贴选区：它们是一屏大面板，跟着鼠标走反而挡手
    private func panelOrigin(for panel: NSPanel, selection: CGRect) -> CGPoint {
        let appKit = geometry.appKitRect(fromQuartz: selection)
        let screen = NSScreen.screens.first { $0.frame.intersects(appKit) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        var x = appKit.maxX + 12
        if x + size.width > visible.maxX - 8 { x = appKit.minX - size.width - 12 }
        if x < visible.minX + 8 { x = min(visible.maxX - size.width - 8, appKit.minX) }
        var y = appKit.maxY - size.height
        y = min(max(visible.minY + 8, y), visible.maxY - size.height - 8)
        return CGPoint(x: x, y: y)
    }

    /// 翻译浮层贴在鼠标右下方 12pt（主流划词工具的做法），右侧或下方不够就翻到另一侧。
    /// 不再贴着选区算：框选一大片时选区右边往往已经到屏幕边缘，浮层会被挤到很远。
    private func panelOrigin(for panel: NSPanel) -> CGPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        var x = mouse.x + 12
        if x + size.width > visible.maxX - 8 { x = mouse.x - size.width - 12 }
        x = min(max(visible.minX + 8, x), visible.maxX - size.width - 8)
        var y = mouse.y - size.height - 12
        if y < visible.minY + 8 { y = mouse.y + 12 }
        y = min(max(visible.minY + 8, y), visible.maxY - size.height - 8)
        return CGPoint(x: x, y: y)
    }

    private func exportOCRText(asMarkdown: Bool) {
        guard let text = ocrPanel?.textView?.string, !text.isEmpty else { return }
        let save = NSSavePanel()
        save.nameFieldStringValue = asMarkdown ? "识别文本.md" : "识别文本.txt"
        guard save.runModal() == .OK, let url = save.url else { return }
        let body = asMarkdown ? "# 识别文本\n\n\(text)\n" : text
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            Log.ocr.info("exported: markdown=\(asMarkdown, privacy: .public)")
        } catch {
            onError?("导出失败：\(error.localizedDescription)")
        }
    }

    /// 点「保存」/⌘S：弹保存框，初始目录是设置里的默认保存文件夹（默认桌面），文件名按模板预填。
    /// 自动流程（截图后自动保存）走 quickSave，不弹框。
    private func saveImage() {
        guard selection != nil else { return }
        guard let image = composeFinalImage() else {
            onError?("无法生成截图图像，请重试。")
            return
        }
        let output = settings.output
        let format = ImageEncoder.Format(rawValue: output.imageFormat) ?? .png
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .jpeg ? .jpeg : .png]
        panel.directoryURL = Self.saveDirectory(output)
        panel.nameFieldStringValue = NamingTemplate.render(template: output.namingTemplate,
                                                           date: Date(), index: nil,
                                                           appName: nil, windowTitle: nil)
            + "." + format.fileExtension
        panel.canCreateDirectories = true
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = panel.url else { return }
            Self.outputQueue.async {
                do {
                    try ImageEncoder.write(image, to: url, format: format, quality: output.jpegQuality)
                    Log.output.info("image saved: \(url.lastPathComponent, privacy: .public)")
                    Task { @MainActor in self.finish() }
                } catch {
                    Log.output.error("save failed: \(ErrorCode.saveFailed, privacy: .public)")
                    Task { @MainActor in
                        self.onError?("保存失败：\(error.localizedDescription)\n内容已保留，可重试或换目录。")
                    }
                }
            }
        }
        // 必须是 sheet：覆盖层窗口在 .screenSaver 级（1000），NSSavePanel 的独立面板只有 .modalPanel（8），
        // 直接 begin 会弹在覆盖层下面，用户看到的就是"点了保存没反应"。挂成 sheet 后跟父窗口同一层。
        if let host = overlayWindows.first(where: { $0.isKeyWindow }) ?? overlayWindows.first {
            panel.beginSheetModal(for: host, completionHandler: handle)
        } else {
            panel.level = CaptureLayer.level(offset: 1)
            panel.begin(completionHandler: handle)
        }
    }

    /// 设置的保存目录；没设或目录已不可用都回落到桌面
    static func saveDirectory(_ output: OutputSettings) -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        guard let custom = output.quickSaveDirectory, !custom.isEmpty else { return desktop }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: custom, isDirectory: &isDirectory),
              isDirectory.boolValue,
              FileManager.default.isWritableFile(atPath: custom) else { return desktop }
        return URL(fileURLWithPath: custom, isDirectory: true)
    }

    /// 一键保存：不弹框，直接按模板写进默认目录（截图后自动保存、复制时同时存一份走这里）
    private func quickSave() {
        guard selection != nil else { return }
        guard let image = composeFinalImage() else {
            onError?("无法生成截图图像，请重试。")
            return
        }
        writeImage(image) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.finish()
            case .failure(let error):
                self.onError?("保存失败：\(error.localizedDescription)\n内容已保留，可重试或换目录。")
            }
        }
    }

    /// 编码并写盘，整段放后台队列：全屏 PNG 编码实测 200ms+，放主线程就是「点保存卡一下」。
    /// 只回报结果，报不报错、要不要关窗由调用方决定（「同时存一份」失败只记日志）。
    private func writeImage(_ image: CGImage, completion: @escaping (Result<Void, Error>) -> Void) {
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

        Self.outputQueue.async {
            do {
                try ImageEncoder.write(image, to: url, format: format, quality: output.jpegQuality)
                Log.output.info("image saved: \(url.lastPathComponent, privacy: .public)")
                Task { @MainActor in completion(.success(())) }
            } catch {
                Log.output.error("save failed: \(ErrorCode.saveFailed, privacy: .public)")
                Task { @MainActor in completion(.failure(error)) }
            }
        }
    }

    /// 输出串行队列：同一时刻只写一个文件，顺序与用户操作顺序一致
    private static let outputQueue = DispatchQueue(label: "com.looklook.output", qos: .userInitiated)

    // MARK: - 辅助

    /// 在包含该文字对象的覆盖层上挂载原生输入框
    /// `isNew` 为真表示这是刚 add 的对象，撤销快照已经由 add 压过，不重复压
    private func beginTextEditing(_ object: AnnotationObject, isNew: Bool = false) {
        if !isNew { document.beginMutation() }
        editingTextID = object.id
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
        let fullRedraw = ProcessInfo.processInfo.environment["LOOKLOOK_FULL_REDRAW"] != nil
        for window in overlayWindows {
            guard let view = window.contentView as? SelectionOverlayView else { continue }
            if fullRedraw {
                view.invalidateAll()
            } else {
                view.refreshChrome()
            }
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
