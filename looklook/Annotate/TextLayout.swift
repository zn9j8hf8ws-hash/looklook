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
