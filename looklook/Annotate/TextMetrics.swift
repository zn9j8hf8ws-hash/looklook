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
