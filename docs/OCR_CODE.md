# looklook OCR 代码全貌

生成时间：2026-12-04。包含 OCR 目录全部实现、CaptureSession 中的集成片段、SelectionOverlayView 的两个挂载方法。

完整文件请直接看仓库对应路径；本文档是便于通读的合并版，片段均标注了来源文件与所在小节。

## OCR/OCRProvider.swift — 数据模型 + 引擎协议

`looklook/OCR/OCRProvider.swift`（56 行）

```swift
import CoreGraphics
import Foundation

/// 一行识别结果。坐标沿用 Vision 的归一化约定：原点左下、y 向上。
struct OCRLine: Codable, Equatable {
    let text: String
    let confidence: Float
    /// 整行框（Vision 归一化坐标，原点左下、y 向上）
    let boundingBox: CGRect
    /// 逐字框，与 `text` 的字符一一对应；引擎拿不到时为空数组（此时只允许按行选择，绝不按比例假造）
    let charBoxes: [CGRect]

    init(text: String, confidence: Float, boundingBox: CGRect, charBoxes: [CGRect] = []) {
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.charBoxes = charBoxes
    }
}

/// 一次识别的完整结果。`text` 是按阅读顺序拼好的全文，`lines` 保留逐行位置。
struct OCRResult: Codable, Equatable {
    let text: String
    let lines: [OCRLine]
    let languages: [String]
    let duration: TimeInterval
    let imageSize: CGSize

    var isEmpty: Bool { lines.isEmpty }
}

/// 识别参数。`minimumTextHeight` 是**相对图像高度的比例**（0…1），不是点数——
/// 基线里记过一次把 8 当点数传进去、结果一行都识别不出来的坑。
struct OCROptions {
    var languages: [String] = ["zh-Hans", "zh-Hant", "en-US"]
    var accurate: Bool = true
    /// 0 表示不设，交给 Vision 默认策略
    var minimumTextHeight: CGFloat = 0
}

enum OCRError: LocalizedError {
    case noText
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noText: return "这块区域里没有识别到文字。"
        case let .failed(reason): return "文字识别失败：\(reason)"
        }
    }
}

/// OCR 能力入口。第一版只有 Vision 离线实现；之后要换引擎（或加云端）只换这一层。
protocol OCRProvider {
    func recognize(image: CGImage, options: OCROptions) async throws -> OCRResult
}
```

## OCR/VisionOCRProvider.swift — Apple Vision 离线实现（含逐字框）

`looklook/OCR/VisionOCRProvider.swift`（79 行）

```swift
import CoreGraphics
import Foundation
import Vision

/// Apple Vision 离线识别。全程不出本机，不需要网络。
final class VisionOCRProvider: OCRProvider {

    func recognize(image: CGImage, options: OCROptions) async throws -> OCRResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<OCRResult, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try Self.recognizeSync(image: image, options: options))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 逐字框：Vision 支持对任意字符区间返回包围盒，这是精确选字的基础。
    /// 任何一个字拿不到框就整体返回空，调用方退化成按行选择——不用按比例插值假装精确。
    static func characterBoxes(of candidate: VNRecognizedText) -> [CGRect] {
        var boxes: [CGRect] = []
        var index = candidate.string.startIndex
        while index < candidate.string.endIndex {
            let next = candidate.string.index(after: index)
            guard let observation = try? candidate.boundingBox(for: index..<next) else {
                return []
            }
            boxes.append(observation.boundingBox)
            index = next
        }
        return boxes.count == candidate.string.count ? boxes : []
    }

    private static func recognizeSync(image: CGImage, options: OCROptions) throws -> OCRResult {
        let started = Date()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = options.accurate ? .accurate : .fast
        request.recognitionLanguages = options.languages
        request.usesLanguageCorrection = true
        if options.minimumTextHeight > 0 {
            // 比例值，不是点数
            request.minimumTextHeight = Float(options.minimumTextHeight)
        }

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw OCRError.failed(error.localizedDescription)
        }

        let observations = request.results ?? []
        guard !observations.isEmpty else { throw OCRError.noText }

        var lines: [OCRLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return OCRLine(text: candidate.string,
                           confidence: candidate.confidence,
                           boundingBox: observation.boundingBox,
                           charBoxes: Self.characterBoxes(of: candidate))
        }
        // Vision 的 y 轴向上：先按上边（maxY）降序，同一行内再按 x 升序
        lines.sort { lhs, rhs in
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.01 {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        let text = lines.map(\.text).joined(separator: "\n")
        return OCRResult(text: text,
                         lines: lines,
                         languages: options.languages,
                         duration: Date().timeIntervalSince(started),
                         imageSize: CGSize(width: image.width, height: image.height))
    }
}
```

## OCR/OCRSelectionModel.swift — 逐字命中/选区/文本提取

`looklook/OCR/OCRSelectionModel.swift`（139 行）

```swift
import CoreGraphics
import Foundation

/// 图片选字的几何与文本模型：把 OCR 的归一化行/字框变成“可以按字符命中和取文本”的结构。
///
/// 全部计算都在归一化图像坐标（原点左下、y 向上，和 Vision 一致）里做，
/// 只有绘制时才由视图换算成 AppKit 坐标——两边各转一次比中途混用两套坐标安全。
struct OCRSelectionModel {

    struct Char: Equatable {
        let character: Character
        /// 归一化图像坐标；换行符是零尺寸，只占文本位置、不参与命中
        let rect: CGRect
        let lineIndex: Int
    }

    let chars: [Char]
    let lineBoxes: [CGRect]
    /// 整段文字（含行间换行符）
    let text: String

    init(result: OCRResult) {
        var chars: [Char] = []
        var boxes: [CGRect] = []
        for (lineIndex, line) in result.lines.enumerated() {
            boxes.append(line.boundingBox)
            let characters = Array(line.text)
            if line.charBoxes.count == characters.count {
                for (offset, character) in characters.enumerated() {
                    chars.append(Char(character: character, rect: line.charBoxes[offset], lineIndex: lineIndex))
                }
            } else {
                // 引擎没给逐字框：整行当一个可选单元。宁可粗，也不按比例假造字框。
                chars.append(Char(character: "\u{0}", rect: line.boundingBox, lineIndex: lineIndex))
            }
            if lineIndex < result.lines.count - 1 {
                // 换行：贴在行框右下角，零尺寸
                let rect = CGRect(x: line.boundingBox.maxX, y: line.boundingBox.minY, width: 0, height: 0)
                chars.append(Char(character: "\n", rect: rect, lineIndex: lineIndex))
            }
        }
        // 整行单元（占位符）在拼全文时替换成行原文
        var text = ""
        for item in chars {
            if item.character == "\u{0}" {
                if result.lines.indices.contains(item.lineIndex) {
                    text += result.lines[item.lineIndex].text
                }
            } else {
                text.append(item.character)
            }
        }
        self.chars = chars
        self.lineBoxes = boxes
        self.lineTexts = result.lines.map(\.text)
        self.text = text
    }

    private let lineTexts: [String]

    // MARK: - 命中

    /// 点（归一化）落在哪个字符上；落在行间空白但纵向属于某行时，取该行最近的字符
    func characterIndex(at point: CGPoint, tolerance: CGFloat = 0.004) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, item) in chars.enumerated() where item.rect.width > 0 && item.rect.height > 0 {
            let rect = item.rect.insetBy(dx: -tolerance, dy: -tolerance)
            if rect.contains(point) {
                let distance = abs(item.rect.midX - point.x)
                if best == nil || distance < best!.distance {
                    best = (index, distance)
                }
            }
        }
        if let best { return best.index }

        // 纵向命中行、横向在空白处：吸附到该行最近的字，拖选更顺
        var nearest: (index: Int, distance: CGFloat)?
        for (index, item) in chars.enumerated() where item.rect.width > 0 && item.rect.height > 0 {
            let verticalPadding = item.rect.height * 0.6
            guard point.y >= item.rect.minY - verticalPadding,
                  point.y <= item.rect.maxY + verticalPadding else { continue }
            let distance = abs(item.rect.midX - point.x)
            if nearest == nil || distance < nearest!.distance {
                nearest = (index, distance)
            }
        }
        return nearest?.index
    }

    // MARK: - 选区

    func selectedRange(anchor: Int, current: Int) -> ClosedRange<Int> {
        min(anchor, current)...max(anchor, current)
    }

    /// 选中内容；整行单元（占位符）会替换成行原文，跨行时保留换行
    func text(in range: ClosedRange<Int>) -> String {
        var output = ""
        for index in range where chars.indices.contains(index) {
            let item = chars[index]
            if item.character == "\u{0}" {
                if lineTexts.indices.contains(item.lineIndex) {
                    output += lineTexts[item.lineIndex]
                }
            } else {
                output.append(item.character)
            }
        }
        return output
    }

    /// 选区在每一行里的连续矩形（合并成一段，避免逐字描边闪烁）
    func rects(in range: ClosedRange<Int>) -> [CGRect] {
        var result: [CGRect] = []
        var currentLine: Int?
        var union: CGRect = .null
        for index in range where chars.indices.contains(index) {
            let item = chars[index]
            guard item.rect.width > 0, item.rect.height > 0 else { continue }
            if currentLine == item.lineIndex {
                union = union.union(item.rect)
            } else {
                if !union.isNull { result.append(union) }
                currentLine = item.lineIndex
                union = item.rect
            }
        }
        if !union.isNull { result.append(union) }
        return result
    }

    /// 命中的行框，用于悬停提示
    func lineBox(at index: Int) -> CGRect? {
        guard chars.indices.contains(index) else { return nil }
        let line = chars[index].lineIndex
        return lineBoxes.indices.contains(line) ? lineBoxes[line] : nil
    }
}
```

## OCR/OCROverlayView.swift — 原图选字层

`looklook/OCR/OCROverlayView.swift`（189 行）

```swift
import AppKit

/// 原截图上的文字选择层：铺在选区之上，负责命中、拖选、悬停反馈与选区绘制。
///
/// 它只认归一化坐标（Vision 那套，原点左下），换算到视图坐标只发生在绘制与命中两处，
/// 避免和截图会话的 quartz / appKit 两套全局坐标搅在一起。
final class OCROverlayView: NSView {

    let model: OCRSelectionModel

    /// 右键菜单与快捷键需要的动作，由 CaptureSession 注入
    var onCopySelection: (() -> Void)?
    var onCopyAll: (() -> Void)?
    var onPinText: (() -> Void)?
    var onToggleList: (() -> Void)?
    var onExit: (() -> Void)?

    private(set) var selectionRange: ClosedRange<Int>?
    private var anchorIndex: Int?
    private var hoverIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    init(frame: NSRect, model: OCRSelectionModel) {
        self.model = model
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .iBeam)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - 文本

    var selectedText: String {
        guard let selectionRange else { return "" }
        return model.text(in: selectionRange)
    }

    var allText: String { model.text }

    func selectAll() {
        guard let first = model.chars.indices.first, let last = model.chars.indices.last else { return }
        selectionRange = first...last
        needsDisplay = true
    }

    /// 供自检与单测直接设定选区（真实交互走鼠标）
    func select(range: ClosedRange<Int>) {
        selectionRange = range
        needsDisplay = true
    }

    func clearSelection() {
        selectionRange = nil
        anchorIndex = nil
        needsDisplay = true
    }

    // MARK: - 坐标

    // 视图是 y 向上（AppKit 默认），Vision 也是 y 向上，两边同向，直接线性映射即可。
    // 之前按 flipped 视图写成了 maxY - y，结果高亮整块掉到选区底部。
    private func normalized(_ point: CGPoint) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(x: (point.x - bounds.minX) / bounds.width,
                       y: (point.y - bounds.minY) / bounds.height)
    }

    private func viewRect(_ normalized: CGRect) -> CGRect {
        CGRect(x: bounds.minX + normalized.minX * bounds.width,
               y: bounds.minY + normalized.minY * bounds.height,
               width: normalized.width * bounds.width,
               height: normalized.height * bounds.height)
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        // 悬停：轻量反馈，只给一个字大小的淡蓝底，不描边不闪
        if let hoverIndex, model.chars.indices.contains(hoverIndex) {
            let char = model.chars[hoverIndex]
            if char.rect.width > 0 {
                Theme.selectionBlue.withAlphaComponent(0.14).setFill()
                viewRect(char.rect).fill()
            }
        }

        guard let selectionRange else { return }
        for rect in model.rects(in: selectionRange) {
            let local = viewRect(rect)
            Theme.selectionBlue.withAlphaComponent(0.32).setFill()
            local.fill()
            Theme.selectionBlue.withAlphaComponent(0.75).setStroke()
            let border = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            border.stroke()
        }
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = model.characterIndex(at: normalized(point)) else {
            clearSelection()
            return
        }
        anchorIndex = index
        selectionRange = index...index
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let anchor = anchorIndex else { return }
        guard let index = model.characterIndex(at: normalized(point)) else { return }
        selectionRange = model.selectedRange(anchor: anchor, current: index)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let range = selectionRange, range.lowerBound == range.upperBound else { return }
        // 单击选一个字：保留高亮，方便直接 ⌘C
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = model.characterIndex(at: normalized(point))
        if index != hoverIndex {
            hoverIndex = index
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoverIndex != nil {
            hoverIndex = nil
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "复制选中文字", action: #selector(copySelection), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = selectedText.isEmpty == false
        menu.addItem(copyItem)
        let allItem = NSMenuItem(title: "复制全部文字", action: #selector(copyAll), keyEquivalent: "")
        allItem.target = self
        menu.addItem(allItem)
        menu.addItem(.separator())
        let pinItem = NSMenuItem(title: "贴为文字", action: #selector(pinText), keyEquivalent: "")
        pinItem.target = self
        menu.addItem(pinItem)
        let listItem = NSMenuItem(title: "文字列表模式", action: #selector(toggleList), keyEquivalent: "")
        listItem.target = self
        menu.addItem(listItem)
        menu.addItem(.separator())
        let exitItem = NSMenuItem(title: "退出选字", action: #selector(exitMode), keyEquivalent: "")
        exitItem.target = self
        menu.addItem(exitItem)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copySelection() { onCopySelection?() }
    @objc private func copyAll() { onCopyAll?() }
    @objc private func pinText() { onPinText?() }
    @objc private func toggleList() { onToggleList?() }
    @objc private func exitMode() { onExit?() }
}
```

## OCR/OCRTextPanel.swift — 文字列表面板 / 状态提示 / 文字列表按钮

`looklook/OCR/OCRTextPanel.swift`（253 行）

```swift
import AppKit

/// 截图界面内的文字结果面板（不是独立结果窗口）。
///
/// 手册 §7 要求“可展开的文字结果面板”，所以它默认收起，只在用户点「文字列表」时出现，
/// 和截图覆盖层同属一次截图会话，Esc/换工具就一起退出。
final class OCRTextPanel: NSPanel {

    var onCopyAll: (() -> Void)?
    var onCopySelection: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onPinText: (() -> Void)?
    var onExportTXT: (() -> Void)?
    var onExportMarkdown: (() -> Void)?
    var onRetry: (() -> Void)?
    var onCollapse: (() -> Void)?

    private(set) var textView: NSTextView?
    private var headerLabel: NSTextField?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        buildContent()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func buildContent() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.97).cgColor
        root.layer?.cornerRadius = 10

        let header = NSTextField(labelWithString: "识别结果")
        header.font = .systemFont(ofSize: 12, weight: .medium)
        header.textColor = .secondaryLabelColor
        header.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let textView = OCRPanelTextView(frame: NSRect(x: 0, y: 0, width: 388, height: 200))
        textView.onEscape = { [weak self] in self?.orderOut(nil) }
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.spacing = 6
        rows.translatesAutoresizingMaskIntoConstraints = false

        let row1 = rowStack([makeButton("复制全文", #selector(copyAll)),
                             makeButton("复制选中", #selector(copySelection)),
                             makeButton("全选", #selector(selectAllAction)),
                             makeButton("贴为文字", #selector(pinText))])
        let row2 = rowStack([makeButton("导出 TXT", #selector(exportTXT)),
                             makeButton("导出 Markdown", #selector(exportMarkdown)),
                             makeButton("重新识别", #selector(retry))])
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row3 = rowStack([spacer, makeButton("收起", #selector(collapse))])
        rows.addArrangedSubview(row1)
        rows.addArrangedSubview(row2)
        rows.addArrangedSubview(row3)

        root.addSubview(header)
        root.addSubview(scroll)
        root.addSubview(rows)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: rows.topAnchor, constant: -8),

            rows.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            rows.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            rows.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10)
        ])

        contentView = root
        self.textView = textView
        self.headerLabel = header
    }

    private func rowStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        return stack
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    func configure(result: OCRResult) {
        textView?.string = result.text
        let ms = Int((result.duration * 1000).rounded())
        headerLabel?.stringValue = "识别结果 · \(result.lines.count) 行 · \(ms) ms"
    }

    // MARK: - 动作

    @objc private func copyAll() { onCopyAll?() }
    @objc private func copySelection() { onCopySelection?() }
    @objc private func selectAllAction() { onSelectAll?() }
    @objc private func pinText() { onPinText?() }
    @objc private func exportTXT() { onExportTXT?() }
    @objc private func exportMarkdown() { onExportMarkdown?() }
    @objc private func retry() { onRetry?() }
    @objc private func collapse() { onCollapse?() }
}

/// 轻量状态提示：识别中 / 没识别到文字。浮在选区角落，不遮挡内容、不抢焦点。
final class OCRStatusHUD: NSPanel {

    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 160, height: 28),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        container.layer?.cornerRadius = 8
        label.font = .systemFont(ofSize: 12)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10)
        ])
        contentView = container
    }

    func show(_ message: String, near point: CGPoint, autoHide: TimeInterval? = nil) {
        label.stringValue = message
        let width = max(96, ceil((message as NSString).size(withAttributes: [.font: label.font as Any]).width) + 24)
        setFrame(CGRect(x: point.x, y: point.y - 34, width: width, height: 28), display: true)
        orderFrontRegardless()
        if let autoHide {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideNow), object: nil)
            perform(#selector(hideNow), with: nil, afterDelay: autoHide)
        }
    }

    @objc func hideNow() {
        orderOut(nil)
    }
}

/// OCR 模式下的常驻小按钮：截图页面里唯一“看得见”的文字列表入口。
/// 不抢焦点、不挡内容，跟着选区走。
final class OCRListChip: NSPanel {

    var onToggle: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 96, height: 28),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true

        let button = NSButton(title: "文字列表", target: self, action: #selector(toggle))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11)
        button.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        contentView = container
    }

    @objc private func toggle() { onToggle?() }
}


/// 面板里的文本视图：Esc 收起面板（不退出整个选字模式，再按一次 Esc 才退出）
final class OCRPanelTextView: NSTextView {

    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
```

## OCR/OCRMetadataStore.swift — 结构化元数据 JSONL

`looklook/OCR/OCRMetadataStore.swift`（87 行）

```swift
import AppKit
import CryptoKit
import Foundation

/// OCR 结构化元数据落盘（手册 §7 第 10 条）：文本、逐行位置、语言、耗时、原图指纹。
///
/// 只写本机 `Application Support/looklook/ocr/`，不上传、不进日志（日志里连文本长度都不写全）。
struct OCRRecord: Codable {
    let id: String
    let createdAt: Date
    let imageFingerprint: String
    let pixelWidth: Int
    let pixelHeight: Int
    let pointWidth: Double
    let pointHeight: Double
    let languages: [String]
    let accurate: Bool
    let duration: TimeInterval
    let lineCount: Int
    let text: String
    let lines: [OCRLine]
}

final class OCRMetadataStore {

    static let shared = OCRMetadataStore()

    private let directory: URL
    private let queue = DispatchQueue(label: "com.looklook.ocr.metadata")

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        directory = base.appendingPathComponent("looklook/ocr", isDirectory: true)
    }

    /// 原图指纹：用像素数据算 SHA256，用来把识别结果和原图对上，不保存原图本身
    static func fingerprint(of image: CGImage) -> String {
        var data = Data()
        if let provider = image.dataProvider, let cfData = provider.data {
            data = cfData as Data
        }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    @discardableResult
    func record(_ result: OCRResult, image: CGImage, pointSize: CGSize, accurate: Bool) -> OCRRecord {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        let record = OCRRecord(id: UUID().uuidString,
                               createdAt: Date(),
                               imageFingerprint: Self.fingerprint(of: image),
                               pixelWidth: image.width,
                               pixelHeight: image.height,
                               pointWidth: Double(pointSize.width),
                               pointHeight: Double(pointSize.height),
                               languages: result.languages,
                               accurate: accurate,
                               duration: result.duration,
                               lineCount: result.lines.count,
                               text: result.text,
                               lines: result.lines)

        let url = directory.appendingPathComponent("records-\(formatter.string(from: record.createdAt)).jsonl")
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                var line = try encoder.encode(record)
                line.append(0x0A)
                if FileManager.default.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    try line.write(to: url)
                }
            } catch {
                Log.ocr.error("metadata write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        return record
    }
}
```

## CaptureSession 集成片段

`looklook/Capture/CaptureSession.swift`

### 状态字段

```swift
    private var ocrTask: Task<Void, Never>?
    private var ocrOverlay: OCROverlayView?
    private var ocrPanel: OCRTextPanel?
    private var ocrStatus: OCRStatusHUD?
    private var ocrResult: OCRResult?
    private var ocrChip: OCRListChip?
    var isOCRMode: Bool { ocrOverlay != nil }
```

### 工具动作先退出选字

```swift
    private func handle(action: ToolbarAction) {
        // 切工具/复制/保存之前先退出选字模式：像素和标注都不动，只是摘掉选择层
        if action != .ocr, ocrOverlay != nil {
            exitOCRMode()
        }
```

### OCR 主流程（识别 / 选择层 / 复制 / 贴图 / 面板 / 导出）

```swift
    // MARK: - OCR（原截图选字）

    /// 「文字识别」：识别当前选区（含标注），识别完**不关截图**，在选区上铺一层可选文字。
    private func runOCR() {
        guard ocrTask == nil else { return }
        guard let selection, let image = composeFinalImage() else {
            onError?("无法生成识别用图像，请重试。")
            return
        }
        exitOCRMode()

        let pointSize = selection.size
        let hud = statusHUD()
        let anchor = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
        hud.show("正在识别…", near: anchor)
        Log.ocr.info("ocr start: \(Int(pointSize.width))x\(Int(pointSize.height))")

        ocrTask = Task { [weak self] in
            do {
                let result = try await VisionOCRProvider().recognize(image: image, options: OCROptions())
                await MainActor.run {
                    guard let self else { return }
                    self.ocrTask = nil
                    guard !result.text.isEmpty else {
                        hud.show("没有识别到文字，可重试", near: anchor, autoHide: 2.4)
                        return
                    }
                    hud.hideNow()
                    OCRMetadataStore.shared.record(result, image: image, pointSize: pointSize, accurate: true)
                    self.presentOCR(result, image: image)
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

    private func statusHUD() -> OCRStatusHUD {
        if let ocrStatus { return ocrStatus }
        let hud = OCRStatusHUD()
        ocrStatus = hud
        return hud
    }

    /// 把识别结果铺成选择层；失败或空结果时不会走到这里
    private func presentOCR(_ result: OCRResult, image: CGImage) {
        guard let selection else { return }
        let model = OCRSelectionModel(result: result)
        ocrResult = result

        guard let target = overlayWindows.first(where: { geometry.quartzRect(fromAppKit: $0.frame).intersects(selection) })
                ?? overlayWindows.first,
              let view = target.contentView as? SelectionOverlayView else { return }

        let overlay = OCROverlayView(frame: .zero, model: model)
        overlay.onCopySelection = { [weak self] in self?.copyOCRSelection() }
        overlay.onCopyAll = { [weak self] in self?.copyAllOCRText() }
        overlay.onPinText = { [weak self] in self?.pinOCRText() }
        overlay.onToggleList = { [weak self] in self?.toggleOCRTextPanel() }
        overlay.onExit = { [weak self] in self?.exitOCRMode() }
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

        let hud = statusHUD()
        let hint = geometry.appKitPoint(fromQuartz: CGPoint(x: selection.minX, y: selection.maxY))
        hud.show("拖选文字，⌘C 复制", near: hint, autoHide: 2.2)
        Log.ocr.info("ocr overlay ready: chars=\(model.chars.count, privacy: .public) lines=\(result.lines.count, privacy: .public)")
    }

    private func makeOCRListChip() -> OCRListChip {
        let chip = OCRListChip()
        chip.onToggle = { [weak self] in self?.toggleOCRTextPanel() }
        return chip
    }

    /// Esc / 切工具 / 结束截图时摘掉选择层；原截图与标注原样保留
    func exitOCRMode() {
        if let overlay = ocrOverlay {
            (overlay.superview as? SelectionOverlayView)?.removeOCROverlay(overlay)
        }
        ocrOverlay = nil
        ocrResult = nil
        if let panel = ocrPanel {
            panel.orderOut(nil)
        }
        ocrChip?.orderOut(nil)
        ocrStatus?.hideNow()
        Log.ocr.info("ocr mode exited")
    }

    // MARK: - OCR 复制 / 贴图 / 面板

    private func copyOCRSelection() {
        guard let overlay = ocrOverlay else { return }
        let text = overlay.selectedText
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
        let text = overlay.allText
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
            text = overlay.selectedText
        } else if let panel = ocrPanel,
                  let selected = panel.textView?.selectedRange(), selected.length > 0,
                  let panelText = panel.textView?.string as NSString? {
            text = panelText.substring(with: selected)
        } else {
            text = ocrOverlay?.allText ?? ""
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
        panel.configure(result: result)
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
        panel.onCollapse = { [weak self] in self?.ocrPanel?.orderOut(nil) }
        return panel
    }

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
```

### 键盘优先（⌘C / ⌘A / Esc）

```swift
        // OCR 选字模式优先吃这三个键，退出后一切照旧
        if isOCRMode {
```

### finish() 清理

```swift
        exitOCRMode()
        ocrPanel?.orderOut(nil)
        ocrPanel?.close()
        ocrPanel = nil
        ocrChip?.orderOut(nil)
        ocrChip?.close()
        ocrChip = nil
        ocrStatus?.orderOut(nil)
        ocrStatus = nil
```

## SelectionOverlayView 挂载方法

`looklook/Capture/SelectionOverlayView.swift`

```swift
    // MARK: - OCR 文字选择层

    /// 把 OCR 选择层铺在选区上；坐标换算只在这里做一次，选择层自己只认归一化坐标
    func installOCROverlay(_ overlay: NSView, selection: CGRect) {
        overlay.frame = localRect(selection)
        addSubview(overlay)
        needsDisplay = true
    }

    func removeOCROverlay(_ overlay: NSView) {
        overlay.removeFromSuperview()
        needsDisplay = true
    }
```

## 自检与测试入口

- `looklook/App/OCRSelfTest.swift`：`--selftest-ocr`（固定样本识别）、`--selftest-ocr-ui`（选字层渲染到原图）
- `Tests/OCRTests.swift`：7 项识别测试
- `Tests/OCRSelectionTests.swift`：10 项选字测试
- `tools/make-ocr-fixtures.swift`：生成固定样本
