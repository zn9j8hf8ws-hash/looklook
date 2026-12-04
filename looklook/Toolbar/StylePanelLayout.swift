import CoreGraphics

/// 样式面板的落位。和 ToolbarLayout 一样是纯几何，可被单元测试覆盖。
///
/// 存在的理由：工具条在选区下方时，面板挂在按钮下方天经地义；
/// 但选区贴着屏幕底部时工具条会翻到选区上方，面板再"挂按钮下方"就压在选区里了。
/// 200×200 这种小选区被压掉一半，等于没法看自己画的东西。
enum StylePanelLayout {

    static let gap: CGFloat = 6
    static let margin: CGFloat = 8

    /// - Parameters:
    ///   - size: 面板尺寸
    ///   - anchor: 工具条按钮在屏幕上的矩形（AppKit 坐标）
    ///   - selection: 选区（AppKit 坐标）；传 nil 表示不需要避让
    ///   - screen: 可用屏幕（AppKit 坐标）
    static func origin(size: CGSize,
                       anchor: CGRect,
                       selection: CGRect?,
                       toolbar: CGRect? = nil,
                       screen: CGRect) -> CGPoint {
        // 顺序即优先级：先贴选区下沿，再贴工具条下沿，再考虑上方；
        // 每一档都要同时避开选区和工具条，否则小选区会被面板压掉半边
        var candidates: [CGPoint] = []
        if let selection {
            candidates.append(CGPoint(x: selection.minX, y: selection.minY - gap - size.height))
        }
        candidates.append(CGPoint(x: anchor.minX, y: anchor.minY - gap - size.height))
        if let selection {
            candidates.append(CGPoint(x: selection.minX, y: selection.maxY + gap))
        }
        candidates.append(CGPoint(x: anchor.minX, y: anchor.maxY + gap))

        for candidate in candidates {
            let rect = clamp(CGRect(origin: candidate, size: size), screen: screen)
            if let selection, rect.intersects(selection) { continue }
            if let toolbar, rect.intersects(toolbar) { continue }
            return rect.origin
        }

        // 都不行：取和选区重叠面积最小的那个，再夹回屏幕
        guard let selection else { return clamp(CGRect(origin: candidates[0], size: size), screen: screen).origin }

        var best = clamp(CGRect(origin: candidates[0], size: size), screen: screen)
        for candidate in candidates.dropFirst() {
            let rect = clamp(CGRect(origin: candidate, size: size), screen: screen)
            if overlap(rect, selection) < overlap(best, selection) { best = rect }
        }
        return best.origin
    }

    static func clamp(_ rect: CGRect, screen: CGRect) -> CGRect {
        var rect = rect
        if rect.maxX > screen.maxX - margin { rect.origin.x = screen.maxX - margin - rect.width }
        if rect.minX < screen.minX + margin { rect.origin.x = screen.minX + margin }
        if rect.maxY > screen.maxY - margin { rect.origin.y = screen.maxY - margin - rect.height }
        if rect.minY < screen.minY + margin { rect.origin.y = screen.minY + margin }
        return rect
    }

    private static func overlap(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let hit = lhs.intersection(rhs)
        return hit.isNull ? 0 : hit.width * hit.height
    }
}
