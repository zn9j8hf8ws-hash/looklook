import AppKit

/// 截图界面的视觉常量。颜色对齐用户提供的参考图（2026-12-04）：
/// 蓝色选区边框与锚点、深色尺寸标签、浅色毛玻璃工具条。
enum Theme {

    /// 选区边框 / 锚点主色
    static let selectionBlue = NSColor(srgbRed: 0.184, green: 0.596, blue: 0.965, alpha: 1)

    static let selectionBorderWidth: CGFloat = 1.5
    static let anchorDiameter: CGFloat = 7
    static let anchorStrokeWidth: CGFloat = 1.2

    /// 尺寸标签
    static let labelBackground = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.92)
    static let labelText = NSColor.white
    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    static let labelCornerRadius: CGFloat = 5
    static let labelPadding = NSSize(width: 6, height: 3)

    /// 工具条（对齐参考图：白色不透明浮层、细边、紧凑图标、激活项蓝底白图标）
    static let toolbarCornerRadius: CGFloat = 8
    static let toolbarIconColor = NSColor.labelColor
    static let toolbarSymbolWeight = NSFont.Weight.regular
    static let toolbarSymbolScale: CGFloat = 0.6
    static let toolbarItemSpacing: CGFloat = 2
    static let toolbarDisabledAlpha: CGFloat = 0.28
    static let toolbarActiveIcon = NSColor.white
    static var toolbarBackground: NSColor { NSColor.windowBackgroundColor }
    static var toolbarBorder: NSColor { NSColor.black.withAlphaComponent(0.12) }
    static var panelBackground: NSColor { NSColor.windowBackgroundColor }
}
