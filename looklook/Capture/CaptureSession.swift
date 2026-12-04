import AppKit

/// 一次截图会话：冻结画面 → 框选 → 工具条 → 复制/保存/取消。
/// 状态与几何都在这里集中处理，覆盖层视图只画图、只转发事件。
@MainActor
final class CaptureSession {

    private enum Mode {
        case idle
        case creating(anchor: CGPoint)
        case resizing(anchor: SelectionMath.Anchor, original: CGRect)
        case moving(origin: CGPoint, original: CGRect)
    }

    let result: CaptureResult
    let settings: AppSettings

    private(set) var selection: CGRect?
    private(set) var hoverWindow: CGRect?
    private(set) var isDragging = false
    private(set) var toolbarVisible = false

    var onFinish: (() -> Void)?
    var onError: ((String) -> Void)?

    private var mode: Mode = .idle
    private var overlayWindows: [SelectionOverlayWindow] = []
    private var toolbar: CaptureToolbarPanel?
    private var didFinish = false

    private static let lastSelectionKey = "looklook.lastSelection"

    init(result: CaptureResult, settings: AppSettings) {
        self.result = result
        self.settings = settings
    }

    var geometry: ScreenGeometry { result.geometry }
    var dimEnabled: Bool { settings.capture.dimOutsideSelection }
    var dimOpacity: Double { settings.capture.dimOpacity }
    var showAnchors: Bool { settings.capture.showAnchors }
    var showSizeHint: Bool { settings.capture.showSizeHint }

    private var screenBounds: CGRect {
        result.displays.dropFirst().reduce(result.displays[0].quartzFrame) { $0.union($1.quartzFrame) }
    }

    // MARK: - 生命周期

    func start() {
        for display in result.displays {
            let quartzFrame = display.quartzFrame
            let appKitFrame = geometry.appKitRect(fromQuartz: quartzFrame)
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
            // 不复用：清掉残留记录，保证下次仍从零开始
            UserDefaults.standard.removeObject(forKey: Self.lastSelectionKey)
        }
        refresh()
    }

    func finish() {
        guard !didFinish else { return }
        didFinish = true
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

    // MARK: - 鼠标

    func handleMouseDown(at point: CGPoint, clickCount: Int) {
        if let selection, clickCount >= 2, selection.contains(point), !isDragging {
            performCopy()
            return
        }
        if let selection, let anchor = SelectionMath.anchor(at: point, in: selection, tolerance: 5) {
            mode = .resizing(anchor: anchor, original: selection)
            isDragging = true
            hideToolbar()
            return
        }
        if let selection, selection.contains(point) {
            mode = .moving(origin: point, original: selection)
            isDragging = true
            hideToolbar()
            return
        }

        mode = .creating(anchor: point)
        isDragging = false
        selection = nil
        hoverWindow = nil
        hideToolbar()
        refresh()
    }

    func handleMouseDragged(to point: CGPoint) {
        isDragging = true
        switch mode {
        case .creating(let anchor):
            selection = SelectionMath.clamped(SelectionMath.normalized(from: anchor, to: point), to: screenBounds)
        case .resizing(let anchor, let original):
            let resized = SelectionMath.resized(original, anchor: anchor, to: point, bounds: screenBounds)
            selection = SelectionMath.clamped(resized, to: screenBounds)
        case .moving(let origin, let original):
            let moved = original.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
            selection = SelectionMath.nudged(moved, dx: 0, dy: 0, bounds: screenBounds)
        case .idle:
            break
        }
        refresh()
    }

    func handleMouseUp(at point: CGPoint) {
        var wasCreating = false
        if case .creating = mode { wasCreating = true }

        if wasCreating {
            let dragged = (selection?.width ?? 0) > 2 || (selection?.height ?? 0) > 2
            if !dragged {
                // 单击不拖：进入窗口捕获判定，不创建 0×0 选区（基线 §3.5）
                selection = nil
                if settings.capture.autoDetectWindow,
                   let window = WindowDetector.window(at: point, in: result.windows) {
                    selection = window.quartzFrame
                    hoverWindow = nil
                }
            }
        }

        mode = .idle
        isDragging = false

        if let current = selection,
           let clamped = SelectionMath.clamped(current, to: screenBounds),
           clamped.width >= 2, clamped.height >= 2 {
            selection = clamped
            saveLastSelection(clamped)
            showToolbar()
        } else {
            selection = nil
            hideToolbar()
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

    // MARK: - 键盘

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: // Esc
            finish()
            return true
        case 36, 76: // Return / Enter
            if selection != nil { performCopy() }
            return true
        case 123: nudge(dx: -step, dy: 0); return true
        case 124: nudge(dx: step, dy: 0); return true
        case 125: nudge(dx: 0, dy: step); return true
        case 126: nudge(dx: 0, dy: -step); return true
        default:
            return false
        }
    }

    private func nudge(dx: CGFloat, dy: CGFloat) {
        guard let selection else { return }
        self.selection = SelectionMath.nudged(selection, dx: dx, dy: dy, bounds: screenBounds)
        saveLastSelection(self.selection!)
        if toolbarVisible { showToolbar() }
        refresh()
    }

    // MARK: - 工具条

    private func showToolbar() {
        guard let selection else {
            hideToolbar()
            return
        }
        hideToolbar()

        var actions: [ToolbarAction] = []
        if settings.toolbar.showSelectionTool { actions.append(.select) }
        actions.append(contentsOf: ToolbarAction.defaultActions)

        let panel = CaptureToolbarPanel(actions: actions, iconSize: CGFloat(settings.toolbar.iconSize))
        panel.onAction = { [weak self] action in
            self?.handle(action: action)
        }
        let size = panel.frame.size
        let screens = result.displays.map(\.quartzFrame)
        let quartzFrame = ToolbarLayout.frame(selection: selection, size: size, screens: screens)
        panel.setFrame(geometry.appKitRect(fromQuartz: quartzFrame), display: true)
        panel.orderFrontRegardless()
        toolbar = panel
        toolbarVisible = true
    }

    private func hideToolbar() {
        toolbar?.orderOut(nil)
        toolbar?.close()
        toolbar = nil
        toolbarVisible = false
    }

    private func handle(action: ToolbarAction) {
        switch action {
        case .save:
            saveImage()
        case .select:
            // P2 才会出现可选中对象；此处先回到选择状态（无对象时不做事，也不留假状态）
            Log.capture.debug("select tool requested (no annotation objects in P1)")
        default:
            // 本阶段未实现的动作按钮为禁用态，不应触发
            Log.capture.debug("unimplemented toolbar action: \(action.rawValue, privacy: .public)")
        }
    }

    // MARK: - 结果输出

    private func performCopy() {
        guard let selection else { return }
        guard let image = CompositeComposer.compose(selection: selection, displays: result.displays) else {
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
            // 复制失败不得先关闭界面（基线 §3.4）
            Log.output.error("clipboard write failed: \(ErrorCode.clipboardWriteFailed, privacy: .public)")
            onError?("复制到剪贴板失败，截图内容已保留，可重试。")
        }
    }

    private func saveImage() {
        guard let selection else { return }
        guard let image = CompositeComposer.compose(selection: selection, displays: result.displays) else {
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

    private func refresh() {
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
