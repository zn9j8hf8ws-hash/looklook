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
    /// Esc 的本地监听：长截图期间没有任何窗口能成为 key（HUD/范围框都是 borderless 非激活面板），
    /// 键盘事件原本无处可去，按 Esc 等于石沉大海。用 local monitor 接住，不抢焦点、不影响滚轮进目标 App。
    private var escapeMonitor: Any?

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
            if session?.receivedScrollEvents == 0 {
                hud?.flash("没收到滚轮事件：请到「系统设置 › 隐私与安全性 › 输入监控」勾选 LookLook")
            } else {
                hud?.flash(session?.hasScrolled == true
                           ? "没接上：滚慢一点，别来回抖"
                           : "页面好像没在滚 —— 把指针放到选区里再滚")
            }
        }
        // 实时预览：贴在选区旁边，长图在这里一点点长出来
        let preview = ScrollCapturePreview()
        preview.place(beside: appKitRegion, visible: screen?.visibleFrame ?? appKitRegion)
        preview.orderFrontRegardless()
        self.preview = preview

        session.start()
        self.session = session
        installEscapeMonitor()
        Log.capture.info("scroll capture begin: \(Int(region.width))x\(Int(region.height))")
    }

    private func finish() {
        guard let session else { return }
        // 画布要留着：收尾条上的「调接缝」要用它实时重排
        let canvas = session.scrollCanvas
        let totalHeight = session.outputHeight
        let hadScroll = totalHeight > 0 && session.hasScrolled
        let scale = session.scale
        session.stop()
        self.session = nil
        removeEscapeMonitor()
        hud?.orderOut(nil)
        hud = nil
        viewport?.orderOut(nil)
        viewport = nil
        preview?.orderOut(nil)
        preview = nil

        guard totalHeight > 0 else {
            Self.presentAlert(title: "没有内容", message: "没识别到滚动，长截图没有生成。滚动页面后再试一次。")
            return
        }
        guard hadScroll else {
            Self.presentAlert(title: "只有一屏", message: "还没滚动就结束了。滚动页面后再点「完成」。")
            return
        }

        // 单张够长就先合成一张：可以调接缝、贴图、识别都拿整张
        if totalHeight <= Self.chunkHeight {
            guard let image = canvas.render(range: 0..<totalHeight), let url = Self.save(image: image) else {
                Self.presentAlert(title: "保存失败", message: "长图没能写出来，换个输出目录再试。")
                return
            }
            Self.copyToPasteboard(image)
            Log.capture.info("scroll capture saved: \(url.lastPathComponent, privacy: .public) \(image.width)x\(image.height) parts=1 copied=true")
            showExitPanel(image: image, url: url, parts: 1, canvas: canvas, scale: scale)
            return
        }

        // 超长：按段从条带直接渲染写盘，全程不合成整图，内存只占一段
        guard let urls = Self.saveChunks(canvas: canvas, totalHeight: totalHeight), let first = urls.first else { return }
        guard let head = canvas.render(range: 0..<min(Self.chunkHeight, totalHeight)) else { return }
        Self.copyToPasteboard(head)
        Log.capture.info("scroll capture saved: \(first.lastPathComponent, privacy: .public) \(head.width)x\(totalHeight) parts=\(urls.count, privacy: .public) copied=first")
        showExitPanel(image: head, url: first, parts: urls.count, canvas: canvas, scale: scale)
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
                   ? "超长已分 \(parts) 张（每张 ≤\(Self.chunkHeight) px）；剪贴板、贴图、识别都用第一张"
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
            // 收尾条是这轮的最后一个浮层，走了就把 Esc 还回去
            self?.removeEscapeMonitor()
        }
        panel.placeNearCursor()
        panel.orderFrontRegardless()
        exitPanel = panel
        // finish() 里已经摘过监听；收尾条不成 key（nonactivatingPanel），不重装就没人接 Esc
        installEscapeMonitor()
    }

    // MARK: - 接缝纠错

    private var seamEditor: LongShotSeamEditor?

    private func editSeams(canvas: ScrollCanvas, url: URL, panel: LongShotExitPanel?) {
        guard seamEditor == nil else { return }
        // 超长是分段存的，改一条接缝要把后面每张重写一遍，暂时不给
        guard canvas.height <= Self.chunkHeight else {
            Self.presentAlert(title: "这一段不支持调接缝",
                              message: "长图超过 \(Self.chunkHeight) px 已分 \(Self.chunkRanges(height: canvas.height).count) 张保存，接缝编辑只在单张内可用。")
            return
        }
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

    /// 新一次截图开始时收回上一轮还挂在屏上的收尾条：它的 Esc 监听会抢走这次按键
    func dismissExitPanel() {
        guard let panel = exitPanel else { return }
        exitPanel = nil
        panel.onClose?()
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

    private func installEscapeMonitor() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                guard event.keyCode == 53 else { return event }
                // 调接缝窗口在最上：Esc 只退它，长图已生成不动
                if let editor = self.seamEditor {
                    editor.escapeCancel()
                    return nil
                }
                // 收尾条还在屏上：Esc 只关那张条，不动已经写好的文件
                if let exitPanel = self.exitPanel {
                    exitPanel.onClose?()
                    return nil
                }
                guard self.session != nil else { return event }
                self.cancel()
                return nil
            }
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
            escapeMonitor = nil
        }
    }

    private func cancel() {
        removeEscapeMonitor()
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

    /// 从上往下切段：只算行区间，不生成图——超长时整图根本不存在
    static func chunkRanges(height: Int, limit: Int = chunkHeight) -> [Range<Int>] {
        guard height > 0 else { return [] }
        var result: [Range<Int>] = []
        var top = 0
        while top < height {
            let next = min(top + limit, height)
            result.append(top..<next)
            top = next
        }
        return result
    }

    /// 保存位置和命名沿用截图配置，格式固定 PNG（长图用 JPEG 会出明显色块）
    private static func outputDirectory() -> URL {
        let output = SettingsStore.shared.settings.output
        if let custom = output.quickSaveDirectory, !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    /// 按模板出一批不重名的文件名；`count > 1` 时带 `-1`、`-2` 后缀
    private static func destinationURLs(count: Int) -> [URL] {
        let output = SettingsStore.shared.settings.output
        let directory = outputDirectory()
        let base = NamingTemplate.render(template: output.namingTemplate,
                                         date: Date(), index: 1,
                                         appName: nil, windowTitle: nil)
        // 整批一起避让：第 1 张撞名时整批顺延，避免出现 `x-1` 和别的 `x-1-2` 混在一起
        var attempt = 0
        var urls: [URL] = []
        while true {
            attempt += 1
            let stem = count > 1 ? "\(base)-\(attempt)" : base
            urls = (0..<count).map { offset in
                let name = count > 1 ? "\(stem)-\(offset + 1)" : stem
                return directory.appendingPathComponent(name).appendingPathExtension("png")
            }
            if urls.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) || attempt >= 1000 { break }
        }
        return urls
    }

    private static func save(image: CGImage) -> URL? {
        guard let url = destinationURLs(count: 1).first else { return nil }
        do {
            try ImageEncoder.write(image, to: url, format: .png)
            return url
        } catch {
            presentAlert(title: "保存失败", message: error.localizedDescription)
            return nil
        }
    }

    /// 超长：逐段渲染、逐段写盘，写完一段释放一段
    private static func saveChunks(canvas: ScrollCanvas, totalHeight: Int) -> [URL]? {
        let ranges = chunkRanges(height: totalHeight)
        guard !ranges.isEmpty else { return nil }
        let urls = destinationURLs(count: ranges.count)
        var written: [URL] = []
        for (offset, range) in ranges.enumerated() {
            guard let piece = canvas.render(range: range) else {
                discardPartial(written, reason: "第 \(offset + 1) 段没能渲染出来")
                return nil
            }
            do {
                try ImageEncoder.write(piece, to: urls[offset], format: .png)
                written.append(urls[offset])
            } catch {
                discardPartial(written, reason: error.localizedDescription)
                return nil
            }
        }
        // 分段完了就不再需要条带（接缝编辑对分段不可用）
        canvas.discardSpills()
        return written
    }

    /// 分段写盘失败时不留半套文件：删掉本次已写的那几张，再弹一条说清楚。
    /// 不能把「只写了前两段」当成功返回，收尾条会显示「分了 3 张」骗人。
    private static func discardPartial(_ urls: [URL], reason: String) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
        let extra = urls.isEmpty ? "" : "，已删掉刚写好的 \(urls.count) 张"
        presentAlert(title: "保存失败", message: reason + extra + "。整张长图没有保存，可以重试。")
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
