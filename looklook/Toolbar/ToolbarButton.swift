import AppKit

/// 工具条按钮：四态（悬停 / 按下 / 激活 / 禁用）都在这里，不散落到面板里。
///
/// 用它而不是裸 NSButton，是因为原来只换了 contentTintColor，
/// 悬停与按下完全没有反馈，深色下也看不出边界。
final class ToolbarButton: NSButton {

    /// 当前是否为选中的工具
    var isActiveTool = false {
        didSet { refreshChrome() }
    }

    private var hovering = false
    private var pressing = false
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        refreshChrome()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        pressing = false
        refreshChrome()
    }

    override func mouseDown(with event: NSEvent) {
        pressing = true
        refreshChrome()
        super.mouseDown(with: event)
        pressing = false
        refreshChrome()
    }

    /// 禁用时连悬停都不给，避免"看起来能点"
    override var isEnabled: Bool {
        didSet { refreshChrome() }
    }

    func refreshChrome() {
        guard let layer else { return }
        layer.cornerRadius = Theme.Metrics.barButtonRadius

        if !isEnabled {
            layer.backgroundColor = NSColor.clear.cgColor
            contentTintColor = Theme.Palette.disabledText
            alphaValue = Theme.State.disabledAlpha
            return
        }
        alphaValue = 1

        if isActiveTool {
            // 当前工具已经由左侧选择块用实心蓝表达，这里只做浅蓝底 + 蓝色图标，
            // 避免两块一模一样的实心蓝并排（参考图里内联工具没有第二块实心蓝）
            layer.backgroundColor = Theme.Palette.accent.withAlphaComponent(0.14).cgColor
            contentTintColor = Theme.Palette.accent
        } else if pressing {
            layer.backgroundColor = Theme.Palette.textPrimary
                .withAlphaComponent(Theme.State.pressedFillAlpha).cgColor
            contentTintColor = Theme.Palette.textPrimary
        } else if hovering {
            layer.backgroundColor = Theme.Palette.textPrimary
                .withAlphaComponent(Theme.State.hoverFillAlpha).cgColor
            contentTintColor = Theme.Palette.textPrimary
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            contentTintColor = Theme.Palette.textPrimary
        }
    }
}
