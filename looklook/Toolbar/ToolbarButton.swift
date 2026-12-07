import AppKit

/// 工具条按钮：四态（悬停 / 按下 / 激活 / 禁用）都在这里，不散落到面板里。
///
/// 用它而不是裸 NSButton，是因为原来只换了 contentTintColor，
/// 悬停与按下完全没有反馈，深色下也看不出边界。
final class ToolbarButton: NSButton {

    /// 底片判定为深底：图标与填充改成浅色（不依赖 appearance 解析，动态色在这里会拿到旧值）
    var lightContent = false {
        didSet { refreshChrome() }
    }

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

        let ink = lightContent ? ToolbarTone.inkLight : Theme.Palette.textPrimary
        let fillBase = lightContent ? NSColor.white : Theme.Palette.textPrimary
        if !isEnabled {
            layer.backgroundColor = NSColor.clear.cgColor
            contentTintColor = lightContent ? NSColor.white.withAlphaComponent(0.45) : Theme.Palette.disabledText
            alphaValue = Theme.State.disabledAlpha
            return
        }
        alphaValue = 1

        if isActiveTool {
            // 选中底由工具条上那块滑动的胶囊负责，按钮本身保持透明，避免两层灰叠出色差
            layer.backgroundColor = NSColor.clear.cgColor
            contentTintColor = ink
        } else if pressing {
            layer.backgroundColor = fillBase
                .withAlphaComponent(Theme.State.pressedFillAlpha).cgColor
            contentTintColor = ink
        } else if hovering {
            layer.backgroundColor = fillBase
                .withAlphaComponent(Theme.State.hoverFillAlpha).cgColor
            contentTintColor = ink
        } else {
            layer.backgroundColor = NSColor.clear.cgColor
            contentTintColor = ink
        }
    }
}
