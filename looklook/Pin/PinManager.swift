import AppKit
import ImageIO

/// 钉图管理：持有全部钉图窗口，提供统一入口（钉新图、隐藏/显示、关闭、穿透、复制）。
///
/// 穿透一旦开启，只能从菜单栏恢复——这是手册 §6 的硬要求，所以这里必须有
/// 不依赖点击钉图的恢复入口。
@MainActor
final class PinManager {

    static let shared = PinManager()

    private(set) var pins: [PinWindow] = []
    private(set) var isClickThrough = false
    private var cascadeIndex = 0

    /// 关掉的钉图留一份底：位置、大小、缩放、透明度、锁定状态都记着，能原样恢复
    struct ClosedPin {
        let content: PinContent
        let baseSize: CGSize
        let frame: CGRect
        let scale: CGFloat
        let opacity: CGFloat
        let locked: Bool
        let rotation: Int
        let flipH: Bool
        let flipV: Bool
    }
    private var closedStack: [ClosedPin] = []
    /// 最多记 10 张，再多就把最早的挤掉
    private let closedLimit = 10

    var count: Int { pins.count }
    var canRestore: Bool { !closedStack.isEmpty }

    // MARK: - 创建

    @discardableResult
    func pin(image: CGImage, pointSize: CGSize, at point: CGPoint? = nil) -> PinWindow? {
        guard pointSize.width > 1, pointSize.height > 1 else { return nil }
        if pins.isEmpty { cascadeIndex = 0 }   // 全部关掉后重新从零错开
        let screen = NSScreen.screens.first { $0.frame.contains(point ?? NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let base = CGPoint(x: (point ?? NSEvent.mouseLocation).x, y: (point ?? NSEvent.mouseLocation).y)
        let frame = CGRect(origin: .zero, size: pointSize)
        let origin = PinGeometry.cascaded(PinGeometry.origin(centeredAt: base, size: pointSize, in: visible),
                                          index: cascadeIndex,
                                          size: pointSize,
                                          in: visible)
        cascadeIndex += 1

        let window = PinWindow(content: .image(image),
                               baseSize: pointSize,
                               frame: CGRect(origin: origin, size: frame.size))
        window.ignoresMouseEvents = isClickThrough
        window.orderFrontRegardless()
        pins.append(window)
        Log.capture.info("pin created: \(Int(pointSize.width))x\(Int(pointSize.height)) total=\(self.pins.count)")
        return window
    }

    /// 贴一段文字（OCR 结果、剪贴板文字）：排版走 TextKit，不烧成位图
    @discardableResult
    func pin(text: String, style: AnnotationStyle, at point: CGPoint? = nil) -> PinWindow? {
        let content = TextLayoutEngine.measure(text: text, style: style, mode: .autoWidth)
        let width = min(ceil(content.width) + PinTextView.padding * 2, PinTextView.maxWidth + PinTextView.padding * 2)
        let height = min(ceil(content.height) + PinTextView.padding * 2, PinTextView.maxHeight)
        guard width > 1, height > 1 else { return nil }
        if pins.isEmpty { cascadeIndex = 0 }

        let screen = NSScreen.screens.first { $0.frame.contains(point ?? NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: width, height: height)
        let base = point ?? NSEvent.mouseLocation
        let origin = PinGeometry.cascaded(PinGeometry.origin(centeredAt: base, size: size, in: visible),
                                          index: cascadeIndex, size: size, in: visible)
        cascadeIndex += 1

        let window = PinWindow(content: .text(text, style),
                               baseSize: size,
                               frame: CGRect(origin: origin, size: size))
        window.ignoresMouseEvents = isClickThrough
        window.orderFrontRegardless()
        pins.append(window)
        Log.capture.info("text pin created: total=\(self.pins.count)")
        return window
    }

    /// 贴一张表格：按选区点尺寸落点，内容仍是二维数据
    @discardableResult
    func pin(table: TableGrid, pointSize: CGSize, at point: CGPoint? = nil) -> PinWindow? {
        guard pointSize.width > 20, pointSize.height > 20 else { return nil }
        if pins.isEmpty { cascadeIndex = 0 }
        let screen = NSScreen.screens.first { $0.frame.contains(point ?? NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let base = point ?? NSEvent.mouseLocation
        let origin = PinGeometry.cascaded(PinGeometry.origin(centeredAt: base, size: pointSize, in: visible),
                                         index: cascadeIndex,
                                         size: pointSize,
                                         in: visible)
        cascadeIndex += 1
        let window = PinWindow(content: .table(table),
                               baseSize: pointSize,
                               frame: CGRect(origin: origin, size: pointSize))
        window.ignoresMouseEvents = isClickThrough
        window.orderFrontRegardless()
        pins.append(window)
        Log.capture.info("table pin created: \(table.rowCount)x\(table.columnCount) total=\(self.pins.count)")
        return window
    }

    /// 贴本地图片文件（支持多选）：按像素尺寸换算成点，避免 Retina 下被放大成两倍
    @discardableResult
    func pinImageFiles(_ urls: [URL], at point: CGPoint? = nil) -> Int {
        var created = 0
        for url in urls {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let scale = Self.backingScale(at: point ?? NSEvent.mouseLocation)
            let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            if pin(image: image, pointSize: pointSize, at: point) != nil { created += 1 }
        }
        return created
    }

    /// 全部回到 100%：多张钉图各自缩过之后，一条命令恢复原始大小
    func resetAllScales() {
        for window in pins { window.applyScale(1) }
    }

    /// 钉剪贴板里的一段文字：排版走文字钉图，不烧成位图
    func pinClipboardText() -> Bool {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return pin(text: text, style: AnnotationStyle.default(for: .text)) != nil
    }

    func pinClipboardImage() -> Bool {
        guard let image = ClipboardService.readImage(), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return false
        }
        let scale = Self.backingScale(at: NSEvent.mouseLocation)
        let pointSize = CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
        pin(image: cg, pointSize: pointSize)
        return true
    }

    /// 钉图落点所在屏幕的倍率：多屏倍率不同时，不能一律按主屏算
    static func backingScale(at point: CGPoint) -> CGFloat {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        return screen?.backingScaleFactor ?? 2
    }

    // MARK: - 关闭 / 隐藏

    func close(_ window: PinWindow) {
        remember(window)
        window.orderOut(nil)
        pins.removeAll { $0 === window }
    }

    /// 关掉除这张以外的所有钉图
    func closeOthers(keeping window: PinWindow) {
        for other in pins where other !== window {
            remember(other)
            other.orderOut(nil)
        }
        pins = pins.filter { $0 === window }
    }

    /// 多张时先问一句：一次关光不容易后悔，单张不弹
    func closeAll(confirming: Bool = true) {
        guard !pins.isEmpty else { return }
        if confirming, pins.count > 1 {
            let alert = NSAlert()
            alert.messageText = "关闭全部 \(pins.count) 张钉图？"
            alert.informativeText = "关掉之后可以在右键菜单里用「恢复上一张钉图」（⌘Z）找回，最多保留 10 张。"
            alert.addButton(withTitle: "关闭全部")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for window in pins {
            remember(window)
            window.orderOut(nil)
        }
        pins.removeAll()
    }

    /// 重置用的硬清空：不记录、不询问，连恢复栈一起丢掉
    func resetAll() {
        for window in pins { window.orderOut(nil) }
        pins.removeAll()
        closedStack.removeAll()
    }

    private func remember(_ window: PinWindow) {
        closedStack.append(ClosedPin(content: window.content,
                                     baseSize: window.baseSize,
                                     frame: window.frame,
                                     scale: window.scale,
                                     opacity: window.imageOpacity,
                                     locked: window.isLocked,
                                     rotation: window.rotation,
                                     flipH: window.flipH,
                                     flipV: window.flipV))
        if closedStack.count > closedLimit { closedStack.removeFirst(closedStack.count - closedLimit) }
    }

    /// 恢复最近关掉的那张：内容、位置、大小、缩放、透明度、锁定状态全部还原
    @discardableResult
    func restoreLast() -> PinWindow? {
        guard let last = closedStack.popLast() else { return nil }
        let window = PinWindow(content: last.content, baseSize: last.baseSize, frame: last.frame)
        window.setLocked(last.locked)
        window.applyScale(last.scale)
        window.applyTransformState(rotation: last.rotation, flipH: last.flipH, flipV: last.flipV)
        window.applyOpacity(last.opacity)
        window.ignoresMouseEvents = isClickThrough
        window.orderFrontRegardless()
        pins.append(window)
        Log.capture.info("pin restored: total=\(self.pins.count)")
        return window
    }

    // MARK: - 穿透

    func toggleClickThrough() {
        isClickThrough.toggle()
        for window in pins { window.ignoresMouseEvents = isClickThrough }
    }

    // MARK: - 输出（复制 / 保存 / 另存 / 拖出）

    /// 默认保存目录：跟截图保存共用一套设置，没设就是桌面
    func defaultDirectory() -> URL {
        CaptureSession.saveDirectory(SettingsStore.shared.settings.output)
    }

    /// 内容是什么就复制什么：图片给位图，文字/表格给文字，文件给文件地址
    func copyContent(of window: PinWindow) {
        let pasteboard = NSPasteboard.general
        switch window.content {
        case let .image(image):
            try? ClipboardService.copyImage(image)
        case let .text(text, _):
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        case let .table(grid):
            pasteboard.clearContents()
            pasteboard.setString(grid.tsv(), forType: .string)
        case let .file(url):
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
        }
    }

    /// 保存：不弹框写进默认目录；`choosingDestination` 时走另存为面板
    @discardableResult
    func save(_ window: PinWindow, to directory: URL? = nil, choosingDestination: Bool = false) -> URL? {
        let batch = Self.suggestedBaseName()
        var url: URL
        if choosingDestination {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = batch + "." + Self.extensionFor(window)
            guard panel.runModal() == .OK, let picked = panel.url else { return nil }
            url = picked
        } else {
            let directory = directory ?? defaultDirectory()
            let ext = Self.extensionFor(window)
            var index = 1
            url = directory.appendingPathComponent("\(batch)-\(index)").appendingPathExtension(ext)
            while FileManager.default.fileExists(atPath: url.path) && index < 999 {
                index += 1
                url = directory.appendingPathComponent("\(batch)-\(index)").appendingPathExtension(ext)
            }
        }
        do {
            switch window.content {
            case let .image(image):
                try ImageEncoder.write(image, to: url, format: .png)
            case let .text(text, _):
                try text.write(to: url, atomically: true, encoding: .utf8)
            case let .table(grid):
                try grid.tsv().write(to: url, atomically: true, encoding: .utf8)
            case let .file(original):
                try FileManager.default.copyItem(at: original, to: url)
            }
            Log.capture.info("pin saved: \(url.lastPathComponent, privacy: .public)")
            return url
        } catch {
            Log.capture.info("pin save failed: \(error.localizedDescription, privacy: .public)")
            NSSound.beep()
            return nil
        }
    }

    /// 拖出用：把图片先落成临时 PNG，别的 App 拿到的就是真文件
    func temporaryFile(for window: PinWindow) -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LookLookPins", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.suggestedBaseName() + ".png")
        guard case let .image(image) = window.content else { return nil }
        return try? ImageEncoder.write(image, to: url, format: .png)
    }

    private static func extensionFor(_ window: PinWindow) -> String {
        switch window.content {
        case .image: return "png"
        case .text: return "txt"
        case .table: return "tsv"
        case let .file(url): return url.pathExtension.isEmpty ? "dat" : url.pathExtension
        }
    }

    private static func suggestedBaseName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "钉图 " + formatter.string(from: Date())
    }

    func copyImage(of window: PinWindow) {
        guard case let .image(image) = window.content else { return }
        try? ClipboardService.copyImage(image)
    }
}
