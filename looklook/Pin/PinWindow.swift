import AppKit

/// 一张贴图的窗口。
///
/// 无边框、不激活应用、常驻所有 Space 与全屏之上；拖动靠窗口自身，
/// 缩放/透明度在内容视图里处理，这样和截图覆盖层完全解耦。
final class PinWindow: NSPanel {

    let pinID = UUID()
    private(set) var content: PinContent
    private(set) var scale: CGFloat = 1
    private(set) var imageOpacity: CGFloat = 1
    /// 原始内容尺寸（点）
    let baseSize: CGSize

    private var imageView: PinImageView?

    init(content: PinContent, baseSize: CGSize, frame: CGRect) {
        self.content = content
        self.baseSize = baseSize
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)

        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        animationBehavior = .none

        let view = PinImageView(frame: CGRect(origin: .zero, size: frame.size), window: self)
        contentView = view
        imageView = view
        applyScale(1)
        view.needsDisplay = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc 关闭：只在贴图自己成为键盘焦点时生效，不装全局监听，避免抢占别的应用
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            PinManager.shared.close(self)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        PinManager.shared.close(self)
    }

    // MARK: - 缩放 / 透明度

    func applyScale(_ newScale: CGFloat) {
        let clamped = min(PinGeometry.maxScale, max(PinGeometry.minScale, newScale))
        guard let currentFrame = contentView?.window?.frame else { return }
        let anchorX = currentFrame.minX
        let anchorY = currentFrame.maxY
        let size = CGSize(width: baseSize.width * clamped, height: baseSize.height * clamped)
        scale = clamped
        setFrame(CGRect(x: anchorX, y: anchorY - size.height, width: size.width, height: size.height),
                 display: true)
        imageView?.needsDisplay = true
    }

    func applyOpacity(_ value: CGFloat) {
        imageOpacity = min(1, max(0.2, value))
        alphaValue = imageOpacity
    }
}

/// 贴图内容视图：画图、拖动、滚轮缩放、⌥+滚轮调透明度、右键菜单。
final class PinImageView: NSView {

    private unowned let pin: PinWindow
    private var zoomGate = PinZoomGate()

    init(frame: CGRect, window: PinWindow) {
        self.pin = window
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        guard case let .image(cgImage) = pin.content else { return }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.interpolationQuality = .high
        context.draw(cgImage, in: bounds)
        context.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        // 点中哪张就把哪张抬到最前，多张叠在一起时才切得动
        window?.orderFrontRegardless()
        // 抢键盘焦点，Esc 才能落到这张图上（面板不激活应用，只拿 key）
        window?.makeKey()
        // 双击关闭（Snipaste 同款手势）
        if event.clickCount == 2 {
            PinManager.shared.close(pin)
            return
        }
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        // 普通滚轮缩放；按住 ⌥ 改透明度（手册 v3 约定）。
        // 缩放/透明度都按“档”走，不拿原始 delta 直连——见 PinZoomGate。
        let steps = zoomGate.steps(now: event.timestamp,
                                   phase: event.phase,
                                   momentumPhase: event.momentumPhase,
                                   isPrecise: event.hasPreciseScrollingDeltas,
                                   delta: event.scrollingDeltaY)
        guard steps != 0 else { return }
        if event.modifierFlags.contains(.option) {
            pin.applyOpacity(PinGeometry.opacity(pin.imageOpacity, steps: steps))
        } else {
            pin.applyScale(PinGeometry.scaled(pin.scale, steps: steps))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "关闭这张贴图", action: #selector(closePin), keyEquivalent: "").target = self
        menu.addItem(withTitle: "复制图片", action: #selector(copyPin), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关闭全部贴图", action: #selector(closeAll), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func closePin() { PinManager.shared.close(pin) }
    @objc private func copyPin() { PinManager.shared.copyImage(of: pin) }
    @objc private func closeAll() { PinManager.shared.closeAll() }
}
