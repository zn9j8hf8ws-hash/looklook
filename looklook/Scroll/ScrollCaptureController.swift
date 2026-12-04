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
        session.onProgress = { [weak hud] height in hud?.update(height: height) }
        session.onNotice = { [weak hud] message in hud?.show(text: message) }
        session.start()
        self.session = session
        Log.capture.info("scroll capture begin: \(Int(region.width))x\(Int(region.height))")
    }

    private func finish() {
        guard let session else { return }
        let hadScroll = session.outputHeight > 0 && session.hasScrolled
        session.stop()
        self.session = nil
        hud?.orderOut(nil)
        hud = nil
        viewport?.orderOut(nil)
        viewport = nil

        guard let image = session.compose() else {
            Self.presentAlert(title: "没有内容", message: "没识别到滚动，长截图没有生成。滚动页面后再试一次。")
            return
        }
        guard hadScroll else {
            Self.presentAlert(title: "只有一屏", message: "还没滚动就结束了。滚动页面后再点「完成」。")
            return
        }
        guard let url = Self.save(image: image) else { return }
        // 长图的常见用法是直接粘到聊天/文档里，落盘顺手也放一份到剪贴板
        Self.copyToPasteboard(image)
        Log.capture.info("scroll capture saved: \(url.lastPathComponent, privacy: .public) \(image.width)x\(image.height) copied=true")
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func cancel() {
        session?.stop()
        session = nil
        hud?.orderOut(nil)
        hud = nil
        viewport?.orderOut(nil)
        viewport = nil
        Log.capture.info("scroll capture cancelled")
    }

    // MARK: - 落盘

    /// 保存位置和命名沿用截图配置，格式固定 PNG（长图用 JPEG 会出明显色块）
    private static func save(image: CGImage) -> URL? {
        let output = SettingsStore.shared.settings.output
        let directory: URL
        if let custom = output.quickSaveDirectory, !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        }

        var index = 1
        var url = directory.appendingPathComponent("tmp")
        repeat {
            let name = NamingTemplate.render(template: output.namingTemplate,
                                             date: Date(), index: index,
                                             appName: nil, windowTitle: nil)
            url = directory.appendingPathComponent(name).appendingPathExtension("png")
            index += 1
        } while FileManager.default.fileExists(atPath: url.path) && index < 1000

        do {
            try ImageEncoder.write(image, to: url, format: .png)
            return url
        } catch {
            presentAlert(title: "保存失败", message: error.localizedDescription)
            return nil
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
