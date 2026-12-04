# looklook OCR 代码全貌

生成时间：2026-12-04（预识别 + 文本重排版本）。包含 OCR 目录全部实现与 CaptureSession 的集成片段。
`OCRMetadataStore.swift` 已按 D-052 删除，不再有任何落盘记录。

## looklook/OCR/OCRProvider.swift（56 行）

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

## looklook/OCR/VisionOCRProvider.swift（86 行）

```swift
import CoreGraphics
import Foundation
import Vision

/// Apple Vision 离线识别。全程不出本机，不需要网络。
final class VisionOCRProvider: OCRProvider {

    private let qos: DispatchQoS.QoSClass

    /// 预识别用 `.utility`：宁可慢一点，也不跟画标注抢 CPU
    init(qos: DispatchQoS.QoSClass = .userInitiated) {
        self.qos = qos
    }

    func recognize(image: CGImage, options: OCROptions) async throws -> OCRResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<OCRResult, Error>) in
            DispatchQueue.global(qos: self.qos).async {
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

## looklook/OCR/OCRSelectionModel.swift（275 行）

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

    /// 复制用文本：把被容器宽度折出来的软换行拼回段落。
    ///
    /// 只有同时满足这三条，行尾的换行才算软换行、才拼起来：
    /// 1. 下一行紧邻，且选区当前行选到了行尾、下一行从行首开始；
    /// 2. 两行间距不超过行高 0.8 倍（段落之间会更大）；
    /// 3. 当前行右边缘贴着整块文字的右边缘（说明它顶到了容器宽度，是被折行的）。
    /// 中文之间直接相接，拉丁字符之间补一个空格；真正的段落换行原样保留。
    func reflowedText(in range: ClosedRange<Int>) -> String {
        let segments = lineSegments(in: range)
        guard let first = segments.first else { return "" }
        guard segments.count > 1 else { return first.text }
        let blockRight = lineBoxes.map(\.maxX).max() ?? 0

        var output = first.text
        for index in 1..<segments.count {
            let previous = segments[index - 1]
            let current = segments[index]
            let joined: Bool
            if let previousBox = box(ofLine: previous.line),
               let currentBox = box(ofLine: current.line) {
                joined = isSoftWrap(previous: previous, previousBox: previousBox,
                                    current: current, currentBox: currentBox,
                                    blockRight: blockRight)
            } else {
                joined = false
            }
            if joined {
                if joinedNeedsSpace(previous.text, current.text) {
                    output += " "
                }
            } else {
                output += "\n"
            }
            output += current.text
        }
        return output
    }

    private struct LineSegment {
        let line: Int
        let start: Int
        let end: Int
        let text: String
    }

    /// 把字符区间切成“每一行选了哪一段”
    private func lineSegments(in range: ClosedRange<Int>) -> [LineSegment] {
        var segments: [LineSegment] = []
        var current: (line: Int, start: Int, end: Int, text: String)?
        // 每个字符在它自己那一行里的偏移：选区可能从行中开始，偏移不能按“已遍历字符数”算
        var lineOffsets: [Int: Int] = [:]
        var charOffsets = [Int](repeating: 0, count: chars.count)
        for (index, item) in chars.enumerated() {
            let offset = lineOffsets[item.lineIndex] ?? 0
            charOffsets[index] = offset
            if item.character != "\n" {
                lineOffsets[item.lineIndex] = item.character == "\u{0}"
                    ? (lineTexts.indices.contains(item.lineIndex) ? lineTexts[item.lineIndex].count : offset + 1)
                    : offset + 1
            }
        }

        func close() {
            if let item = current { segments.append(LineSegment(line: item.line, start: item.start, end: item.end, text: item.text)) }
            current = nil
        }

        for index in range where chars.indices.contains(index) {
            let item = chars[index]
            if item.character == "\n" {
                close()
                continue
            }
            let offset = charOffsets[index]
            if item.character == "\u{0}" {
                // 无逐字框的整行单元：整行原文，偏移按整行算
                let length = lineTexts.indices.contains(item.lineIndex) ? lineTexts[item.lineIndex].count : 0
                if var open = current, open.line == item.lineIndex {
                    open.end = max(open.end, length)
                    current = open
                } else {
                    close()
                    current = (item.lineIndex, 0, length, lineTexts.indices.contains(item.lineIndex) ? lineTexts[item.lineIndex] : "")
                }

            } else {
                if var open = current, open.line == item.lineIndex {
                    open.text.append(item.character)
                    open.end = offset + 1
                    current = open
                } else {
                    close()
                    current = (item.lineIndex, offset, offset + 1, String(item.character))
                }

            }
        }
        close()
        return segments
    }

    private func box(ofLine line: Int) -> CGRect? {
        lineBoxes.indices.contains(line) ? lineBoxes[line] : nil
    }

    private func isSoftWrap(previous: LineSegment, previousBox: CGRect,
                            current: LineSegment, currentBox: CGRect,
                            blockRight: CGFloat) -> Bool {
        guard current.line == previous.line + 1 else { return false }
        guard lineTexts.indices.contains(previous.line) else { return false }
        guard previous.end >= lineTexts[previous.line].count else { return false }
        guard current.start == 0 else { return false }
        let height = max(previousBox.height, 0.0001)
        guard previousBox.minY - currentBox.maxY <= height * 0.8 else { return false }
        return previousBox.maxX >= blockRight - height * 0.9
    }

    /// 中文/中文标点相接不留空格；两侧都是拉丁字符时留一个空格
    private func joinedNeedsSpace(_ previous: String, _ current: String) -> Bool {
        guard let tail = previous.last, let head = current.first else { return false }
        if isCJK(tail) || isCJK(head) { return false }
        if previous.hasSuffix(" ") || current.hasPrefix(" ") { return false }
        return true
    }

    private func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        switch scalar.value {
        case 0x2E80...0x2EFF, 0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF,
             0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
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

## looklook/OCR/OCROverlayView.swift（200 行）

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

    /// 复制用：把容器折行的软换行拼回段落（中文不加空格，英文补空格）
    var selectedTextReflowed: String {
        guard let selectionRange else { return "" }
        return model.reflowedText(in: selectionRange)
    }

    var allTextReflowed: String {
        guard !model.chars.isEmpty else { return "" }
        return model.reflowedText(in: 0...(model.chars.count - 1))
    }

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

## looklook/OCR/OCRTextPanel.swift（253 行）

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

    func configure(result: OCRResult, text: String) {
        textView?.string = text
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

## CaptureSession 预识别片段（`looklook/Capture/CaptureSession.swift`）

```swift

    // MARK: 后台预识别（框完就悄悄算，点 OCR 直接用）
    private struct OCRJob {
        let token: Int
        let image: CGImage
        let rect: CGRect
        let pointSize: CGSize
    }
    private struct OCRPrefetched {
        let token: Int
        let rect: CGRect
        let pointSize: CGSize
        let result: OCRResult
    }
    private var ocrPendingJob: OCRJob?
    private var ocrPrefetching = false
    private var ocrPrefetchToken = 0
    private var ocrPrefetched: OCRPrefetched?
    var isOCRMode: Bool { ocrOverlay != nil }
    private var drawingObject: AnnotationObject?
    private var styles: [AnnotationTool: AnnotationStyle] = [:]
    private var lastPenPoint: CGPoint?

    private static let lastSelectionKey = "looklook.lastSelection"

    init(result: CaptureResult, settings: AppSettings) {
        self.result = result
        self.settings = settings
        self.document = AnnotationDocument(canvasSize: .zero)
        document.onChange = { [weak self] in self?.refresh() }
        for tool in AnnotationTool.allCases {
            styles[tool] = .default(for: tool)
        }
    }

    var geometry: ScreenGeometry { result.geometry }
    var dimEnabled: Bool { settings.capture.dimOutsideSelection }
    var dimOpacity: Double { settings.capture.dimOpacity }
    var showAnchors: Bool { settings.capture.showAnchors }
    var showSizeHint: Bool { settings.capture.showSizeHint }
    var canvasSize: CGSize { selection?.size ?? .zero }
    var isStylePanelVisible: Bool { stylePanel != nil }

    private var screenBounds: CGRect {
        result.displays.dropFirst().reduce(result.displays[0].quartzFrame) { $0.union($1.quartzFrame) }
    }

    // MARK: - 生命周期

    func start() {
        onRequestTextEditing = { [weak self] object in
            self?.beginTextEditing(object)
        }
        for display in result.displays {
            let appKitFrame = geometry.appKitRect(fromQuartz: display.quartzFrame)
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
            scheduleOCRPrefetch()
        } else {
            UserDefaults.standard.removeObject(forKey: Self.lastSelectionKey)
        }
        refresh()
    }

    func finish() {
        guard !didFinish else { return }
        didFinish = true
        exitOCRMode()
        ocrPanel?.orderOut(nil)
        ocrPanel?.close()
        ocrPanel = nil
        ocrChip?.orderOut(nil)
        ocrChip?.close()
        ocrChip = nil
        ocrStatus?.orderOut(nil)
        ocrStatus = nil
        hideStylePanel()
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

    // MARK: - 坐标

    func canvasPoint(fromQuartz point: CGPoint) -> CGPoint {
        guard let selection else { return .zero }
        return CGPoint(x: point.x - selection.minX, y: point.y - selection.minY)
    }

    func quartzPoint(fromCanvas point: CGPoint) -> CGPoint {
        guard let selection else { return .zero }
        return CGPoint(x: selection.minX + point.x, y: selection.minY + point.y)
    }

    private func clampToCanvas(_ rect: CGRect) -> CGRect {
        rect.intersection(CGRect(origin: .zero, size: canvasSize))
    }

    // MARK: - 鼠标

    func handleMouseDown(at point: CGPoint, clickCount: Int) {
        guard let selection else {
            mode = .creatingSelection(anchor: point)
            selection = nil
            refresh()
            return
        }

        let canvas = canvasPoint(fromQuartz: point)
        hoverWindow = nil

        // 删除按钮优先命中
        if isPointInDeleteButton(canvas) {
            document.removeSelected()
            hideStylePanel()
            refresh()
            return
        }

        // 旋转柄
        if isPointInRotateHandle(canvas), let selected = document.selectedObject {
            document.beginMutation()
            mode = .rotatingObject(original: selected)
            isDragging = true
            hideStylePanel()
            return
        }

        // 文字对象双击 → 编辑
        if clickCount >= 2,
           let object = document.object(at: canvas), object.tool == .text {
            document.select(object.id)
            onRequestTextEditing?(object)
            return
        }

        // 双击选区 = 完成截图（复制并关闭）。任何工具下都生效，但仍优先让文字对象进入编辑。
        if clickCount >= 2, selection.contains(point) {
            performCopy()
            return
        }

        // 文本工具：先抓已有文字的柄、再拖框，点空白才新建（用户 2026-12-04）
        if currentTool == .text {
            // 双击左右边中 = 恢复自动宽度（否则手动定宽后没法回到包里）
            if clickCount >= 2,
               let selected = document.selectedObject, selected.tool == .text,
               let anchor = objectAnchor(at: canvas, in: selected),
               anchor == .left || anchor == .right {
                var updated = selected
                document.beginMutation()
                updated.layoutMode = .autoWidth
                updated.rect.size = TextLayoutEngine.measure(text: updated.text ?? "",
                                                             style: updated.style,
                                                             mode: .autoWidth)
                document.update(updated)
                document.select(updated.id)
                refresh()
                return
            }
            if let selected = document.selectedObject, selected.tool == .text,
               let anchor = objectAnchor(at: canvas, in: selected) {
                document.beginMutation()
                mode = .resizingObject(anchor: anchor, original: selected)
                isDragging = true
                hideStylePanel()
                return
            }
            if let object = document.object(at: canvas), object.tool == .text {
                document.beginMutation()
                document.select(object.id)
                mode = .movingObject(origin: canvas, original: object)
                isDragging = true
                showStylePanel()
                return
            }
            beginDrawing(at: canvas)
            return
        }

        // 绘制工具
        if currentTool != .select {
            beginDrawing(at: canvas)
            return
        }

        // 选择工具：对象锚点 → 对象 → 选区锚点 → 选区内 → 新建选区
        if let selected = document.selectedObject,
           let anchor = objectAnchor(at: canvas, in: selected) {
            document.beginMutation()
            mode = .resizingObject(anchor: anchor, original: selected)
            isDragging = true
            hideStylePanel()
            return
        }
        if let object = document.object(at: canvas) {
            document.beginMutation()
            document.select(object.id)
            mode = .movingObject(origin: canvas, original: object)
            isDragging = true
            if object.tool == .text {
                showStylePanel()
            } else {
                hideStylePanel()
            }
            return
        }
        document.select(nil)

        if let anchor = SelectionMath.anchor(at: point, in: selection, tolerance: 5) {
            mode = .resizingSelection(anchor: anchor, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }
        if selection.contains(point) {
            mode = .movingSelection(origin: point, original: selection)
            isDragging = true
            hideToolbar()
            hideStylePanel()
            return
        }

        mode = .creatingSelection(anchor: point)
        isDragging = false
        self.selection = nil
        hoverWindow = nil
        hideToolbar()
        hideStylePanel()
        refresh()
    }

    func handleMouseDragged(to point: CGPoint) {
        isDragging = true
        switch mode {
        case .creatingSelection(let anchor):
            selection = SelectionMath.clamped(SelectionMath.normalized(from: anchor, to: point), to: screenBounds)

        case .resizingSelection(let anchor, let original):
            let resized = SelectionMath.resized(original, anchor: anchor, to: point, bounds: screenBounds)
            selection = SelectionMath.clamped(resized, to: screenBounds)

        case .movingSelection(let origin, let original):
            let moved = original.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
            selection = SelectionMath.nudged(moved, dx: 0, dy: 0, bounds: screenBounds)

        case .drawing(let anchor):
            updateDrawing(from: anchor, to: canvasPoint(fromQuartz: point))

        case .movingObject(let origin, let original):
            let canvas = canvasPoint(fromQuartz: point)
            var moved = original
            let dx = canvas.x - origin.x
            let dy = canvas.y - origin.y
            moved.rect = original.rect.offsetBy(dx: dx, dy: dy)
            moved.points = original.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            document.update(moved)

        case .rotatingObject(let original):
            let canvas = canvasPoint(fromQuartz: point)
            var updated = original
            let center = original.center
            var angle = atan2(canvas.y - center.y, canvas.x - center.x) + .pi / 2
            if NSEvent.modifierFlags.contains(.shift) {
                let step = CGFloat.pi / 12
                angle = (angle / step).rounded() * step
            }
            updated.rotation = angle
            document.update(updated)

        case .resizingObject(let anchor, let original):
            let canvas = original.unrotated(canvasPoint(fromQuartz: point))
            var resized = original
            let bounds = CGRect(origin: .zero, size: original.tool == .arrow ? canvasSize : canvasSize)
            switch original.tool {
            case .rect, .mosaic:
                resized.rect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
            case .text:
                let newRect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
                var updated = original
                if anchor == .left || anchor == .right {
                    // 左右边中：定宽换行，宽度就是用户拉到的宽度
                    let width = max(20, newRect.width)
                    updated.layoutMode = .fixedWidth(width)
                    let size = TextLayoutEngine.measure(text: original.text ?? "",
                                                        style: original.style,
                                                        mode: updated.layoutMode)
                    updated.rect = CGRect(x: newRect.minX,
                                          y: original.rect.minY,
                                          width: width,
                                          height: max(size.height, TextLayoutEngine.lineHeight(for: original.style)))
                } else {
                    // 四角与上下边中：等比放大字号，定宽模式连宽度一起等比缩放，对角固定
                    let ratio = original.rect.height > 1 ? newRect.height / original.rect.height : 1
                    updated.style.fontSize = min(200, max(6, original.style.fontSize * ratio))
                    if let fixed = original.layoutMode.fixedWidth {
                        updated.layoutMode = .fixedWidth(max(20, fixed * ratio))
                    }
                    let size = TextLayoutEngine.measure(text: original.text ?? "",
                                                        style: updated.style,
                                                        mode: updated.layoutMode)
                    let w = max(size.width, 20)
                    let h = max(size.height, TextLayoutEngine.lineHeight(for: updated.style))
                    var origin = CGPoint(x: newRect.minX, y: newRect.minY)
                    switch anchor {
                    case .topLeft: origin = CGPoint(x: newRect.maxX - w, y: newRect.maxY - h)
                    case .topRight: origin = CGPoint(x: newRect.minX, y: newRect.maxY - h)
                    case .bottomLeft: origin = CGPoint(x: newRect.maxX - w, y: newRect.minY)
                    case .bottomRight: origin = CGPoint(x: newRect.minX, y: newRect.minY)
                    case .top: origin = CGPoint(x: newRect.minX, y: newRect.maxY - h)
                    case .bottom: origin = CGPoint(x: newRect.minX, y: newRect.minY)
                    default: break
                    }
                    updated.rect = CGRect(origin: origin, size: CGSize(width: w, height: h))
                }
                resized = updated
            case .arrow:
                if original.points.count >= 2 {
                    var points = original.points
                    let isStart = hypot(canvas.x - points[0].x, canvas.y - points[0].y)
                        < hypot(canvas.x - points[1].x, canvas.y - points[1].y)
                    if isStart { points[0] = canvas } else { points[1] = canvas }
                    resized.points = points
                    resized.rect = AnnotationObject.bounds(tool: .arrow, points: points, rect: resized.rect)
                }
            case .pen, .select:
                break
            }
            document.update(resized)

        case .idle:
            break
        }
        refresh()
    }

    func handleMouseUp(at point: CGPoint) {
        var wasCreatingSelection = false
        if case .creatingSelection = mode { wasCreatingSelection = true }
        var wasAdjustingSelection = wasCreatingSelection
        switch mode {
        case .resizingSelection, .movingSelection: wasAdjustingSelection = true
        default: break
        }
        var wasDrawing = false
        if case .drawing = mode { wasDrawing = true }

        if wasCreatingSelection {
            let dragged = (selection?.width ?? 0) > 2 || (selection?.height ?? 0) > 2
            if !dragged {
                selection = nil
                if settings.capture.autoDetectWindow,
                   let window = WindowDetector.window(at: point, in: result.windows) {
                    selection = window.quartzFrame
                    hoverWindow = nil
                }
            }
        }

        if wasDrawing {
            finalizeDrawing()
        }

        mode = .idle
        isDragging = false
        hoverWindow = nil

        if let current = selection,
           let clamped = SelectionMath.clamped(current, to: screenBounds),
           clamped.width >= 2, clamped.height >= 2 {
            selection = clamped
            saveLastSelection(clamped)
            showToolbar()
            if currentTool != .select { showStylePanel() }
        } else {
            selection = nil
            hideToolbar()
            hideStylePanel()
        }
        refresh()

        // 框选完成或调过框：悄悄识别一次，用户点 OCR 时零等待
        if wasAdjustingSelection {
            scheduleOCRPrefetch()
        }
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

    // MARK: - 绘制对象

    private func beginDrawing(at canvas: CGPoint) {
        let style = self.style(for: currentTool)
        var object: AnnotationObject
        switch currentTool {
        case .text:
            // 画布 y 向下，点击点就是文字左上角；初始只有一行高，宽度跟着第一个字符长
            let height = TextLayoutEngine.lineHeight(for: style)
            object = AnnotationObject(tool: .text,
                                      rect: clampToCanvas(CGRect(x: canvas.x, y: canvas.y, width: 1, height: height)),
                                      text: "",
                                      style: style,
                                      layoutMode: .autoWidth)
        case .pen:
            object = AnnotationObject(tool: .pen,
                                      rect: CGRect(x: canvas.x, y: canvas.y, width: 1, height: 1),
                                      points: [canvas],
                                      style: style)
        case .arrow:
            object = AnnotationObject(tool: .arrow,
                                      rect: CGRect(x: canvas.x, y: canvas.y, width: 1, height: 1),
                                      points: [canvas, canvas],
                                      style: style)
        default:
            object = AnnotationObject(tool: currentTool,
                                      rect: CGRect(x: canvas.x, y: canvas.y, width: 1, height: 1),
                                      style: style)
        }

        // add() 自身会压一条撤销快照，这里不再重复压栈
        mode = .drawing(anchor: canvas)
        lastPenPoint = canvas
        isDragging = false
        document.add(object)
        drawingObject = document.selectedObject
        if currentTool == .text {
            // 文字先落一个空对象，等编辑器提交
            beginTextEditing(object, isNew: true)
        }
        refresh()
    }

    private func updateDrawing(from anchor: CGPoint, to canvas: CGPoint) {
        guard var object = drawingObject else { return }
        switch object.tool {
        case .rect, .mosaic:
            object.rect = clampToCanvas(SelectionMath.normalized(from: anchor, to: canvas))
        case .arrow:
            object.points = [anchor, canvas]
            object.rect = AnnotationObject.bounds(tool: .arrow, points: object.points, rect: object.rect)
        case .pen:
            if let last = lastPenPoint, hypot(canvas.x - last.x, canvas.y - last.y) < 1.5 { return }
            object.points.append(canvas)
            object.rect = AnnotationObject.bounds(tool: object.tool, points: object.points, rect: object.rect)
            lastPenPoint = canvas
        case .text, .select:
            break
        }
        drawingObject = object
        document.update(object)
    }

    private func finalizeDrawing() {
        guard let object = drawingObject else { return }
        drawingObject = nil
        lastPenPoint = nil

        if object.tool == .text { return } // 由文本编辑器提交
        if object.isDegenerate {
            document.discard(object.id)
            return
        }
        document.update(object)
        // 用户 2026-12-04：画完一笔要留在当前工具、二级条不关、样式保持，方便连续画
        if stylePanel == nil { showStylePanel() }
    }

    /// 文字编辑器提交
    func commitText(objectID: UUID, text: String) {
        editingTextID = nil
        guard var object = document.objects.first(where: { $0.id == objectID }) else { return }
        object.text = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.discard(objectID)
            return
        }
        object.rect.size = TextLayoutEngine.measure(text: text, style: object.style, mode: object.layoutMode)
        document.update(object)
        // 保留选中：这样提交后四角/旋转柄还能继续抓；点空白仍然会新建文字
        currentTool = .text
        refreshToolbarState()
        refresh()
        showStylePanel()
    }

    // MARK: - 对象命中

    private func objectAnchor(at canvas: CGPoint, in object: AnnotationObject) -> SelectionMath.Anchor? {
        guard object.tool == .rect || object.tool == .mosaic || object.tool == .text else { return nil }
        return SelectionMath.anchor(at: object.unrotated(canvas), in: object.rect, tolerance: 5)
    }

    /// 旋转柄位置（画布坐标）：对象上边中点沿旋转方向外移 26pt
    func rotateHandleCanvasPoint(for object: AnnotationObject) -> CGPoint {
        let center = object.center
        let local = CGPoint(x: object.rect.midX, y: object.rect.minY - 26)
        let dx = local.x - center.x
        let dy = local.y - center.y
        let cosA = cos(object.rotation)
        let sinA = sin(object.rotation)
        return CGPoint(x: center.x + dx * cosA - dy * sinA,
                       y: center.y + dx * sinA + dy * cosA)
    }

    /// 编辑中点到手柄：覆盖层据此决定「先提交再把点击交出去」
    func isPointOnEditingHandle(_ canvasPoint: CGPoint) -> Bool {
        guard let object = document.selectedObject, object.tool == .text else { return false }
        if isPointInRotateHandle(canvasPoint) { return true }
        return objectAnchor(at: canvasPoint, in: object) != nil
    }

    func isPointInRotateHandle(_ canvasPoint: CGPoint) -> Bool {
        guard currentTool == .select || currentTool == .text,
              let object = document.selectedObject else { return false }
        let handle = rotateHandleCanvasPoint(for: object)
        return hypot(canvasPoint.x - handle.x, canvasPoint.y - handle.y) <= 11
    }

    // MARK: - 工具与样式

    func setTool(_ tool: AnnotationTool) {
        guard currentTool != tool else {
            // 再次点击同一工具 → 回到选择状态（隐藏选择工具时的兜底入口）
            if tool != .select {
                setTool(.select)
            }
            return
        }
        currentTool = tool
        if tool == .select {
            hideStylePanel()
        } else {
            document.select(nil)
            showStylePanel()
        }
        refreshToolbarState()
        refresh()
    }

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        styles[tool] ?? .default(for: tool)
    }

    /// 只改「下一个要画的对象」的默认样式，不动已经画好的对象（用户 2026-12-04 明确要求）。
    func updateStyle(_ style: AnnotationStyle, for tool: AnnotationTool) {
        styles[tool] = style
    }

    /// 文字对象自身的样式编辑（字体/字号/粗细/颜色），必须作用在当前这个对象上。
    func applyStyle(_ style: AnnotationStyle, toObject id: UUID) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        object.style = style
        if object.tool == .text {
            object.rect.size = TextLayoutEngine.measure(text: object.text ?? "",
                                                        style: style,
                                                        mode: object.layoutMode)
        }
        document.beginMutation()
        document.update(object)
        if editingTextID == id {
            for window in overlayWindows {
                (window.contentView as? SelectionOverlayView)?.applyStyleToEditor(style)
            }
        }
        refresh()
    }

    // MARK: - 键盘

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // OCR 选字模式优先吃这三个键，退出后一切照旧
        if isOCRMode {
            switch event.keyCode {
            case 53:                    // Esc
                exitOCRMode()
                return true
            case 8 where flags.contains(.command):      // ⌘C
                copyOCRSelection()
                return true
            case 0 where flags.contains(.command):      // ⌘A
                ocrOverlay?.selectAll()
                return true
            default:
                break
            }
        }

        switch event.keyCode {
        case 53: // Esc：分层退出
            if isStylePanelVisible {
                hideStylePanel()
                return true
            }
            if case .drawing = mode {
                cancelCurrentDrawing()
                return true
            }
            if document.selectedID != nil {
                document.select(nil)
                return true
            }
            finish()
            return true

        case 6: // Z
            if flags.contains(.command) {
                if flags.contains(.shift) { document.redo() } else { document.undo() }
                return true
            }
            return false

        case 51, 117: // Delete / Forward Delete
            if document.selectedID != nil {
                document.removeSelected()
                return true
            }
            return true

        case 36, 76: // Return
            if document.selectedID == nil, selection != nil {
                performCopy()
                return true
            }
            return false

        case 123, 124, 125, 126: // 方向键：无对象时微调选区
            if document.selectedID == nil, let selection {
                let step: CGFloat = flags.contains(.shift) ? 10 : 1
                let dx: CGFloat = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
                let dy: CGFloat = event.keyCode == 126 ? -step : (event.keyCode == 125 ? step : 0)
                self.selection = SelectionMath.nudged(selection, dx: dx, dy: dy, bounds: screenBounds)
                if toolbarVisible { showToolbar() }
                refresh()
                scheduleOCRPrefetch()
                return true
            }
            return false

        default:
            return false
        }
    }

    /// 撤销 / 重做（工具条按钮与 ⌘Z / ⇧⌘Z 共用一条路径）
    func undo() {
        guard document.undo() else { return }
        refresh()
        refreshToolbarState()
    }

    func redo() {
        guard document.redo() else { return }
        refresh()
        refreshToolbarState()
    }

    /// 工具条的复制按钮：与双击选区同样的输出路径
    private func copyImage() {
        performCopy()
    }

    private func cancelCurrentDrawing() {
        if let object = drawingObject, document.selectedObject?.id == object.id {
            document.removeSelected()
        }
        drawingObject = nil
        lastPenPoint = nil
        mode = .idle
        refresh()
    }

    // MARK: - 工具条

    private func showToolbar() {
        guard let selection else {
            hideToolbar()
            return
        }
        let wasVisible = toolbarVisible
        hideToolbar(keepStylePanel: false)

        var actions: [ToolbarAction] = []
        if settings.toolbar.showSelectionTool { actions.append(.select) }
        actions.append(contentsOf: ToolbarAction.defaultActions)

        let panel = CaptureToolbarPanel(actions: actions, iconSize: CGFloat(settings.toolbar.iconSize))
        panel.onAction = { [weak self] action in self?.handle(action: action) }
        let size = panel.frame.size
        let screens = result.displays.map(\.quartzFrame)
        let quartzFrame = ToolbarLayout.frame(selection: selection, size: size, screens: screens)
        panel.setFrame(geometry.appKitRect(fromQuartz: quartzFrame), display: true)
        panel.orderFrontRegardless()
        toolbar = panel
        toolbarVisible = true

        if wasVisible, currentTool != .select { showStylePanel() }
    }

    private func hideToolbar(keepStylePanel: Bool = false) {
        toolbar?.orderOut(nil)
        toolbar?.close()
        toolbar = nil
        toolbarVisible = false
        if !keepStylePanel { hideStylePanel() }
    }

    private func refreshToolbarState() {
        toolbar?.updateActiveAction(currentTool.toolbarAction)
    }

    private func handle(action: ToolbarAction) {
        // 切工具/复制/保存之前先退出选字模式：像素和标注都不动，只是摘掉选择层
        if action != .ocr, ocrOverlay != nil {
            exitOCRMode()
        }
        switch action {
        case .select: setTool(.select)
        case .rect: setTool(.rect)
        case .arrow: setTool(.arrow)
        case .pen: setTool(.pen)
        case .undo: undo()
        case .redo: redo()
        case .close: finish()
        case .copy: copyImage()
        case .mosaic: setTool(.mosaic)
        case .text: setTool(.text)
        case .pin: pinImage()
        case .ocr: runOCR()
        case .save: saveImage()
        default:
            Log.capture.debug("unimplemented toolbar action: \(action.rawValue, privacy: .public)")
        }
    }

    // MARK: - 样式面板

    private func showStylePanel() {
        guard let selection else { return }

        // 选择工具下：只有选中文字对象时才出面板（文字内容要能改字重/字号/字体）；
        // 其它对象不弹面板，避免「改参数顺手改掉已画对象」。
        let tool: AnnotationTool
        let style: AnnotationStyle
        let targetObjectID: UUID?
        if let editingID = editingTextID,
           let editing = document.objects.first(where: { $0.id == editingID }) {
            tool = .text
            style = editing.style
            targetObjectID = editing.id
        } else if currentTool == .select {
            guard let object = document.selectedObject, object.tool == .text else {
                hideStylePanel()
                return
            }
            tool = .text
            style = object.style
            targetObjectID = object.id
        } else {
            tool = currentTool
            style = self.style(for: currentTool)
            targetObjectID = nil
        }

        let anchorFrame: CGRect
        if let action = tool.toolbarAction,
           let buttonFrame = toolbar?.screenFrame(for: action) {
            anchorFrame = buttonFrame
        } else {
            anchorFrame = geometry.appKitRect(fromQuartz: selection)
        }

        hideStylePanel()
        let panel = StylePanel(tool: tool, style: style)
        panel.onChange = { [weak self] newStyle in
            guard let self else { return }
            if let id = targetObjectID {
                self.applyStyle(newStyle, toObject: id)
            } else {
                self.updateStyle(newStyle, for: tool)
            }
        }
        let size = panel.frame.size
        var origin = CGPoint(x: anchorFrame.minX, y: anchorFrame.minY - size.height - 6)
        let screen = NSScreen.screens.first { $0.frame.intersects(anchorFrame) }?.frame ?? anchorFrame
        if origin.x + size.width > screen.maxX - 8 { origin.x = screen.maxX - 8 - size.width }
        if origin.x < screen.minX + 8 { origin.x = screen.minX + 8 }
        if origin.y < screen.minY + 8 { origin.y = anchorFrame.maxY + 6 }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        stylePanel = panel
    }

    /// 文字输入时按实际文字尺寸改对象矩形（不压撤销栈）
    func resizeTextObject(id: UUID, to size: CGSize) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        object.rect.size = CGSize(width: max(20, size.width), height: max(12, size.height))
        document.update(object)
        refresh()
    }

    /// 编辑文字期间二级条必须一直在
    func ensureStylePanelVisible() {
        if stylePanel == nil { showStylePanel() }
    }

    /// 滚轮改粗细/字号：按档位跳，不需要点面板；选择工具下改当前选中的对象
    func handleScroll(delta: CGFloat) {
        guard delta != 0 else { return }

        if currentTool == .select {
            guard var object = document.selectedObject else { return }
            let step = Double(delta)
            switch object.tool {
            case .rect, .arrow, .pen:
                object.style.lineWidth = AnnotationStyle.steppedWidth(from: object.style.lineWidth, up: step > 0)
            case .text:
                object.style.fontSize = min(160, max(8, object.style.fontSize + step))
            case .mosaic:
                object.style.mosaicStrength = min(1, max(0.05, object.style.mosaicStrength + step * 0.05))
            case .select:
                return
            }
            document.update(object)
            refresh()
            return
        }

        var updated = style(for: currentTool)
        let step = Double(delta)
        switch currentTool {
        case .rect, .arrow, .pen:
            updated.lineWidth = AnnotationStyle.steppedWidth(from: updated.lineWidth, up: step > 0)
        case .text:
            updated.fontSize = min(160, max(8, updated.fontSize + step))
        case .mosaic:
            updated.mosaicStrength = min(1, max(0.05, updated.mosaicStrength + step * 0.05))
        case .select:
            return
        }
        updateStyle(updated, for: currentTool)
        stylePanel?.update(style: updated)
        refresh()
    }

    /// 右键 = 结束当前这次操作（文字录入 → 正在绘制 → 选中态 → 退出截图）
    func handleRightMouseDown(at point: CGPoint) {
        if case .drawing = mode {
            cancelCurrentDrawing()
            return
        }
        if document.selectedID != nil {
            document.select(nil)
            hideStylePanel()
            return
        }
        finish()
    }

    /// 选中对象右上角的删除按钮（画布坐标）
    func deleteButtonCanvasRect(for object: AnnotationObject) -> CGRect {
        let side: CGFloat = 18
        // 贴住旋转后的右上角
        let corner = CGPoint(x: object.rect.maxX, y: object.rect.minY)
        let dx = corner.x - object.center.x
        let dy = corner.y - object.center.y
        let cosA = cos(object.rotation)
        let sinA = sin(object.rotation)
        var origin = CGPoint(x: object.center.x + dx * cosA - dy * sinA + 6,
                             y: object.center.y + dx * sinA + dy * cosA - side - 6)
        if origin.y < 0 { origin.y += side + 12 }
        if origin.x + side > canvasSize.width { origin.x -= side + 12 }
        return CGRect(x: origin.x, y: origin.y, width: side, height: side)
    }

    func isPointInDeleteButton(_ canvasPoint: CGPoint) -> Bool {
        guard currentTool == .select || currentTool == .text,
              let object = document.selectedObject else { return false }
        return deleteButtonCanvasRect(for: object).insetBy(dx: -3, dy: -3).contains(canvasPoint)
    }

    private func hideStylePanel() {
        stylePanel?.orderOut(nil)
        stylePanel?.close()
        stylePanel = nil
    }

    // MARK: - 结果输出

    private func composeFinalImage() -> CGImage? {
        guard let selection,
              let base = CompositeComposer.compose(selection: selection, displays: result.displays) else {
            return nil
        }
        let scale = CGFloat(base.width) / max(1, selection.width)
        return AnnotationRenderer.render(base: base,
                                         canvasSize: selection.size,
                                         objects: document.objects,
                                         scale: scale)
    }

    private func performCopy() {
        guard selection != nil else { return }
        guard let image = composeFinalImage() else {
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
            Log.output.error("clipboard write failed: \(ErrorCode.clipboardWriteFailed, privacy: .public)")
            onError?("复制到剪贴板失败，截图内容已保留，可重试。")
        }
    }

    /// 「贴图」按钮：把当前选区（含标注）贴到桌面，然后结束本次截图
    private func pinImage() {
        guard let selection else { return }
        guard let image = composeFinalImage() else {
            onError?("无法生成贴图图像，请重试。")
            return
        }
        // 贴图窗口落在原选区位置：选区是 quartz 坐标（y 向下），PinWindow 用 appKit 坐标。
        let center = result.geometry.appKitPoint(fromQuartz: CGPoint(x: selection.midX, y: selection.midY))
        PinManager.shared.pin(image: image, pointSize: selection.size, at: center)
        finish()
    }

    // MARK: - OCR（原截图选字）

    /// 「文字识别」：识别当前选区（含标注），识别完**不关截图**，在选区上铺一层可选文字。
    private func runOCR() {
        guard ocrTask == nil else { return }
        guard let selection, let image = composeFinalImage() else {
            onError?("无法生成识别用图像，请重试。")
            return
        }
        // 框完就已经悄悄算好了：直接铺层，零等待
        if let cached = ocrPrefetched,
           cached.token == ocrPrefetchToken,
           cached.rect == selection {
            ocrPrefetched = nil
            Log.ocr.info("ocr prefetch hit")
            presentOCR(cached.result)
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
                    self.presentOCR(result)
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

    // MARK: - 预识别

    /// 选区定下来就排一次后台识别；同一时刻只跑一个，新的覆盖旧的，结果只留最新的那次
    private func scheduleOCRPrefetch() {
        guard let selection, selection.width >= 2, selection.height >= 2 else {
            ocrPrefetched = nil
            return
        }
        guard let image = composeFinalImage() else { return }
        ocrPrefetchToken += 1
        ocrPendingJob = OCRJob(token: ocrPrefetchToken,
                               image: image,
                               rect: selection,
                               pointSize: selection.size)
        if ocrPrefetched?.token != ocrPrefetchToken { ocrPrefetched = nil }
        startOCRPrefetchIfIdle()
    }

    private func startOCRPrefetchIfIdle() {
        guard !ocrPrefetching, let job = ocrPendingJob else { return }
        ocrPendingJob = nil
        ocrPrefetching = true
        // 低优先级：Vision 不能取消，那就让它慢慢跑，别跟画标注抢 CPU
        let started = Date()
        Task { [weak self] in
            guard let self else { return }
            let result = try? await VisionOCRProvider(qos: .utility).recognize(image: job.image, options: OCROptions())
            await MainActor.run {
                let cost = Int(Date().timeIntervalSince(started) * 1000)
                Log.ocr.info("prefetch done: \(cost, privacy: .public)ms lines=\(result?.lines.count ?? -1, privacy: .public)")
                if let result, job.token == self.ocrPrefetchToken {
                    self.ocrPrefetched = OCRPrefetched(token: job.token,
                                                       rect: job.rect,
                                                       pointSize: job.pointSize,
                                                       result: result)
                }
                self.ocrPrefetching = false
                self.startOCRPrefetchIfIdle()
            }
        }
    }
```

## CaptureSession 复制 / 贴图 / 导出（同上文件）

```swift
    // MARK: - OCR 复制 / 贴图 / 面板

    private func copyOCRSelection() {
        guard let overlay = ocrOverlay else { return }
        let text = overlay.selectedTextReflowed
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
        let text = overlay.allTextReflowed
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
            text = overlay.selectedTextReflowed
        } else if let panel = ocrPanel,
                  let selected = panel.textView?.selectedRange(), selected.length > 0,
                  let panelText = panel.textView?.string as NSString? {
            text = panelText.substring(with: selected)
        } else {
            text = ocrOverlay?.allTextReflowed ?? ""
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
        panel.configure(result: result, text: ocrOverlay?.allTextReflowed ?? result.text)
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
