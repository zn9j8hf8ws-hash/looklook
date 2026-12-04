# 文本标注：当前实现的全部相关代码

> 直接从工作区源码抽取（未改写），对应提交 `47099b3` 之后、滚轮修复之前的结构。
> 目的：让你审「文字位置/尺寸到底由谁决定」。

## 0. 一句话架构

- 文字尺寸只有一个来源：`Annotate/TextMetrics.swift`
- 坐标语义固定：`rect.minY` = 文字**顶边**（画布 y 向下）
- 三条绘制/编辑路径都调 `TextMetrics`：编辑框（NSTextView）、预览（AppKit 直绘）、导出（离屏渲染）
- 交互入口两个：`CaptureSession.handleMouseDown`（命中/拖动/缩放/旋转）、`SelectionOverlayView`（编辑框生命周期）
- 「自动包字 / 手动定宽」由 `AnnotationObject.textAutoSize` 决定

---

## 1. TextMetrics.swift（唯一测量源，全文）

```swift
import AppKit

/// 文字几何的唯一来源。
///
/// 之前编辑框、预览绘制、导出渲染各自用一套字号/行高算法量文字，三者结果不全一样，
/// 表现为「输完文字跳位置」「双击编辑又跳一次」。现在所有地方都从这一个函数取尺寸，
/// 谁都不许自己再量一遍。
enum TextMetrics {

    static func font(for style: AnnotationStyle, scale: CGFloat = 1) -> NSFont {
        let size = style.fontSize * scale
        let weight: NSFont.Weight = style.bold ? .bold : .regular
        var font: NSFont
        if style.monospaced {
            font = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        } else if let name = style.fontName, let custom = NSFont(name: name, size: size) {
            font = NSFontManager.shared.convert(custom, toHaveTrait: style.bold ? [.boldFontMask] : [])
        } else {
            font = NSFont.systemFont(ofSize: size, weight: weight)
        }
        if style.italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }

    static func paragraph(for style: AnnotationStyle) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        switch style.alignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        paragraph.lineBreakMode = .byWordWrapping
        return paragraph
    }

    static func attributes(for style: AnnotationStyle, scale: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        [
            .font: font(for: style, scale: scale),
            .foregroundColor: NSColor(srgbRed: CGFloat(style.color.red),
                                      green: CGFloat(style.color.green),
                                      blue: CGFloat(style.color.blue),
                                      alpha: CGFloat(style.color.alpha)),
            .paragraphStyle: paragraph(for: style)
        ]
    }

    /// 文字排版尺寸。`maxWidth` 传 nil = 单行自动宽；传具体宽度 = 框内换行后的尺寸。
    static func size(of text: String, style: AnnotationStyle, maxWidth: CGFloat? = nil) -> CGSize {
        let sample = text.isEmpty ? "国" : text
        let limit = CGSize(width: maxWidth ?? .greatestFiniteMagnitude,
                           height: .greatestFiniteMagnitude)
        var size = (sample as NSString).boundingRect(with: limit,
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                     attributes: attributes(for: style)).size
        size.width = ceil(size.width) + 1
        size.height = ceil(size.height)
        return size
    }

    /// 空文字也要占一行高度，否则新建时框会是 0 高
    static func lineHeight(for style: AnnotationStyle) -> CGFloat {
        size(of: "", style: style).height
    }
}
```

## 2. AnnotationObject：textAutoSize 与初始化

文件：`looklook/Annotate/AnnotationObject.swift`

```swift
    /// 文本框自动包字：true = 宽高都由文字算出来；false = 用户拉过宽度，按这个宽度换行
    var textAutoSize: Bool = true

    init(id: UUID = UUID(),
         tool: AnnotationTool,
         rect: CGRect,
         points: [CGPoint] = [],
         text: String? = nil,
         style: AnnotationStyle,
         rotation: CGFloat = 0,
         textAutoSize: Bool = true) {
        self.id = id
        self.tool = tool
        self.rect = rect
        self.points = points
        self.text = text
        self.style = style
        self.rotation = rotation
        self.textAutoSize = textAutoSize
    }

```

命中测试（文字直接按 rect 加容差，旋转用 `unrotated` 反算）：

```swift
    func hitTest(_ rawPoint: CGPoint, tolerance: CGFloat) -> Bool {
        let point = unrotated(rawPoint)
        switch tool {
        case .rect, .mosaic, .text:
            if style.filled && tool == .rect { return rect.contains(point) }
            return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .arrow:
            guard points.count >= 2 else { return false }
            return GeometryMath.distance(from: point, toSegment: points[0], points[1]) <= max(style.lineWidth, 6) + tolerance
        case .pen:
            guard points.count >= 2 else { return false }
            for index in 1..<points.count {
                if GeometryMath.distance(from: point, toSegment: points[index - 1], points[index]) <= max(style.lineWidth, 6) + tolerance {
                    return true
                }
            }
            return false
        case .select:
            return false
        }
    }
```

## 3. 预览绘制（屏幕上看到的文字）

文件：`looklook/Annotate/AnnotationPreviewDrawer.swift`

```swift
    private static func drawText(_ object: AnnotationObject, in rect: CGRect) {
        let text = object.text ?? ""
        guard !text.isEmpty else { return }
        if let background = object.style.textBackground {
            nsColor(background).setFill()
            rect.fill()
        }
        // 尺寸只从 TextMetrics 取；这里按「顶边对齐」画，和编辑框、导出完全同一个原点
        let size = TextMetrics.size(of: text,
                                    style: object.style,
                                    maxWidth: object.textAutoSize ? nil : max(20, rect.width))
        let target = CGRect(x: rect.minX,
                            y: rect.maxY - size.height,
                            width: object.textAutoSize ? max(rect.width, size.width) : rect.width,
                            height: size.height)
        (text as NSString).draw(in: target, withAttributes: TextMetrics.attributes(for: object.style))
    }
```

## 4. 导出渲染（复制/保存出来的图）

文件：`looklook/Annotate/AnnotationRenderer.swift`

```swift
    private static func drawText(_ object: AnnotationObject,
                                 in context: CGContext,
                                 scale: CGFloat,
                                 canvasHeight: CGFloat) {
        let text = object.text ?? ""
        guard !text.isEmpty else { return }
        let target = flipped(object.rect, scale: scale, canvasHeight: canvasHeight)

        if let background = object.style.textBackground {
            context.setFillColor(cgColor(background))
            context.fill(target)
        }

        let attributes = TextMetrics.attributes(for: object.style, scale: scale)
        let attributed = NSAttributedString(string: text, attributes: attributes)

        // CoreText 在 y 向上的位图上下文里直接画会上下颠倒/错位，
        // 统一翻成「左上角原点、y 向下」后用 AppKit 排版绘制，行为与覆盖层一致。
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: 0, y: canvasHeight)
        context.scaleBy(x: 1, y: -1)
        let graphics = NSGraphicsContext(cgContext: context, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        // rect 的 minY 就是顶边，翻转上下文里从顶边往下排，三处一致
        attributed.draw(with: CGRect(x: object.rect.minX * scale,
                                     y: object.rect.minY * scale,
                                     width: max(1, object.rect.width * scale),
                                     height: max(1, object.rect.height * scale)),
                        options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
```

## 5. 编辑框与编辑态画框

文件：`looklook/Capture/SelectionOverlayView.swift`

### 5.1 编辑态那圈蓝框 + 四角方点 + 旋转柄

```swift
    /// 编辑中的文字：细蓝框 + 四角小方点 + 旋转柄，框子随文字尺寸走
    private func drawEditingFrame(_ object: AnnotationObject) {
        let corners = objectCornerPoints(object)
        guard corners.count == 4 else { return }

        let frame = NSBezierPath()
        frame.lineWidth = 1
        Theme.selectionBlue.setStroke()
        frame.move(to: corners[0])
        for point in corners.dropFirst() { frame.line(to: point) }
        frame.close()
        frame.stroke()

        for point in corners {
            let rect = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
            let handle = NSBezierPath(rect: rect)
            NSColor.white.setFill()
            handle.fill()
            handle.lineWidth = 1
            Theme.selectionBlue.setStroke()
            handle.stroke()
        }

        drawRotateHandle(for: object)
    }
```

### 5.2 打开编辑框（顶边对齐 + 旋转跟随）

```swift
    func beginTextEditing(objectID: UUID, canvasRect: CGRect) {
        endTextEditing(commit: true)
        guard let session,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }

        let rect = AnnotationPreviewDrawer.viewRect(object.rect, canvasOrigin: canvasOrigin)
        let text = object.text ?? ""
        let size = TextMetrics.size(of: text,
                                    style: object.style,
                                    maxWidth: object.textAutoSize ? nil : max(20, rect.width))
        // 编辑框顶边 = 文字顶边：和预览绘制共用同一个原点，所以进编辑不会跳
        let height = max(size.height, TextMetrics.lineHeight(for: object.style))
        let width = object.textAutoSize ? max(max(rect.width, size.width) + 60, 120) : max(rect.width, 40)
        let editorFrame = CGRect(x: rect.minX,
                                 y: rect.maxY - height,
                                 width: width,
                                 height: height)

        let editor = AnnotationTextView(frame: editorFrame)
        editor.string = text
        editor.font = TextMetrics.font(for: object.style)
        editor.textColor = NSColor(srgbRed: CGFloat(object.style.color.red),
                                   green: CGFloat(object.style.color.green),
                                   blue: CGFloat(object.style.color.blue),
                                   alpha: 1)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.isHorizontallyResizable = true
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        editor.maxSize = NSSize(width: 100_000, height: 100_000)
        editor.onTextChanged = { [weak self] text in
            self?.textDidChange(text, objectID: objectID)
        }
        editor.onCommit = { [weak self] in self?.endTextEditing(commit: true) }
        editor.onCancel = { [weak self] in self?.endTextEditing(commit: true) }
        editingRotation = object.rotation
        applyEditorRotation(object.rotation, to: editor, frame: editorFrame)
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        textEditor = editor
        editingObjectID = objectID
        textDidChange(editor.string, objectID: objectID)
    }

    /// 旋转过的文字也能编辑：编辑框跟着一起转，锚点取中心，视觉位置与绘制重合
    private func applyEditorRotation(_ angle: CGFloat, to editor: NSTextView, frame: CGRect) {
        guard angle != 0 else { return }
        editor.wantsLayer = true
        editor.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        editor.layer?.position = CGPoint(x: frame.midX, y: frame.midY)
        editor.layer?.transform = CATransform3DMakeRotation(-angle, 0, 0, 1)
    }
```

### 5.3 每次输入重新量尺寸

```swift
    /// 输入即量尺寸：编辑框与对象矩形都贴着文字走（用户 2026-12-04 要求）
    private func textDidChange(_ text: String, objectID: UUID) {
        guard let session,
              let editor = textEditor,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }
        let maxWidth: CGFloat? = object.textAutoSize ? nil : max(20, editor.frame.width)
        let size = TextMetrics.size(of: text, style: object.style, maxWidth: maxWidth)
        let height = max(size.height, TextMetrics.lineHeight(for: object.style))
        session.resizeTextObject(id: objectID, to: size)

        var frame = editor.frame
        frame.origin.y = frame.maxY - height   // 顶边固定，只往下长
        frame.size.height = height
        if object.textAutoSize {
            frame.size.width = max(size.width + 60, frame.width)
        }
        editor.frame = frame
        if object.rotation != 0 {
            editor.layer?.position = CGPoint(x: frame.midX, y: frame.midY)
        }
        session.ensureStylePanelVisible()
        needsDisplay = true
    }
```

### 5.4 面板改字号/颜色时同步编辑框

```swift
    /// 样式面板改字号/字体/颜色时，编辑框要跟着变（尺寸也重算，别让框停在旧字号）
    func applyStyleToEditor(_ style: AnnotationStyle) {
        guard let editor = textEditor, let id = editingObjectID else { return }
        editor.font = TextMetrics.font(for: style)
        editor.textColor = NSColor(srgbRed: CGFloat(style.color.red),
                                   green: CGFloat(style.color.green),
                                   blue: CGFloat(style.color.blue),
                                   alpha: 1)
        textDidChange(editor.string, objectID: id)
    }
```

### 5.5 结束编辑

```swift
    func endTextEditing(commit: Bool) {
        guard let editor = textEditor else { return }
        let text = editor.string
        let id = editingObjectID
        textEditor = nil
        editingObjectID = nil
        editingRotation = 0
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        if let id, commit {
            session?.commitText(objectID: id, text: text)
        }
        needsDisplay = true
    }
```

### 5.6 旋转框的命中判断 + 鼠标入口

```swift
    /// 编辑框命中：旋转过的编辑框用反旋转判断，避免点在自己看得见的文字上却把编辑关掉
    private func isPointInEditor(_ point: CGPoint) -> Bool {
        guard let editor = textEditor else { return false }
        let frame = editor.frame.insetBy(dx: -2, dy: -2)
        guard editingRotation != 0 else { return frame.contains(point) }
        let center = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        for angle in [editingRotation, -editingRotation] {
            let cosA = cos(angle)
            let sinA = sin(angle)
            let local = CGPoint(x: center.x + dx * cosA - dy * sinA,
                                y: center.y + dx * sinA + dy * cosA)
            if frame.contains(local) { return true }
        }
        return false
    }

    override func mouseDown(with event: NSEvent) {
        // 点在编辑框里就不要打断输入（否则双击编辑会立刻被提交，看起来像闪一下又没了）
        if isPointInEditor(convert(event.locationInWindow, from: nil)) {
            return
        }
        window?.makeFirstResponder(self)
        if textEditor != nil { endTextEditing(commit: true) }
        session?.handleMouseDown(at: currentQuartzPoint(), clickCount: event.clickCount)
        window?.invalidateCursorRects(for: self)
    }
```

### 5.7 原生输入框子类

```swift
/// 覆盖层里的原生文字输入框：无背景、Esc 结束编辑、⌘Return 结束编辑。
final class AnnotationTextView: NSTextView {

    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTextChanged: ((String) -> Void)?

    override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
```

## 6. 交互：命中、拖动、缩放、旋转、提交

文件：`looklook/Capture/CaptureSession.swift`

### 6.1 鼠标按下时的优先级（文本工具段）

```swift
        // 文本工具：先抓已有文字的柄、再拖框，点空白才新建（用户 2026-12-04）
        if currentTool == .text {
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
```

### 6.2 新建文字（点击点 = 左上角）

```swift
        case .text:
            // 画布 y 向下，点击点就是文字左上角
            let height = TextMetrics.lineHeight(for: style)
            object = AnnotationObject(tool: .text,
                                      rect: clampToCanvas(CGRect(x: canvas.x, y: canvas.y, width: 60, height: height)),
                                      text: "",
                                      style: style,
                                      textAutoSize: true)
```

### 6.3 拖动四角/边中（缩放与定宽）

```swift
            case .text:
                let newRect = SelectionMath.resized(original.rect, anchor: anchor, to: canvas, bounds: bounds)
                if anchor == .left || anchor == .right {
                    // 左右边中：定宽换行，文字在这个宽度里折行
                    resized.textAutoSize = false
                    let width = max(20, newRect.width)
                    let size = TextMetrics.size(of: original.text ?? "",
                                                style: original.style,
                                                maxWidth: width)
                    resized.rect = CGRect(x: newRect.minX,
                                          y: original.rect.minY,
                                          width: width,
                                          height: max(size.height, TextMetrics.lineHeight(for: original.style)))
                } else {
                    // 四角与上下边中：等比改字号，框永远包着字，对角固定
                    let ratio = original.rect.height > 1 ? newRect.height / original.rect.height : 1
                    resized.style.fontSize = min(160, max(6, original.style.fontSize * ratio))
                    resized.textAutoSize = true
                    let size = TextMetrics.size(of: original.text ?? "", style: resized.style, maxWidth: nil)
                    let w = max(size.width, 20)
                    let h = max(size.height, TextMetrics.lineHeight(for: resized.style))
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
                    resized.rect = CGRect(origin: origin, size: CGSize(width: w, height: h))
                }
```

### 6.4 提交文字

```swift
    /// 文字编辑器提交
    func commitText(objectID: UUID, text: String) {
        editingTextID = nil
        guard var object = document.objects.first(where: { $0.id == objectID }) else { return }
        object.text = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.discard(objectID)
            return
        }
        let measureWidth: CGFloat? = object.textAutoSize ? nil : max(20, object.rect.width)
        object.rect.size = TextMetrics.size(of: text, style: object.style, maxWidth: measureWidth)
        document.update(object)
        // 用户 2026-12-04：输完一个继续点空白还能接着输，不要自动跳回选择工具
        document.select(nil)
        currentTool = .text
        refreshToolbarState()
        refresh()
        showStylePanel()
    }
```

### 6.5 输入过程中改矩形尺寸（不压撤销）

```swift
    /// 文字输入时按实际文字尺寸改对象矩形（不压撤销栈）
    func resizeTextObject(id: UUID, to size: CGSize) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        object.rect.size = CGSize(width: max(20, size.width), height: max(12, size.height))
        document.update(object)
        refresh()
    }
```

### 6.6 旋转柄位置与命中

```swift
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

    func isPointInRotateHandle(_ canvasPoint: CGPoint) -> Bool {
        guard currentTool == .select || currentTool == .text,
              let object = document.selectedObject else { return false }
        let handle = rotateHandleCanvasPoint(for: object)
        return hypot(canvasPoint.x - handle.x, canvasPoint.y - handle.y) <= 11
    }
```

### 6.7 改样式后重算文字框

```swift
    /// 文字对象自身的样式编辑（字体/字号/粗细/颜色），必须作用在当前这个对象上。
    func applyStyle(_ style: AnnotationStyle, toObject id: UUID) {
        guard var object = document.objects.first(where: { $0.id == id }) else { return }
        object.style = style
        if object.tool == .text {
            let maxWidth: CGFloat? = object.textAutoSize ? nil : max(20, object.rect.width)
            object.rect.size = TextMetrics.size(of: object.text ?? "", style: style, maxWidth: maxWidth)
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
```

### 6.8 滚轮改粗细/字号（节流在 View 侧）

```swift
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
```

### 6.9 滚轮闸门（本次修复）

文件：`looklook/Capture/ScrollStepGate.swift`

```swift
import Foundation

/// 滚轮调节闸门：一次滑动只放一档。
///
/// 之所以单独抽出来，是因为这块已经错了两版：按手势相位会在相位为空的设备上永久卡死，
/// 按累计距离会在一次滑动里连跳到底。规则简单到可以一眼看懂：
/// 一次手势（或停手 300ms 之后的下一次事件）只放一档，其余全吞掉。
struct ScrollStepGate {

    /// 停手多久算「新的一次滑动」
    static let idleGap: TimeInterval = 0.3

    private var consumed = false
    private var lastEventTime: TimeInterval = -.greatestFiniteMagnitude

    mutating func reset() {
        consumed = false
        lastEventTime = -.greatestFiniteMagnitude
    }

    /// 返回 +1/-1 表示这一档的方向，nil 表示这次事件被吞掉
    mutating func step(now: TimeInterval, phaseBegan: Bool, delta: CGFloat) -> CGFloat? {
        guard abs(delta) > 0.2 else { return nil }
        let isNewGesture = phaseBegan || now - lastEventTime > Self.idleGap
        lastEventTime = now
        if isNewGesture { consumed = false }
        guard !consumed else { return nil }
        consumed = true
        return delta > 0 ? 1 : -1
    }
}
```

```swift
    override func scrollWheel(with event: NSEvent) {
        // 一次滑动 = 一档。闸门逻辑在 ScrollStepGate 里，有单测盯着（见 Tests/AnnotationTests）。
        let began = event.phase == .began || event.phase == .mayBegin
        guard let step = scrollGate.step(now: ProcessInfo.processInfo.systemUptime,
                                         phaseBegan: began,
                                         delta: event.scrollingDeltaY) else { return }
        session?.handleScroll(delta: step)
    }
```

## 7. 工具条 T 图标

文件：`looklook/Toolbar/CaptureToolbarPanel.swift`

```swift
        if action == .text {
            button.image = nil
            button.title = "T"
            button.font = .systemFont(ofSize: iconSize * 0.62, weight: .regular)
            button.contentTintColor = Theme.toolbarIconColor
```

## 8. 已知短板（说清楚，不藏）

1. 斜着的文字用鼠标点某个字定位光标不准：原生 `NSTextView` 不认图层旋转，只能靠反旋转判断「点没点在自己身上」。打字、方向键、⌘A、双击编辑都正常。
2. 编辑框里的文字比预览里低约 1pt：`NSTextView` 排版带行首 leading，`NSString.draw` 也带，但两者取整差一点。肉眼不可见，不影响位置稳定性。
3. 手动定宽（拉左右边中）后再输入，框不再缩回包字，要恢得拖回很窄或删掉重输。
