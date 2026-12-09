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

    var count: Int { pins.count }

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
        window.orderOut(nil)
        pins.removeAll { $0 === window }
    }

    func closeAll() {
        for window in pins { window.orderOut(nil) }
        pins.removeAll()
    }

    // MARK: - 穿透

    func toggleClickThrough() {
        isClickThrough.toggle()
        for window in pins { window.ignoresMouseEvents = isClickThrough }
    }

    func copyImage(of window: PinWindow) {
        guard case let .image(image) = window.content else { return }
        try? ClipboardService.copyImage(image)
    }
}
