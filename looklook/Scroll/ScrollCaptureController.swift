import AppKit

/// 长截图编排：选区 → 提示条 + 采集 → 点完成拼图 → 落盘 → Finder 选中。
///
/// 第一切片只做「手动向下滚、纵向拼接」。自动滚轮、固定栏、横向在后续增量。
@MainActor
final class ScrollCaptureController {

    static let shared = ScrollCaptureController()

    private var session: ScrollCaptureSession?
    private var hud: ScrollCaptureHUD?
    private var viewport: ScrollCaptureViewport?
    private var preview: ScrollCapturePreview?
    private var exitPanel: LongShotExitPanel?
    private var region: CGRect = .zero

    private init() {}

    var isRunning: Bool { session != nil }

    func begin(region: CGRect) {
        guard session == nil else { return }
        guard region.width >= 16, region.height >= 16 else {
            Self.presentAlert(title: "无法长截图", message: "选区太小，重新框一块更大的区域。")
            return
        }
        self.region = region

        let hud = ScrollCaptureHUD()
        hud.onFinish = { [weak self] in self?.finish() }
        hud.onCancel = { [weak self] in self?.cancel() }
        let geometry = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? region.maxY)
        let appKitRegion = geometry.appKitRect(fromQuartz: region)
        let screen = NSScreen.screens.first { $0.frame.intersects(appKitRegion) } ?? NSScreen.main
        hud.place(near: appKitRegion, visible: screen?.visibleFrame ?? appKitRegion)
        hud.show(text: "长截图 · 滚动页面，完成后保存并复制")
        hud.orderFrontRegardless()
        self.hud = hud

        // 范围框：让用户始终知道在截哪一块；鼠标事件穿透，滚轮照样进下面的应用
        let viewport = ScrollCaptureViewport(region: appKitRegion)
        viewport.orderFrontRegardless()
        self.viewport = viewport

        let session = ScrollCaptureSession(region: region)
        session.onProgress = { [weak self, weak hud, weak session] height in
            guard let session else { return }
            hud?.update(height: height, screens: CGFloat(height) / session.screenPixelHeight)
            self?.refreshPreview()
        }
        session.onNotice = { [weak hud] message in hud?.show(text: message) }
        session.onStall = { [weak hud, weak session] stalled in
            guard stalled else { return }
            hud?.flash(session?.hasScrolled == true
                       ? "没接上：滚慢一点，别来回抖"
                       : "页面好像没在滚 —— 把指针放到选区里再滚")
        }
        // 实时预览：贴在选区旁边，长图在这里一点点长出来
        let preview = ScrollCapturePreview()
        preview.place(beside: appKitRegion, visible: screen?.visibleFrame ?? appKitRegion)
        preview.orderFrontRegardless()
        self.preview = preview

        session.start()
        self.session = session
        Log.capture.info("scroll capture begin: \(Int(region.width))x\(Int(region.height))")
    }

    private func finish() {
        guard let session else { return }
        // 画布要留着：收尾条上的「调接缝」要用它实时重排
        let canvas = session.scrollCanvas
        let hadScroll = session.outputHeight > 0 && session.hasScrolled
        session.stop()
        self.session = nil
        hud?.orderOut(nil)
        hud = nil
        viewport?.orderOut(nil)
        viewport = nil
        preview?.orderOut(nil)
        preview = nil

        guard let image = session.compose() else {
            Self.presentAlert(title: "没有内容", message: "没识别到滚动，长截图没有生成。滚动页面后再试一次。")
            return
        }
        guard hadScroll else {
            Self.presentAlert(title: "只有一屏", message: "还没滚动就结束了。滚动页面后再点「完成」。")
            return
        }
        guard let urls = Self.save(image: image), let url = urls.first else { return }
        // 长图的常见用法是直接粘到聊天/文档里，落盘顺手也放一份到剪贴板（分段时给第一段）
        let pasted = urls.count == 1 ? image : (urls.count > 1 ? Self.firstChunk(of: image) : image)
        Self.copyToPasteboard(pasted)
        Log.capture.info("scroll capture saved: \(url.lastPathComponent, privacy: .public) \(image.width)x\(image.height) parts=\(urls.count, privacy: .public) copied=true")
        showExitPanel(image: image, url: url, parts: urls.count, canvas: canvas, scale: session.scale)
    }

    /// 预览每帧都重画太费：长图缩略按 300ms 节流
    private var previewRefresh: Date = .distantPast

    private func refreshPreview() {
        guard let session, let preview else { return }
        let now = Date()
        guard now.timeIntervalSince(previewRefresh) >= 0.3 else { return }
        previewRefresh = now
        preview.update(image: session.previewThumbnail(width: 96),
                       height: session.outputHeight,
                       screens: CGFloat(session.outputHeight) / session.screenPixelHeight)
    }

    // MARK: - 收尾条

    private func showExitPanel(image: CGImage, url: URL, parts: Int, canvas: ScrollCanvas, scale: CGFloat) {
        let panel = LongShotExitPanel(imageSize: CGSize(width: image.width, height: image.height))
        panel.show(detail: parts > 1
                   ? "超长已分 \(parts) 张（每张 ≤\(Self.chunkHeight) px）；剪贴板里是第一张"
                   : "接下来：贴图 / 识别文字，或直接粘贴（已在剪贴板）")
        panel.onAdjust = { [weak self, weak panel] in
            self?.editSeams(canvas: canvas, url: url, panel: panel)
        }
        panel.onPin = { [weak self] in
            self?.pin(image: image, scale: scale)
        }
        panel.onOCR = { [weak self, weak panel] in
            guard let self, let panel else { return }
            panel.setOCRBusy(true, message: "识别中…（长图会分块识别）")
            Task { @MainActor in
                let text = await LongShotOCR.recognize(image: image)
                let lines = text.split(separator: "\n").count
                if text.isEmpty {
                    panel.setOCRBusy(false, message: "没有识别到文字")
                    return
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                panel.setOCRBusy(false, message: "已复制 \(lines) 行文字（\(text.count) 字）")
                Log.capture.info("scroll OCR copied: lines=\(lines, privacy: .public)")
            }
        }
        panel.onReveal = {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        panel.onClose = { [weak self, weak panel] in
            panel?.orderOut(nil)
            self?.exitPanel = nil
        }
        panel.placeNearCursor()
        panel.orderFrontRegardless()
        exitPanel = panel
    }

    // MARK: - 接缝纠错

    private var seamEditor: LongShotSeamEditor?

    private func editSeams(canvas: ScrollCanvas, url: URL, panel: LongShotExitPanel?) {
        guard seamEditor == nil else { return }
        let editor = LongShotSeamEditor(canvas: canvas) { [weak self, weak panel] image in
            guard let self else { return }
            self.seamEditor = nil
            guard let image else { return }
            guard Self.overwrite(image: image, to: url) else { return }
            Self.copyToPasteboard(image)
            panel?.updateTitle("长截图 \(image.width)×\(image.height) · 已保存并复制（接缝已调）")
            Log.capture.info("scroll seam adjusted: \(image.width)x\(image.height)")
        }
        editor.center()
        editor.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        seamEditor = editor
    }

    /// 贴图：按「不超过 0.9 屏高」等比缩小成点尺寸再贴，否则几千像素高的图会被屏幕夹成负坐标
    private func pin(image: CGImage, scale: CGFloat) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let pointSize = LongShotPinFit.pointSize(pixelSize: CGSize(width: image.width, height: image.height),
                                                scale: scale,
                                                visible: visible.size)
        guard pointSize.width > 1, pointSize.height > 1 else { return }
        PinManager.shared.pin(image: image, pointSize: pointSize)
        Log.capture.info("scroll pin: \(Int(pointSize.width))x\(Int(pointSize.height))")
        exitPanel?.onClose?()
    }

    private func cancel() {
        session?.stop()
        session = nil
        hud?.orderOut(nil)
        hud = nil
        viewport?.orderOut(nil)
        viewport = nil
        preview?.orderOut(nil)
        preview = nil
        Log.capture.info("scroll capture cancelled")
    }

    // MARK: - 落盘

    /// 单张最大高度：再长就分段写，避免一张几十兆的 PNG 打不开、发不出去
    static let chunkHeight = 20000

    /// 从上往下切成若干段（每段 ≤ chunkHeight）；只有一段时原样返回
    static func chunks(of image: CGImage, limit: Int = chunkHeight) -> [CGImage] {
        guard image.height > limit else { return [image] }
        var result: [CGImage] = []
        var top = 0
        while top < image.height {
            let height = min(limit, image.height - top)
            if let piece = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) {
                result.append(piece)
            }
            top += height
        }
        return result
    }

    private static func firstChunk(of image: CGImage) -> CGImage {
        chunks(of: image).first ?? image
    }

    /// 保存位置和命名沿用截图配置，格式固定 PNG（长图用 JPEG 会出明显色块）
    private static func save(image: CGImage) -> [URL]? {
        let output = SettingsStore.shared.settings.output
        let directory: URL
        if let custom = output.quickSaveDirectory, !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        }

        let pieces = chunks(of: image)
        var urls: [URL] = []
        for (offset, piece) in pieces.enumerated() {
            var index = 1
            var url = directory.appendingPathComponent("tmp")
            repeat {
                let base = NamingTemplate.render(template: output.namingTemplate,
                                                 date: Date(), index: index,
                                                 appName: nil, windowTitle: nil)
                let name = pieces.count > 1 ? "\(base)-\(offset + 1)" : base
                url = directory.appendingPathComponent(name).appendingPathExtension("png")
                index += 1
            } while FileManager.default.fileExists(atPath: url.path) && index < 1000

            do {
                try ImageEncoder.write(piece, to: url, format: .png)
                urls.append(url)
            } catch {
                presentAlert(title: "保存失败", message: error.localizedDescription)
                return urls.isEmpty ? nil : urls
            }
        }
        return urls.isEmpty ? nil : urls
    }

    /// 调完接缝后覆盖同一张文件，不另生成新图（避免桌面上出现两张几乎一样的长图）
    private static func overwrite(image: CGImage, to url: URL) -> Bool {
        do {
            try ImageEncoder.write(image, to: url, format: .png)
            return true
        } catch {
            presentAlert(title: "保存失败", message: error.localizedDescription)
            return false
        }
    }

    private static func copyToPasteboard(_ image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let data = try? ImageEncoder.encode(image, as: .png) {
            pasteboard.setData(data, forType: .png)
        }
        pasteboard.setData(NSImage(cgImage: image, size: .zero).tiffRepresentation, forType: .tiff)
    }

    private static func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
