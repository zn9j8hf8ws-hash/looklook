# 文本标注：重构后的实现全貌

> 本次按「统一排版」重构后的真实代码（直接抽取，未改写）。
> 目标：测量 / 编辑 / 预览 / 导出 共用同一套 TextKit 排版，框尺寸永远由排版结果派生。

## 0. 架构

```
TextMetrics        只提供字体 / 段落 / 属性（不再自己量文字）
        ↓
TextLayoutEngine   唯一的排版实现：measure() 与 draw()，TextKit 1 的 NSLayoutManager
        ↑            ↑                    ↑
  NSTextView      预览绘制            导出渲染
 （编辑，容器宽度=排版宽度）  （局部翻成 y 向下）   （局部翻成 y 向下，按 scale）
        ↓
AnnotationObject.rect  宽度模式决定：autoWidth 跟字走 / fixedWidth 定宽换行
```

关键不变式：
1. `rect.maxY`（画布 y 向下时是 minY）= 文字顶边；四条路径都从顶边开始。
2. 任何模块都不得自己量文字，必须调 `TextLayoutEngine.measure`。
3. 编辑框宽度 = 排版宽度（定宽模式）或 排版宽度 + 2pt 光标余量（自动模式），没有 60/120 这类魔法值。

---

## 1. TextLayout.swift（排版引擎 + 宽度模式，全文）

```swift
import AppKit

/// 文本框宽度模式。
///
/// 之前用 `textAutoSize: Bool`，导致「自动」「手动」「对象实际尺寸」三者互相覆盖。
/// 现在语义唯一：要么跟着文字长，要么固定成用户拉的宽度。
enum TextLayoutMode: Equatable, Codable {
    case autoWidth
    case fixedWidth(CGFloat)

    var fixedWidth: CGFloat? {
        if case let .fixedWidth(width) = self { return width }
        return nil
    }

    var isAuto: Bool { fixedWidth == nil }
}

/// 唯一的文字排版实现（TextKit 1 布局管理器）。
///
/// 测量、屏幕预览、导出三处都调这里，用的都是 NSLayoutManager 的真实排版结果，
/// 不再出现「boundingRect 量、NSString.draw 画、NSTextView 排」三套结果不一致。
enum TextLayoutEngine {

    /// 只用于给光标和斜体留一点余量，不参与排版宽度
    static let widthSlack: CGFloat = 1

    /// 单行行高（空文本也要占一行）
    static func lineHeight(for style: AnnotationStyle) -> CGFloat {
        let font = TextMetrics.font(for: style)
        return ceil(font.ascender - font.descender + font.leading)
    }

    /// 文字在给定模式下占的尺寸。`fixedWidth` 时宽度就是设定值，高度随换行增长。
    static func measure(text: String, style: AnnotationStyle, mode: TextLayoutMode) -> CGSize {
        let fixed = mode.fixedWidth
        let sample = text.isEmpty ? "国" : text
        let storage = NSTextStorage(attributedString: NSAttributedString(string: sample,
                                                                        attributes: TextMetrics.attributes(for: style)))
        let container = makeContainer(width: fixed)
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var used = manager.usedRect(for: container)
        if manager.extraLineFragmentTextContainer != nil {
            used = used.union(manager.extraLineFragmentRect)
        }
        let height = max(ceil(used.height), lineHeight(for: style))
        if text.isEmpty {
            return CGSize(width: fixed ?? 0, height: height)
        }
        let width = fixed ?? (ceil(used.width) + widthSlack)
        return CGSize(width: max(width, 1), height: height)
    }

    /// 在「原点左上、y 向下」的上下文里，从 topLeft 开始画。
    /// 调用方负责把上下文摆成这样（预览翻转视图局部、导出翻转位图局部）。
    static func draw(text: String,
                     style: AnnotationStyle,
                     mode: TextLayoutMode,
                     topLeft: CGPoint,
                     in context: CGContext,
                     scale: CGFloat = 1) {
        guard !text.isEmpty else { return }
        let storage = NSTextStorage(attributedString: NSAttributedString(string: text,
                                                                        attributes: TextMetrics.attributes(for: style, scale: scale)))
        let container = makeContainer(width: mode.fixedWidth.map { $0 * scale })
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        manager.drawGlyphs(forGlyphRange: NSRange(location: 0, length: storage.length), at: topLeft)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func makeContainer(width: CGFloat?) -> NSTextContainer {
        let container = NSTextContainer(size: CGSize(width: width ?? .greatestFiniteMagnitude,
                                                     height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        return container
    }
}
```

## 2. TextMetrics.swift（纯属性来源，全文）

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

    /// 注意：尺寸一律走 `TextLayoutEngine.measure`（TextKit 真实排版）。
    /// 这里只提供字体/段落/属性，不再自己量文字，避免出现第二套口径。
}
```

## 3. 对象模型：layoutMode

```swift
    /// 文字宽度模式：.autoWidth 跟着文字长；.fixedWidth(w) 固定宽度并换行
    var layoutMode: TextLayoutMode = .autoWidth

    init(id: UUID = UUID(),
         tool: AnnotationTool,
         rect: CGRect,
         points: [CGPoint] = [],
         text: String? = nil,
         style: AnnotationStyle,
         rotation: CGFloat = 0,
         layoutMode: TextLayoutMode = .autoWidth) {
        self.id = id
        self.tool = tool
        self.rect = rect
        self.points = points
        self.text = text
        self.style = style
        self.rotation = rotation
        self.layoutMode = layoutMode
    }

```

## 4. 预览绘制

```swift
    private static func drawText(_ object: AnnotationObject, in rect: CGRect) {
        let text = object.text ?? ""
        guard !text.isEmpty else { return }
        if let background = object.style.textBackground {
            nsColor(background).setFill()
            rect.fill()
        }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // 视图 y 向上，局部翻成「顶边原点、y 向下」交给统一排版，和导出走同一条路径
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        TextLayoutEngine.draw(text: text,
                              style: object.style,
                              mode: object.layoutMode,
                              topLeft: .zero,
                              in: context)
        context.restoreGState()
    }
```

## 5. 导出渲染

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

        // 位图 y 向上：从框顶边起，局部翻成 y 向下，交给与预览/测量同一个排版引擎
        context.saveGState()
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        TextLayoutEngine.draw(text: text,
                              style: object.style,
                              mode: object.layoutMode,
                              topLeft: .zero,
                              in: context,
                              scale: scale)
        context.restoreGState()
    }
```

## 6. 覆盖层：编辑框生命周期

### 6.1 打开编辑框

```swift
    func beginTextEditing(objectID: UUID, canvasRect: CGRect) {
        endTextEditing(commit: true)
        guard let session,
              let object = session.document.objects.first(where: { $0.id == objectID }) else { return }

        let rect = AnnotationPreviewDrawer.viewRect(object.rect, canvasOrigin: canvasOrigin)
        let size = TextLayoutEngine.measure(text: object.text ?? "",
                                            style: object.style,
                                            mode: object.layoutMode)
        let editorFrame = CGRect(x: rect.minX,
                                 y: rect.maxY - size.height,
                                 width: max(size.width, 1) + (object.layoutMode.isAuto ? 2 : 0),
                                 height: size.height)

        let editor = makeEditor(object: object, frame: editorFrame)
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        textEditor = editor
        editingObjectID = objectID
        textDidChange(editor.string, objectID: objectID)
    }

    private func makeEditor(object: AnnotationObject, frame: CGRect) -> AnnotationTextView {
        let editor = AnnotationTextView(frame: frame)
        let attributes = TextMetrics.attributes(for: object.style)
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isEditable = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        // 容器宽度就是排版宽度：自动模式下不限（不换行），定宽模式下等于用户拉的宽度
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = CGSize(width: object.layoutMode.fixedWidth ?? 1_000_000,
                                                     height: 1_000_000)
        editor.textContainerInset = .zero
        editor.typingAttributes = attributes
        editor.defaultParagraphStyle = TextMetrics.paragraph(for: object.style)
        editor.alignment = TextMetrics.paragraph(for: object.style).alignment
        editor.textStorage?.setAttributedString(NSAttributedString(string: object.text ?? "",
                                                                   attributes: attributes))
        editor.font = TextMetrics.font(for: object.style)
        editor.textColor = NSColor(srgbRed: CGFloat(object.style.color.red),
                                   green: CGFloat(object.style.color.green),
                                   blue: CGFloat(object.style.color.blue),
                                   alpha: 1)
        editor.onTextChanged = { [weak self] text in
            self?.textDidChange(text, objectID: object.id)
        }
        editor.onFinish = { [weak self] in self?.endTextEditing(commit: true) }
        return editor
    }
```

### 6.2 输入即量（能长能缩）

```swift
    /// 输入即量尺寸：宽高都来自统一排版；删除文字也会缩回去（用户 2026-12-04）
    private func textDidChange(_ text: String, objectID: UUID) {
        guard let session,
              let editor = textEditor,
              var object = session.document.objects.first(where: { $0.id == objectID }) else { return }
        let size = TextLayoutEngine.measure(text: text, style: object.style, mode: object.layoutMode)
        session.resizeTextObject(id: objectID, to: CGSize(width: max(size.width, 1),
                                                          height: max(size.height, 1)))
        object.rect.size = CGSize(width: max(size.width, 1), height: max(size.height, 1))

        var frame = CGRect(x: editor.frame.minX,
                           y: editor.frame.maxY - size.height,
                           width: max(size.width, 1) + (object.layoutMode.isAuto ? 2 : 0),
                           height: size.height)
        if let fixed = object.layoutMode.fixedWidth { frame.size.width = fixed }
        editor.frame = frame
        session.ensureStylePanelVisible()
        needsDisplay = true
    }
```

### 6.3 样式同步（整段 + 光标 + 段落）

```swift
    /// 样式面板改字号/字体/颜色/粗斜体/对齐时，整段文字、光标输入属性、段落样式一起同步
    func applyStyleToEditor(_ style: AnnotationStyle) {
        guard let editor = textEditor, let id = editingObjectID else { return }
        let attributes = TextMetrics.attributes(for: style)
        let paragraph = TextMetrics.paragraph(for: style)
        editor.typingAttributes = attributes
        editor.defaultParagraphStyle = paragraph
        editor.alignment = paragraph.alignment
        if let storage = editor.textStorage {
            storage.beginEditing()
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
        }
        editor.font = TextMetrics.font(for: style)
        editor.textColor = NSColor(srgbRed: CGFloat(style.color.red),
                                   green: CGFloat(style.color.green),
                                   blue: CGFloat(style.color.blue),
                                   alpha: 1)
        textDidChange(editor.string, objectID: id)
    }
```

### 6.4 结束编辑 / 编辑态画框

```swift
    func endTextEditing(commit: Bool) {
        guard let editor = textEditor else { return }
        let text = editor.string
        let id = editingObjectID
        textEditor = nil
        editingObjectID = nil
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        if let id, commit {
            session?.commitText(objectID: id, text: text)
        }
        needsDisplay = true
    }
```

```swift
    /// 编辑中的文字：细蓝框 + 四角小方点 + 旋转柄，框子随文字尺寸走
    private func drawEditingFrame(_ object: AnnotationObject) {
        // 编辑期间输入框是正的（原生 NSTextView 不能旋转），框也按未旋转画，避免框斜字正
        let corners = unrotatedCornerPoints(object)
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

### 6.5 原生输入框

```swift
/// 覆盖层里的原生文字输入框：无背景、Esc 结束编辑（保留内容）、⌘Return 结束编辑、Return 换行。
final class AnnotationTextView: NSTextView {

    var onFinish: (() -> Void)?
    var onTextChanged: ((String) -> Void)?

    override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
    }

    override func keyDown(with event: NSEvent) {
        // Esc / ⌘Return = 结束编辑并保留内容；Enter 走默认换行
        if event.keyCode == 53 {
            onFinish?()
            return
        }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onFinish?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onFinish?()
    }
}
```

## 7. 交互层

### 7.1 点击优先级（文本工具）

```swift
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
```

### 7.2 新建文字

```swift
        case .text:
            // 画布 y 向下，点击点就是文字左上角；初始只有一行高，宽度跟着第一个字符长
            let height = TextLayoutEngine.lineHeight(for: style)
            object = AnnotationObject(tool: .text,
                                      rect: clampToCanvas(CGRect(x: canvas.x, y: canvas.y, width: 1, height: height)),
                                      text: "",
                                      style: style,
                                      layoutMode: .autoWidth)
```

### 7.3 拖动缩放（定宽 / 等比）

```swift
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
```

### 7.4 提交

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
        object.rect.size = TextLayoutEngine.measure(text: text, style: object.style, mode: object.layoutMode)
        document.update(object)
        // 用户 2026-12-04：输完一个继续点空白还能接着输，不要自动跳回选择工具
        document.select(nil)
        currentTool = .text
        refreshToolbarState()
        refresh()
        showStylePanel()
    }
```

## 8. 验收测试（56 项中的文字相关）

- `TextLayoutEngineTests`：自动宽随字增减、空文本一行高、定宽宽度不变且换行变高、换行加行、字号/粗体影响尺寸、切模式不丢字
- `TextEditorLayoutParityTests`：真实 `NSTextView` 的 `usedRect` 与引擎测量一致（自动宽 / 定宽 / 多行）
- `--selftest-annotate`：墨迹在框内、框高翻倍墨迹不动、**预览与导出墨迹包围盒一致**
- `ScrollStepGateTests`：一次滑动一档、连续五次手势五次一档、惯性不吃档、鼠标一格一档

## 9. 与上一版的差别（为什么这次不是打补丁）

| 项 | 上一版 | 现在 |
| --- | --- | --- |
| 测量 | `boundingRect` | `NSLayoutManager.usedRect` |
| 预览 | `NSString.draw(in:)` | 同一 `NSLayoutManager.drawGlyphs` |
| 导出 | `NSAttributedString.draw(with:)` | 同一 `NSLayoutManager.drawGlyphs` |
| 编辑框宽度 | `+60` / `min 120` 魔法值 | 排版宽度（+2pt 仅光标余量） |
| 删除文字 | 框只增不减 | 每次输入都重新排版，能缩 |
| 宽度模式 | `textAutoSize: Bool` | `TextLayoutMode.autoWidth / .fixedWidth(w)` |
| 旋转后编辑 | layer 旋转 + 正负角度试命中 | 编辑态不旋转，单一定义，无双角度试探 |
