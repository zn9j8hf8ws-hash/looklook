import AppKit

/// 玻璃浓度换算：强度 0…1，0.5 为默认外观。
/// 单独抽出来是为了能单测「默认值不变样」，避免调滑杆时把基准审美改掉。
enum GlassTone {
    /// - Parameter sheenBase: 浅底顶纱基数（设置里的「浅底玻璃浓度」），默认 0.06 = 定稿外观
    static func glazeAlphas(isDark: Bool, intensity: Double,
                            sheenBase: Double = 0.06) -> (top: Double, mid: Double, bottom: Double) {
        let s = max(0, min(1, intensity))
        if isDark {
            return (0.03 + 0.14 * s, 0.02 + 0.06 * s, 0.01 + 0.02 * s)
        }
        let base = max(0, min(0.30, sheenBase))
        return (base + 0.40 * s, 0.02 + 0.16 * s, 0.01 + 0.06 * s)
    }

    static func innerShadeAlpha(isDark: Bool, intensity: Double) -> Double {
        let s = max(0, min(1, intensity))
        return isDark ? 0.06 + 0.20 * s : 0.01 + 0.08 * s
    }

    /// 深色外观压在模糊底上的烟熏纱：强度越高越不透明，白图标才立得住
    static func tintAlpha(isDark: Bool, intensity: Double) -> Double {
        guard isDark else { return 0 }
        let s = max(0, min(1, intensity))
        return 0.26 + 0.40 * s
    }
}

/// 「液态玻璃」浮层（macOS 15 没有 Liquid Glass 接口，这里用视觉特效 + 纱层 + 渐变高光模拟）。
///
/// 组成：背后高斯模糊 → 半透明染色纱 → 顶部斜向光泽 → 极细渐变描边；
/// 外面单独一层柔和投影，负责"浮起来"的立体感。不做镜面反射，只保留通透与边缘张力。
final class ToolbarGlassView: NSView {

    private let effect = NSVisualEffectView()
    /// 冻结画面的模糊拷贝：有它就用它当底（真通透），没有才退回系统材质。
    /// 用 NSImageView 而不是 layer.contents，是因为离屏自检走的是 drawRect，
    /// 只有真正绘制出来的内容才截得到——否则自检图里玻璃永远是一块灰。
    private let backdrop = NSImageView()
    /// 中层：整块从上到下渐隐的光泽，模拟光打在曲面玻璃上（用视图承载，图层顺序才可控）
    /// 深色模式的烟熏纱：模糊底是屏幕原样（多半是浅色页面），不压一层暗就变白玻璃配白图标
    private let tintView = NSView()
    private let glazeView = NSView()
    private let glaze = CAGradientLayer()
    /// 「减弱透明」时压在玻璃上的实底纱：保留背后的模糊，只加约 30% 的底，不是换成灰块
    private let veilView = NSView()
    /// 底部内阴影：玻璃是块有厚度的板，底缘要压一点暗，否则在纯白界面上就是一条白带
    private let innerShade = CAGradientLayer()
    /// 浅底兜底：中暗底片上按亮度补一层 0…0.16 的冷白纱，避免直接压成黑块
    private let floorView = NSView()
    private let borderView: ToolbarGlassBorderView

    private let radius: CGFloat
    private let material: NSVisualEffectView.Material
    private var intensity: Double = SettingsStore.shared.settings.toolbar.glassIntensity
    /// 三处玻璃微调（设置页可改，改完即时重绘）
    private var lightSheen: Double { SettingsStore.shared.settings.toolbar.effectiveLightSheen }
    private var darkSmoke: Double { SettingsStore.shared.settings.toolbar.effectiveDarkSmoke }
    private var floorVeilMax: Double { SettingsStore.shared.settings.toolbar.effectiveFloorVeil }
    /// 当前底片是否判定为"深底"：每条工具条各判各的，
    /// 主条压黑、副条压白是完全正常的情况，共用一份判定必然让其中一条错
    private var toneDark = false
    /// 各自的滞回闸门，互不影响
    private var gate = BackdropToneGate()
    /// 判定变化时回调给宿主（工具条据此切图标/分隔线/胶囊的明暗）
    var onToneResolved: ((Bool) -> Void)?
    /// 最近一次量到的底片亮度，兜底白纱按它算
    private var backdropLuminance: Double = 255

    init(frame: NSRect, radius: CGFloat, material: NSVisualEffectView.Material) {
        self.radius = radius
        self.material = material
        self.borderView = ToolbarGlassBorderView(radius: radius)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true

        effect.material = material
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        addSubview(effect)

        backdrop.imageScaling = .scaleAxesIndependently
        backdrop.imageAlignment = .alignCenter
        backdrop.isHidden = true
        addSubview(backdrop)

        tintView.wantsLayer = true
        tintView.isHidden = true
        addSubview(tintView)

        // 中层光泽：左上受光、右下收敛，和设置窗的 135° 微渐变同一套光照方向。
        // 竖条上曾经是"顶亮到底淡"，换成对角后整块玻璃才有受光面/背光面，不像一条白带
        glazeView.wantsLayer = true
        glaze.locations = [0, 0.55, 1]
        glaze.startPoint = CGPoint(x: 0.0, y: 1.0)
        glaze.endPoint = CGPoint(x: 1.0, y: 0.0)
        glazeView.layer?.addSublayer(glaze)
        glazeView.layer?.addSublayer(innerShade)
        innerShade.locations = [0, 0.55, 1]
        innerShade.startPoint = CGPoint(x: 0.5, y: 0.0)
        innerShade.endPoint = CGPoint(x: 0.5, y: 1.0)
        glazeView.isHidden = true      // 没有模糊底时，系统材质本身就是一层纱，不再叠光泽
        addSubview(glazeView)

        floorView.wantsLayer = true
        floorView.isHidden = true
        addSubview(floorView)

        veilView.wantsLayer = true
        veilView.isHidden = true
        addSubview(veilView)

        borderView.autoresizingMask = [.width, .height]
        addSubview(borderView)

        refreshAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: .looklookSettingsChanged, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// 设置里拖动「玻璃强度」或改「减弱透明」：不用重开截图，现有浮层立即跟着变
    @objc private func settingsChanged() {
        let next = SettingsStore.shared.settings.toolbar.glassIntensity
        intensity = next
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layout() {
        super.layout()
        effect.frame = bounds
        backdrop.frame = bounds
        tintView.frame = bounds
        glazeView.frame = bounds
        floorView.frame = bounds
        veilView.frame = bounds
        borderView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glaze.frame = glazeView.bounds
        innerShade.frame = glazeView.bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// 铺一张模糊过的画面当玻璃底。传 nil 退回系统材质。
    func applyBackdrop(_ image: NSImage?) {
        if let image {
            backdropLuminance = ToolbarBackdrop.meanLuminance(of: image)
            toneDark = gate.resolve(luminance: backdropLuminance)
            backdrop.image = image
            backdrop.isHidden = false
            effect.isHidden = true
            glazeView.isHidden = false
        } else {
            toneDark = isDark
            backdropLuminance = isDark ? 0 : 255
            backdrop.image = nil
            backdrop.isHidden = true
            effect.isHidden = false
            glazeView.isHidden = true
        }
        refreshAppearance()
        onToneResolved?(toneDark)
    }

    /// 离屏自检用：窗口后模糊在离屏位图里取不到，改成"窗口内"才能看到背后的彩页
    func useWithinWindowBlendingForPreview() {
        effect.blendingMode = .withinWindow
    }

    private func refreshAppearance() {
        // 有底片时以「底片判定的明暗」为准；没有底片（退回系统材质）时才看 App 外观
        let darkBackdrop = !backdrop.isHidden && toneDark
        let systemDark = backdrop.isHidden && isDark
        let dark = darkBackdrop || systemDark
        let tone = GlassTone.glazeAlphas(isDark: systemDark, intensity: intensity, sheenBase: lightSheen)

        if darkBackdrop {
            // 深底套件：烟熏压暗 + 克制的顶光，白图标才立得住
            tintView.layer?.backgroundColor = ToolbarTone.smoke
                .withAlphaComponent(CGFloat(darkSmoke)).cgColor
            tintView.isHidden = false
            glaze.colors = [
                NSColor.white.withAlphaComponent(ToolbarTone.sheenTop).cgColor,
                NSColor.white.withAlphaComponent(ToolbarTone.sheenTop * 0.5).cgColor,
                NSColor.white.withAlphaComponent(ToolbarTone.sheenBottom).cgColor
            ]
            // 深底上不再加底部内阴影，否则底缘会糊成一条黑边
            innerShade.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.clear.cgColor]
            floorView.isHidden = true
        } else if systemDark {
            tintView.layer?.backgroundColor = NSColor.black
                .withAlphaComponent(GlassTone.tintAlpha(isDark: true, intensity: intensity)).cgColor
            tintView.isHidden = !(systemDark && !backdrop.isHidden)
            glaze.colors = [
                NSColor.white.withAlphaComponent(tone.top).cgColor,
                NSColor.white.withAlphaComponent(tone.mid).cgColor,
                NSColor.white.withAlphaComponent(tone.bottom).cgColor
            ]
            let shade = GlassTone.innerShadeAlpha(isDark: true, intensity: intensity)
            innerShade.colors = [
                NSColor.black.withAlphaComponent(shade).cgColor,
                NSColor.clear.cgColor,
                NSColor.clear.cgColor
            ]
            floorView.isHidden = true
        } else {
            tintView.isHidden = true
            // 顶亮底淡：默认强度（0.5）与改造前完全一致，滑杆只是在这个基准上加减
            // 尾部掺一点冷灰（242,245,250）：纯白收到尾巴上会发闷，冷调才有玻璃的"凉感"
            let sheenEnd = NSColor(srgbRed: 242 / 255, green: 245 / 255, blue: 250 / 255, alpha: 1)
            glaze.colors = [
                NSColor.white.withAlphaComponent(tone.top).cgColor,
                NSColor.white.withAlphaComponent(tone.mid).cgColor,
                sheenEnd.withAlphaComponent(tone.bottom).cgColor
            ]
            let shade = GlassTone.innerShadeAlpha(isDark: false, intensity: intensity)
            innerShade.colors = [
                NSColor.black.withAlphaComponent(shade).cgColor,
                NSColor.clear.cgColor,
                NSColor.clear.cgColor
            ]
            // 浅底兜底：中暗背景补一层冷白纱，亮度 160 以上完全不介入
            let floor = backdrop.isHidden ? 0 : ToolbarTone.veilAlpha(for: backdropLuminance, max: floorVeilMax)
            floorView.isHidden = floor <= 0
            floorView.layer?.backgroundColor = ToolbarTone.veilColor.withAlphaComponent(floor).cgColor
        }

        borderView.isDark = systemDark
        borderView.toneDark = darkBackdrop
        borderView.needsDisplay = true

        // 减弱透明：只在有真模糊底时加纱；没有底（系统材质）再加就成灰块了
        let veil = AppearanceRuntime.veilAlpha
        veilView.isHidden = veil <= 0 || backdrop.isHidden
        veilView.layer?.backgroundColor = (dark ? NSColor.black : NSColor.white)
            .withAlphaComponent(veil).cgColor
    }
}

/// 玻璃边缘：外圈一条极淡的暗线压住轮廓，顶部再叠一道更亮的高光，做出厚度。
final class ToolbarGlassBorderView: NSView {

    var isDark = false
    /// 底片判定为深底：换成深底套件的描边（更弱的高光 + 更重的压边）
    var toneDark = false
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                 xRadius: radius, yRadius: radius)
        let inner = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                                 xRadius: max(0, radius - 1), yRadius: max(0, radius - 1))

        ctx.saveGState()
        ctx.addPath(outer.cgPath)
        ctx.addPath(inner.cgPath)
        ctx.clip(using: .evenOdd)

        // 顶部亮、底部暗的 1pt 渐变环：不用死灰线，玻璃才有厚度而不是画了个框
        let bottom = NSColor.white.withAlphaComponent(
            toneDark ? ToolbarTone.innerBottomDark : (isDark ? 0.06 : 0.30))
        let top = NSColor.white.withAlphaComponent(
            toneDark ? ToolbarTone.innerTopDark : (isDark ? 0.28 : 0.95))
        NSGradient(starting: bottom, ending: top)?.draw(in: bounds, angle: 90)
        ctx.restoreGState()

        // 最外侧冷灰发丝线：白底上咬住边界，不靠投影虚化（设置窗 windowOutline 同色）
        let outline = toneDark
            ? NSColor.black.withAlphaComponent(ToolbarTone.outlineDark)
            : (isDark
               ? NSColor.black.withAlphaComponent(0.40)
               : NSColor(srgbRed: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 0.09))
        outline.setStroke()
        outer.lineWidth = toneDark ? ToolbarTone.outlineDarkWidth : 1
        outer.stroke()
    }
}
