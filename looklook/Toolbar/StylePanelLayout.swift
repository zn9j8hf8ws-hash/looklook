import CoreGraphics

/// 二级样式条的位置：只负责「贴着同一侧放」。
/// 翻不翻到上方由 ToolbarLayout 统一决定（含二级条高度），二级条自己不再翻边——
/// 否则会出现「工具条在下面、二级条跑到上面」的错位。
enum StylePanelLayout {

    static let gap: CGFloat = 6
    static let margin: CGFloat = 8

    /// - Parameters:
    ///   - size: 面板尺寸
    ///   - anchor: 工具条按钮在屏幕上的矩形（AppKit 坐标），只用来对齐 x
    ///   - reference: 贴着谁——工具条优先，没有工具条就贴选区
    ///   - screen: 可用屏幕（AppKit 坐标）
    ///   - side: 上层统一决定，二级条永远跟工具条同侧
    static func origin(size: CGSize,
                       anchor: CGRect,
                       reference: CGRect,
                       screen: CGRect,
                       side: PanelSide) -> CGPoint {
        var x = anchor.minX
        let y: CGFloat
        switch side {
        case .below: y = reference.minY - gap - size.height
        case .above: y = reference.maxY + gap
        }
        if x + size.width > screen.maxX - margin { x = screen.maxX - margin - size.width }
        if x < screen.minX + margin { x = screen.minX + margin }

        return clamp(CGRect(x: x, y: y, width: size.width, height: size.height), screen: screen).origin
    }

    static func clamp(_ rect: CGRect, screen: CGRect) -> CGRect {
        var rect = rect
        if rect.maxX > screen.maxX - margin { rect.origin.x = screen.maxX - margin - rect.width }
        if rect.minX < screen.minX + margin { rect.origin.x = screen.minX + margin }
        if rect.maxY > screen.maxY - margin { rect.origin.y = screen.maxY - margin - rect.height }
        if rect.minY < screen.minY + margin { rect.origin.y = screen.minY + margin }
        return rect
    }
}
