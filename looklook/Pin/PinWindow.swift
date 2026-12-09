import AppKit

/// 一张钉图的窗口。
///
/// 无边框、不激活应用、常驻所有 Space 与全屏之上；拖动靠窗口自身，
/// 缩放/透明度在内容视图里处理，这样和截图覆盖层完全解耦。
final class PinWindow: NSPanel {

    let pinID = UUID()
    private(set) var content: PinContent
    private(set) var scale: CGFloat = 1
    private(set) var imageOpacity: CGFloat = 1
    /// 锁定后不能拖、不能缩放调透明度、双击和 Esc 都不关，防手滑
    private(set) var isLocked = false
    /// 原始内容尺寸（点）
    let baseSize: CGSize

    private var imageView: PinImageView?
    private var textView: PinTextView?
    private var tableView: PinTableView?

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

        let bounds = CGRect(origin: .zero, size: frame.size)
        switch content {
        case .image:
            let view = PinImageView(frame: bounds, window: self)
            contentView = view
            imageView = view
        case let .text(text, style):
            let view = PinTextView(frame: bounds, window: self, text: text, style: style)
            contentView = view
            textView = view
        case let .table(grid):
            let view = PinTableView(frame: bounds, window: self, grid: grid)
            contentView = view
            tableView = view
        case let .file(url):
            let view = PinFileView(frame: bounds, window: self, url: url)
            contentView = view
        }
        // 钉图窗口没有系统边框，统一补一圈描边，压在任意底色上都能看出边界
        if let contentView {
            contentView.addSubview(PinBorderOverlay(frame: contentView.bounds))
        }
        contentView?.needsDisplay = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc 关闭：只在钉图自己成为键盘焦点时生效，不装全局监听，避免抢占别的应用
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            guard !isLocked else { return }
            PinManager.shared.close(self)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        guard !isLocked else { return }
        PinManager.shared.close(self)
    }

    // MARK: - 锁定

    func setLocked(_ locked: Bool) {
        isLocked = locked
        Log.capture.info("pin \(locked ? "locked" : "unlocked", privacy: .public)")
    }

    @objc private func toggleLockAction() { setLocked(!isLocked) }

    /// 各内容视图的右键菜单共用这一段：锁定、关闭这张/其他/全部、恢复
    func appendPinMenuItems(to menu: NSMenu) {
        menu.addItem(withTitle: isLocked ? "解锁这张钉图" : "锁定这张钉图",
                     action: #selector(toggleLockAction), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关闭这张钉图", action: #selector(closeSelfAction), keyEquivalent: "").target = self
        menu.addItem(withTitle: "关闭其他钉图", action: #selector(closeOthersAction), keyEquivalent: "").target = self
        menu.addItem(withTitle: "关闭全部钉图", action: #selector(closeAllAction), keyEquivalent: "").target = self
        if PinManager.shared.canRestore {
            let restore = NSMenuItem(title: "恢复上一张钉图", action: #selector(restoreAction), keyEquivalent: "z")
            restore.keyEquivalentModifierMask = .command
            restore.target = self
            menu.addItem(restore)
        }
    }

    @objc private func closeSelfAction() { PinManager.shared.close(self) }
    @objc private func closeOthersAction() { PinManager.shared.closeOthers(keeping: self) }
    @objc private func closeAllAction() { PinManager.shared.closeAll() }
    @objc private func restoreAction() { _ = PinManager.shared.restoreLast() }

    // MARK: - 缩放 / 透明度

    func applyScale(_ newScale: CGFloat) {
        let clamped = min(PinGeometry.maxScale, max(PinGeometry.minScale, newScale))
        // 文字钉图改字号重排，不拉伸窗口
        if let textView {
            scale = clamped
            textView.setDisplayScale(clamped)
            return
        }
        // 表格钉图同样是结构化内容：字号跟着缩放，窗口按比例长，文字始终是文字
        if tableView != nil {
            guard let currentFrame = contentView?.window?.frame else { return }
            let anchorX = currentFrame.minX
            let anchorY = currentFrame.maxY
            let size = CGSize(width: baseSize.width * clamped, height: baseSize.height * clamped)
            scale = clamped
            setFrame(CGRect(x: anchorX, y: anchorY - size.height, width: size.width, height: size.height),
                     display: true)
            tableView?.setDisplayScale(clamped)
            return
        }
        guard let currentFrame = contentView?.window?.frame else { return }
        let anchorX = currentFrame.minX
        let anchorY = currentFrame.maxY
        let size = CGSize(width: baseSize.width * clamped, height: baseSize.height * clamped)
        scale = clamped
        setFrame(CGRect(x: anchorX, y: anchorY - size.height, width: size.width, height: size.height),
                 display: true)
        imageView?.needsDisplay = true
    }

    /// 表格钉图里改过单元格：结构化数据同步回内容，复制/再贴都用改后的
    func tableDidChange(_ grid: TableGrid) {
        if case .table = content {
            content = .table(grid)
        }
    }

    func applyOpacity(_ value: CGFloat) {
        imageOpacity = min(1, max(0.2, value))
        alphaValue = imageOpacity
    }
}

/// 钉图内容视图：画图、拖动、滚轮缩放、⌥+滚轮调透明度、右键菜单。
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
        // 锁定的钉图只抬起、不响应拖动和双击关闭
        guard !pin.isLocked else { return }
        // 双击关闭（Snipaste 同款手势）
        if event.clickCount == 2 {
            PinManager.shared.close(pin)
            return
        }
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !pin.isLocked else { return }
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
        menu.addItem(withTitle: "复制图片", action: #selector(copyPin), keyEquivalent: "").target = self
        menu.addItem(.separator())
        pin.appendPinMenuItems(to: menu)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copyPin() { PinManager.shared.copyImage(of: pin) }
}


/// 文件钉图（预留）：只显示图标与文件名，不把文件内容画出来。
final class PinFileView: NSView {

    private unowned let pin: PinWindow
    private let url: URL

    init(frame: CGRect, window: PinWindow, url: URL) {
        self.pin = window
        self.url = url
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        let name = url.lastPathComponent as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor
        ]
        let size = name.size(withAttributes: attrs)
        name.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
                  withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        pin.orderFrontRegardless()
        pin.makeKey()
        guard !pin.isLocked else { return }
        if event.clickCount == 2 {
            PinManager.shared.close(pin)
            return
        }
        pin.performDrag(with: event)
    }
}
