import AppKit

/// `--selftest-theme`：把设计令牌画成一张对照板，浅色/深色各出一张。
///
/// 只用于验收"这套令牌长什么样"，不参与运行。改了令牌就重跑这张图，避免口头描述色值。
@MainActor
enum ThemeSheetSelfTest {

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let view = ThemeSheetView(frame: CGRect(x: 0, y: 0, width: 900, height: 780))
        let ok = SelfTestShot.view(view, to: dir.appendingPathComponent("theme-sheet.png"))
        print(ok ? "theme-selftest: PASS" : "theme-selftest: FAIL")
        return ok ? 0 : 1
    }
}

private final class ThemeSheetView: NSView {

    override var isFlipped: Bool { true }

    private var cursorY: CGFloat = 0

    private func text(_ string: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        (string as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
    }

    /// 画一行标题并把光标往下推
    private func heading(_ string: String, advance: CGFloat) {
        text(string, Theme.Typography.section, Theme.Palette.textPrimary, x: 24, y: cursorY)
        cursorY += advance
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.Palette.background.setFill()
        bounds.fill()

        let left: CGFloat = 24
        let width = bounds.width
        cursorY = 22

        text("looklook 设计令牌", Theme.Typography.title, Theme.Palette.textPrimary, x: left, y: cursorY)
        cursorY += 24
        text("浅色 / 深色各出一张；色块直接取令牌，不写死字面量", Theme.Typography.caption,
             Theme.Palette.textSecondary, x: left, y: cursorY)
        cursorY += 26

        // 颜色
        heading("颜色", advance: 24)
        let swatches: [(String, NSColor)] = [
            ("accent", Theme.Palette.accent),
            ("accentSoft", Theme.Palette.accentSoft),
            ("background", Theme.Palette.background),
            ("surface", Theme.Palette.surface),
            ("elevated", Theme.Palette.elevated),
            ("border", Theme.Palette.border),
            ("separator", Theme.Palette.separator),
            ("success", Theme.Palette.success),
            ("warning", Theme.Palette.warning),
            ("error", Theme.Palette.error)
        ]
        var x = left
        let swatchSize = CGSize(width: 78, height: 40)
        for (name, color) in swatches {
            let rect = CGRect(origin: CGPoint(x: x, y: cursorY), size: swatchSize)
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: Theme.Radius.control, yRadius: Theme.Radius.control).fill()
            Theme.Palette.border.setStroke()
            let stroke = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                      xRadius: Theme.Radius.control, yRadius: Theme.Radius.control)
            stroke.lineWidth = 1
            stroke.stroke()
            text(name, Theme.Typography.caption, Theme.Palette.textSecondary,
                 x: x, y: cursorY + swatchSize.height + 4)
            x += swatchSize.width + 10
            if x > width - swatchSize.width - 10 { x = left; cursorY += swatchSize.height + 24 }
        }
        cursorY += swatchSize.height + 30

        // 文字
        heading("文字层级", advance: 24)
        let lines: [(String, NSFont, NSColor)] = [
            ("title 15 semibold —— 设置页标题", Theme.Typography.title, Theme.Palette.textPrimary),
            ("section 13 semibold —— 分组标题", Theme.Typography.section, Theme.Palette.textPrimary),
            ("body 13 regular —— 正文与设置行", Theme.Typography.body, Theme.Palette.textPrimary),
            ("caption 11 regular —— 说明与辅助信息", Theme.Typography.caption, Theme.Palette.textSecondary),
            ("00:12 —— timer 17 semibold 等宽数字", Theme.Typography.timer, Theme.Palette.textPrimary)
        ]
        for (string, font, color) in lines {
            text(string, font, color, x: left, y: cursorY)
            cursorY += font.pointSize + 10
        }
        cursorY += 6

        // 间距
        heading("间距（4 / 8 / 12 / 16 / 20 / 24）", advance: 22)
        let steps: [(String, CGFloat)] = [("xs", Theme.Spacing.xs), ("s", Theme.Spacing.s),
                                          ("m", Theme.Spacing.m), ("l", Theme.Spacing.l),
                                          ("xl", Theme.Spacing.xl), ("xxl", Theme.Spacing.xxl)]
        var spacingX = left
        for (name, value) in steps {
            Theme.Palette.accent.setFill()
            NSBezierPath(roundedRect: CGRect(x: spacingX, y: cursorY, width: value * 3, height: 12),
                         xRadius: 3, yRadius: 3).fill()
            text("\(name) \(Int(value))", Theme.Typography.caption, Theme.Palette.textSecondary,
                 x: spacingX, y: cursorY + 16)
            spacingX += value * 3 + 26
        }
        cursorY += 48

        // 圆角
        heading("圆角（control 6 / toolbar 10 / panel 10）", advance: 22)
        var radiusX = left
        for (name, radius) in [("control", Theme.Radius.control), ("toolbar", Theme.Radius.toolbar),
                               ("panel", Theme.Radius.panel)] {
            Theme.Palette.surface.setFill()
            let rect = CGRect(x: radiusX, y: cursorY, width: 96, height: 40)
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            Theme.Palette.border.setStroke()
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                    xRadius: radius, yRadius: radius)
            path.lineWidth = 1
            path.stroke()
            text(name, Theme.Typography.caption, Theme.Palette.textSecondary,
                 x: radiusX, y: cursorY + 44)
            radiusX += 112
        }
        cursorY += 70

        // 状态
        heading("状态填充（hover 8% / pressed 14% / disabled 35%）", advance: 22)
        var stateX = left
        for (name, alpha) in [("hover", Theme.State.hoverFillAlpha),
                              ("pressed", Theme.State.pressedFillAlpha),
                              ("disabled", Theme.State.disabledAlpha)] {
            Theme.Palette.textPrimary.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: CGRect(x: stateX, y: cursorY, width: 96, height: 36),
                         xRadius: Theme.Radius.control, yRadius: Theme.Radius.control).fill()
            text(name, Theme.Typography.caption, Theme.Palette.textSecondary,
                 x: stateX, y: cursorY + 42)
            stateX += 112
        }
        cursorY += 62

        // 组件度量
        heading("组件度量（工具条 44 / 样式面板 64）", advance: 20)
        let metrics: [(String, CGFloat)] = [("toolbar 44", Theme.Metrics.toolbarHeight),
                                            ("stylePanel 64", Theme.Metrics.stylePanelHeight)]
        var metricX = left
        for (name, value) in metrics {
            Theme.Palette.accentSoft.setFill()
            NSBezierPath(roundedRect: CGRect(x: metricX, y: cursorY, width: value * 1.6, height: 18),
                         xRadius: 4, yRadius: 4).fill()
            Theme.Palette.accent.setStroke()
            let outline = NSBezierPath(roundedRect: CGRect(x: metricX, y: cursorY, width: value * 1.6, height: 18),
                                       xRadius: 4, yRadius: 4)
            outline.lineWidth = 1
            outline.stroke()
            text(name, Theme.Typography.caption, Theme.Palette.textSecondary,
                 x: metricX, y: cursorY + 22)
            metricX += value * 1.6 + 24
        }
        cursorY += 44

    }
}
