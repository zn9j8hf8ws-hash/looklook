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
    /// 90° 整数倍旋转，0…3；只有图片钉图支持，文字/表格转过来就没法看了
    private(set) var rotation = 0
    private(set) var flipH = false
    private(set) var flipV = false
    /// 原始内容尺寸（点）；替换内容后按新窗口尺寸重算
    private(set) var baseSize: CGSize

    /// 图片钉图才做旋转/翻转
    var supportsTransform: Bool { if case .image = content { return true }; return false }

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

        installContentView()
        contentView?.needsDisplay = true
    }

    /// 按当前内容重建内容视图，窗口尺寸不变——替换内容、初始化都走这里
    private func installContentView() {
        imageView = nil
        textView = nil
        tableView = nil
        let bounds = CGRect(origin: .zero, size: frame.size)
        switch content {
        case let .image(image):
            _ = image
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

    /// 换内容但保留这张钉图的位置和大小（替换图、替换文字都走它）
    func replaceContent(_ new: PinContent) {
        content = new
        // 新内容的“100%”就是当前窗口大小，缩放状态归零、旋转翻转复位
        baseSize = CGSize(width: frame.width / max(scale, 0.01), height: frame.height / max(scale, 0.01))
        rotation = 0
        flipH = false
        flipV = false
        installContentView()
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

    // MARK: - 旋转 / 翻转 / 重置

    /// 旋转 90° 只转图片、窗口跟着换宽高（中心不动），不把画面拉变形
    private var visualBaseSize: CGSize {
        rotation % 2 == 0 ? baseSize : CGSize(width: baseSize.height, height: baseSize.width)
    }

    func rotateQuarter() {
        guard supportsTransform else { return }
        rotation = (rotation + 1) % 4
        let current = frame
        let center = CGPoint(x: current.midX, y: current.midY)
        let base = visualBaseSize
        let size = CGSize(width: base.width * scale, height: base.height * scale)
        setFrame(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                        width: size.width, height: size.height), display: true)
        imageView?.needsDisplay = true
    }

    /// 恢复用：直接把旋转/翻转状态装回去，并按状态重排尺寸
    func applyTransformState(rotation turns: Int, flipH horizontal: Bool, flipV vertical: Bool) {
        guard supportsTransform else { return }
        rotation = ((turns % 4) + 4) % 4
        flipH = horizontal
        flipV = vertical
        let current = frame
        let center = CGPoint(x: current.midX, y: current.midY)
        let base = visualBaseSize
        let size = CGSize(width: base.width * scale, height: base.height * scale)
        setFrame(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                        width: size.width, height: size.height), display: true)
        imageView?.needsDisplay = true
    }

    func flip(horizontal: Bool) {
        guard supportsTransform else { return }
        if horizontal { flipH.toggle() } else { flipV.toggle() }
        imageView?.needsDisplay = true
    }

    /// 一条命令回到 100%、不旋转、不翻转
    func resetTransform() {
        guard supportsTransform else { return }
        rotation = 0
        flipH = false
        flipV = false
        let current = frame
        let center = CGPoint(x: current.midX, y: current.midY)
        let size = baseSize
        scale = 1
        setFrame(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                        width: size.width, height: size.height), display: true)
        imageView?.needsDisplay = true
    }

    @objc private func rotateAction() { rotateQuarter() }
    @objc private func flipHAction() { flip(horizontal: true) }
    @objc private func flipVAction() { flip(horizontal: false) }
    @objc private func resetTransformAction() { resetTransform() }

    /// 各内容视图的右键菜单共用这一段：输出、变换、锁定、关闭、恢复
    func appendPinMenuItems(to menu: NSMenu) {
        let copyTitle: String
        switch content {
        case .image: copyTitle = "复制图片"
        case .text, .table: copyTitle = "复制文字"
        case .file: copyTitle = "复制文件地址"
        }
        menu.addItem(withTitle: copyTitle, action: #selector(copyContentAction), keyEquivalent: "").target = self
        menu.addItem(withTitle: "保存到默认目录", action: #selector(saveAction), keyEquivalent: "").target = self
        menu.addItem(withTitle: "另存为…", action: #selector(saveAsAction), keyEquivalent: "").target = self
        let replaceRoot = NSMenuItem(title: "替换内容", action: nil, keyEquivalent: "")
        let replaceMenu = NSMenu()
        let clipboardImage = NSMenuItem(title: "用剪贴板图片", action: #selector(replaceWithClipboardImage), keyEquivalent: "")
        clipboardImage.target = self
        replaceMenu.addItem(clipboardImage)
        let clipboardText = NSMenuItem(title: "用剪贴板文字", action: #selector(replaceWithClipboardText), keyEquivalent: "")
        clipboardText.target = self
        replaceMenu.addItem(clipboardText)
        let fromFile = NSMenuItem(title: "从文件…", action: #selector(replaceFromFile), keyEquivalent: "")
        fromFile.target = self
        replaceMenu.addItem(fromFile)
        replaceRoot.submenu = replaceMenu
        menu.addItem(replaceRoot)
        menu.addItem(.separator())
        menu.addItem(withTitle: isLocked ? "解锁这张钉图" : "锁定这张钉图",
                     action: #selector(toggleLockAction), keyEquivalent: "").target = self
        menu.addItem(.separator())
        if supportsTransform {
            let rotate = NSMenuItem(title: "旋转 90°", action: #selector(rotateAction), keyEquivalent: "r")
            rotate.keyEquivalentModifierMask = .command
            rotate.target = self
            menu.addItem(rotate)
            menu.addItem(withTitle: "左右翻转", action: #selector(flipHAction), keyEquivalent: "").target = self
            menu.addItem(withTitle: "上下翻转", action: #selector(flipVAction), keyEquivalent: "").target = self
            menu.addItem(withTitle: "重置大小与方向", action: #selector(resetTransformAction), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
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

    @objc private func copyContentAction() { PinManager.shared.copyContent(of: self) }

    // MARK: - 替换内容

    @objc private func replaceWithClipboardImage() {
        guard let image = ClipboardService.readImage(),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            NSSound.beep()
            return
        }
        replaceContent(.image(cg))
    }

    @objc private func replaceWithClipboardText() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            NSSound.beep()
            return
        }
        replaceContent(.text(text, AnnotationStyle.default(for: .text)))
    }

    @objc private func replaceFromFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .bmp, .webP]
        guard panel.runModal() == .OK, let url = panel.url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            NSSound.beep()
            return
        }
        replaceContent(.image(image))
    }
    @objc private func saveAction() { PinManager.shared.save(self) }
    @objc private func saveAsAction() { PinManager.shared.save(self, choosingDestination: true) }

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
        let base = visualBaseSize
        let size = CGSize(width: base.width * clamped, height: base.height * clamped)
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
    /// ⌥ 拖动的起点：按住 ⌥ 拖是“把图拖到别的 App”，不按才是搬窗口
    private var optionDragOrigin: NSPoint?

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
        // 绕中心转 + 翻，再按“旋转后”的宽高画回去，90° 旋转不会把画面拉变形
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: .pi / 2 * CGFloat(pin.rotation))
        context.scaleBy(x: pin.flipH ? -1 : 1, y: pin.flipV ? -1 : 1)
        let size = pin.rotation % 2 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        context.draw(cgImage, in: CGRect(x: -size.width / 2, y: -size.height / 2,
                                         width: size.width, height: size.height))
        context.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        // 点中哪张就把哪张抬到最前，多张叠在一起时才切得动
        window?.orderFrontRegardless()
        // 抢键盘焦点，Esc 才能落到这张图上（面板不激活应用，只拿 key）
        window?.makeKey()
        // 锁定的钉图只抬起、不响应拖动和双击关闭
        guard !pin.isLocked else { return }
        if event.modifierFlags.contains(.option) {
            optionDragOrigin = event.locationInWindow
            return
        }
        // 双击关闭（Snipaste 同款手势）
        if event.clickCount == 2 {
            PinManager.shared.close(pin)
            return
        }
        window?.performDrag(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = optionDragOrigin else { return }
        let point = event.locationInWindow
        guard hypot(point.x - origin.x, point.y - origin.y) > 4,
              let url = PinManager.shared.temporaryFile(for: pin) else { return }
        optionDragOrigin = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        var preview: NSImage?
        if case let .image(cgImage) = pin.content {
            preview = NSImage(cgImage: cgImage, size: bounds.size)
        }
        item.setDraggingFrame(CGRect(x: origin.x - bounds.width / 2, y: origin.y - bounds.height / 2,
                                     width: bounds.width, height: bounds.height),
                              contents: preview)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        optionDragOrigin = nil
        super.mouseUp(with: event)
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


extension PinImageView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : .copy
    }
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
