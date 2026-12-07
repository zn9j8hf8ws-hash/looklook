import CoreGraphics

/// 工具条在屏幕上的落位。纯几何计算，真机不可测，因此全部走单元测试。
/// 工具条与二级条放在选区哪一侧——两者必须同侧，不能一个上一个下
enum PanelSide {
    case below
    case above
}

/// 用户在外观设置里指定的二级条方向；automatic = 按空间自动翻边
enum StyleBarPosition: String {
    case automatic
    case below
    case above

    var side: PanelSide? {
        switch self {
        case .automatic: return nil
        case .below: return .below
        case .above: return .above
        }
    }
}

enum ToolbarLayout {

    static let gap: CGFloat = 8
    static let margin: CGFloat = 8

    /// - Parameters:
    ///   - selection: 选区（quartz 全局点坐标）
    ///   - size: 工具条尺寸（点）
    ///   - screens: 各屏幕的可用区域（quartz 全局点坐标）
    /// - Parameter reserveBelow: 工具条下方还要给二级条留的高度；留不够就整体翻到上方
    /// - Parameter preferred: 用户固定了二级条方向时，工具条必须跟着固定，不再自动翻边
    static func frame(selection: CGRect,
                      size: CGSize,
                      screens: [CGRect],
                      gap: CGFloat = ToolbarLayout.gap,
                      reserveBelow: CGFloat = 0,
                      preferred: StyleBarPosition = .automatic) -> CGRect {
        guard let screen = targetScreen(for: selection, screens: screens) else {
            return CGRect(x: selection.minX, y: selection.maxY + gap, width: size.width, height: size.height)
        }

        // 首选：选区下方、左边缘对齐
        var x = selection.minX
        var y = selection.maxY + gap

        switch preferred {
        case .below:
            y = selection.maxY + gap
        case .above:
            y = selection.minY - gap - size.height
        case .automatic:
            // 下方放不下（含二级条要占的高度）→ 翻到上方
            if y + size.height + reserveBelow > screen.maxY - margin {
                y = selection.minY - gap - size.height
            }
            // 上方也放不下 → 贴选区底部内侧
            if y < screen.minY + margin {
                y = max(screen.minY + margin, min(selection.maxY - gap - size.height, screen.maxY - margin - size.height))
            }
        }
        // 右侧越界 → 右对齐；仍然越界 → 贴左边界
        if x + size.width > screen.maxX - margin {
            x = selection.maxX - size.width
        }
        if x + size.width > screen.maxX - margin {
            x = screen.maxX - margin - size.width
        }
        if x < screen.minX + margin {
            x = screen.minX + margin
        }
        // 最后统一夹回屏幕
        x = min(max(x, screen.minX + margin), max(screen.minX + margin, screen.maxX - margin - size.width))
        y = min(max(y, screen.minY + margin), max(screen.minY + margin, screen.maxY - margin - size.height))

        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// 工具条优先留在选区所在屏幕；跨屏时取交集最大的那块。
    static func targetScreen(for selection: CGRect, screens: [CGRect]) -> CGRect? {
        guard !screens.isEmpty else { return nil }
        let center = CGPoint(x: selection.midX, y: selection.midY)
        if let containing = screens.first(where: { $0.contains(center) }) {
            return containing
        }
        return screens.max { lhs, rhs in
            area(lhs.intersection(selection)) < area(rhs.intersection(selection))
        }
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        guard !rect.isNull else { return 0 }
        return rect.width * rect.height
    }
}
