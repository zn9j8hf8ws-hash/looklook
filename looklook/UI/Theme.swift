import AppKit

/// 截图界面的视觉常量。颜色对齐用户提供的参考图（2026-12-04）：
/// 蓝色选区边框与锚点、深色尺寸标签、浅色毛玻璃工具条。
enum Theme {

    /// 选区边框 / 锚点主色。开了「跟随系统强调色」就换成系统色。
    static var selectionBlue: NSColor {
        AppearanceRuntime.followsSystemAccent ? .controlAccentColor : NSColor(srgbRed: 0.184, green: 0.596, blue: 0.965, alpha: 1)
    }

    static let selectionBorderWidth: CGFloat = 1.5
    static let anchorDiameter: CGFloat = 7
    static let anchorStrokeWidth: CGFloat = 1.2

    /// 尺寸标签
    static let labelBackground = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.92)
    static let labelText = NSColor.white
    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    static let labelCornerRadius: CGFloat = 5
    static let labelPadding = NSSize(width: 6, height: 3)

    /// 工具条（对齐 2026-12-06 参考图：白色浮层、细边、稍重的线框图标、选中项浅灰底+墨色图标）
    static let toolbarCornerRadius: CGFloat = 8
    static let toolbarIconColor = NSColor.labelColor
    /// regular 太细，28pt 图标下笔画只有 1.2pt 左右，缩到状态栏大小就糊；medium 接近参考图手感
    static let toolbarSymbolWeight = NSFont.Weight.medium
    /// 符号点数 = 用户设置的图标尺寸 × 该比例。0.571 = 16/28：
    /// 默认 28 时符号 16pt（D-115），设置页 22–36 的滑块仍等比例生效（12.6–20.6pt）
    static let toolbarSymbolScale: CGFloat = 19.0 / 28.0
    static let toolbarItemSpacing: CGFloat = 2
    static let toolbarDisabledAlpha: CGFloat = 0.28
    static let toolbarActiveIcon = NSColor.white
    static var toolbarBackground: NSColor { NSColor.windowBackgroundColor }
    static var toolbarBorder: NSColor { NSColor.black.withAlphaComponent(0.12) }
    static var panelBackground: NSColor { NSColor.windowBackgroundColor }
}

// MARK: - 设计令牌（P1）

/// 统一的标尺。上面的旧常量先原样保留，等各面板逐个迁移过来，避免一次性改所有界面。
///
/// 规则：新代码只引用这里的令牌，不再写字面量；旧代码在对应阶段迁移。
/// 颜色一律走动态色（浅/深各自取值），不写死白或黑。
extension Theme {

    enum Palette {

        /// 主强调色：选区、激活项、主按钮
        static let accent = NSColor(name: "accent") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 0.243, green: 0.639, blue: 0.984, alpha: 1)
                : NSColor(srgbRed: 0.184, green: 0.596, blue: 0.965, alpha: 1)
        }

        /// 激活态实心填充：比 accent 深一档，白图标压上去才能到 4:1 以上
        static let accentFill = NSColor(name: "accentFill") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 0.145, green: 0.522, blue: 0.878, alpha: 1)
                : NSColor(srgbRed: 0.118, green: 0.494, blue: 0.859, alpha: 1)
        }

        /// 工具条选中项：半透明亮白小胶囊 + 极细白边（压在玻璃上，不能用死灰）
        static let toolbarActiveFill = NSColor(name: "toolbarActiveFill") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.18)
                : NSColor.white.withAlphaComponent(0.45)
        }
        static let toolbarActiveBorder = NSColor(name: "toolbarActiveBorder") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.30)
                : NSColor.white.withAlphaComponent(0.60)
        }

        /// 二级条里的"微槽"：极淡的半透明暗色/亮色，让玻璃质感贯穿整条
        static let grooveFill = NSColor(name: "grooveFill") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.08)
                : NSColor.black.withAlphaComponent(0.03)
        }
        /// 形状切换里被选中那一格：比滑块更淡的浅色底托，只用来区分，不抢玻璃
        static let sliderSoftFill = NSColor(name: "sliderSoftFill") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.white.withAlphaComponent(0.22)
        }
        /// 二级条里的选中滑块：半透明亮白玻璃
        static let sliderFill = NSColor(name: "sliderFill") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.22)
                : NSColor.white.withAlphaComponent(0.55)
        }

        /// 强调色的低透明填充（激活背景、选中行）
        static let accentSoft = NSColor(name: "accentSoft") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 0.243, green: 0.639, blue: 0.984, alpha: 0.22)
                : NSColor(srgbRed: 0.184, green: 0.596, blue: 0.965, alpha: 0.14)
        }

        /// 窗口底色
        static let background = NSColor.windowBackgroundColor
        /// 内容面（卡片、面板内部）
        ///
        /// 深色下不能直接用 `controlBackgroundColor`：系统值（#1E1E1E，亮度 0.118）
        /// 比深色窗口底还暗，卡片反而"凹"下去。
        /// 实测设置窗深色底（含 vibrancy 合成）约 #3B3837，这里定 #3F3F41（≈+4），
        /// 只比底高一点点，用于"面"级；浮层另见 `elevated`。
        static let surface = NSColor(name: "surface") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 0.247, green: 0.247, blue: 0.255, alpha: 1)
                : NSColor.controlBackgroundColor
        }
        /// 抬升面（浮层、HUD、工具条降级方案）
        ///
        /// 深色下比 `surface` 再高一阶（实测合成后 ≈ #474749，比底高约 12 阶），
        /// 台阶看得见但不做成色块；浅色下仍是近白，与 P2 定案一致，本次不动。
        static let elevated = NSColor(name: "elevated") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 0.278, green: 0.278, blue: 0.290, alpha: 0.96)
                : NSColor(srgbRed: 0.99, green: 0.99, blue: 0.99, alpha: 0.96)
        }

        /// 整窗毛玻璃上的卡片：亮白高透光面，浮在偏冷的玻璃底板上
        static let cardFill = NSColor(name: "cardFill") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.12)
                : NSColor.white.withAlphaComponent(0.48)
        }
        /// 整窗毛玻璃的冷调底板：压住花纹，纯白背景下也不会显灰
        static let glassBase = NSColor(name: "glassBase") { appearance in
            appearance.isDark
                ? NSColor.black.withAlphaComponent(0.24)
                : NSColor(srgbRed: 240 / 255, green: 243 / 255, blue: 248 / 255, alpha: 0.18)
        }
        /// 玻璃自身的受光渐变：左上亮、右下暗，不依赖背景色彩也有厚度
        static let glassTop = NSColor(name: "glassTop") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 38 / 255, green: 42 / 255, blue: 52 / 255, alpha: 0.72)
                : NSColor.white.withAlphaComponent(0.38)
        }
        static let glassBottom = NSColor(name: "glassBottom") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 24 / 255, green: 27 / 255, blue: 34 / 255, alpha: 0.82)
                : NSColor(srgbRed: 242 / 255, green: 245 / 255, blue: 250 / 255, alpha: 0.26)
        }
        /// 外轮廓：冷灰发丝线，白底上把边界咬住，不靠投影虚化
        static let windowOutline = NSColor(name: "windowOutline") { appearance in
            appearance.isDark
                ? NSColor.black.withAlphaComponent(0.45)
                : NSColor(srgbRed: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 0.09)
        }
        /// 内层折射高光：贴外框内侧 1pt，顶亮底暗
        static let windowInnerTop = NSColor(name: "windowInnerTop") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.28)
                : NSColor.white.withAlphaComponent(0.95)
        }
        static let windowInnerBottom = NSColor(name: "windowInnerBottom") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.06)
                : NSColor.white.withAlphaComponent(0.30)
        }

        /// 卡片的 0.5pt 极细亮边
        static let cardEdge = NSColor(name: "cardEdge") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.20)
                : NSColor.white.withAlphaComponent(0.90)
        }
        /// 双层投影：紧贴边缘的一层 + 悬浮扩散的一层（冷调）
        static let cardShadowTight = NSColor(name: "cardShadowTight") { appearance in
            appearance.isDark
                ? NSColor.black.withAlphaComponent(0.30)
                : NSColor.black.withAlphaComponent(0.06)
        }
        static let cardShadowWide = NSColor(name: "cardShadowWide") { appearance in
            appearance.isDark
                ? NSColor.black.withAlphaComponent(0.40)
                : NSColor(srgbRed: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 0.10)
        }
        /// 侧栏选中底托：和卡片同一块亮白玻璃
        static let sidebarSelectionFill = NSColor(name: "sidebarSelectionFill") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.white.withAlphaComponent(0.52)
        }
        static let sidebarSelectionBorder = NSColor(name: "sidebarSelectionBorder") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.22)
                : NSColor.white.withAlphaComponent(0.90)
        }
        /// 滑杆：已填充高亮 / 未填充灰槽
        static let sliderRail = NSColor(name: "sliderRail") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor(white: 0.5, alpha: 0.18)
        }
        static let sliderRailFilled = NSColor(name: "sliderRailFilled") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.55)
                : NSColor.white.withAlphaComponent(0.85)
        }
        /// 开关：开=强调色 0.80，关=灰 0.20，内圈一道 1pt 浅高光
        static let switchTrackOn = NSColor(name: "switchTrackOn") { appearance in
            appearance.isDark
                ? NSColor(srgbRed: 0.243, green: 0.639, blue: 0.984, alpha: 0.80)
                : NSColor(srgbRed: 0.184, green: 0.596, blue: 0.965, alpha: 0.80)
        }
        static let switchTrackOff = NSColor(name: "switchTrackOff") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor(white: 0.5, alpha: 0.20)
        }
        static let switchRim = NSColor.white.withAlphaComponent(0.25)

        static let textPrimary = NSColor.labelColor
        static let textSecondary = NSColor.secondaryLabelColor
        static let textTertiary = NSColor.tertiaryLabelColor
        /// 深色/彩色底上的文字（HUD、激活按钮）
        static let textOnDark = NSColor.white
        /// 深色/彩色底上的次级文字
        static let textOnDarkSecondary = NSColor.white.withAlphaComponent(0.68)

        static let separator = NSColor.separatorColor
        /// 浮层边框：浅色用黑 12%，深色用白 14%，深色下才不会"没有边"
        static let border = NSColor(name: "border") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.12)
        }

        /// 浮层外边框：需要与背后任意内容拉开 ≥3:1，比 border 更重
        static let borderStrong = NSColor(name: "borderStrong") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.42)
                : NSColor.black.withAlphaComponent(0.42)
        }
        /// 更淡的分隔线（卡片内部）
        static let borderSubtle = NSColor(name: "borderSubtle") { appearance in
            appearance.isDark
                ? NSColor.white.withAlphaComponent(0.08)
                : NSColor.black.withAlphaComponent(0.06)
        }

        static let success = NSColor.systemGreen
        static let warning = NSColor.systemOrange
        static let error = NSColor.systemRed
        static let disabledText = NSColor.tertiaryLabelColor
    }

    enum Typography {
        /// 设置页标题
        static let title = NSFont.systemFont(ofSize: 15, weight: .semibold)
        /// 分组标题 / 面板标题
        static let section = NSFont.systemFont(ofSize: 13, weight: .semibold)
        /// 正文、设置行
        static let body = NSFont.systemFont(ofSize: 13, weight: .regular)
        /// 说明文字、辅助信息
        static let caption = NSFont.systemFont(ofSize: 11, weight: .regular)
        /// 录屏计时：等宽数字，避免跳秒时宽度抖动
        static let timer = NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        /// 状态胶囊
        static let badge = NSFont.systemFont(ofSize: 11, weight: .medium)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    enum Radius {
        /// 小控件（按钮、色块、输入框）
        static let control: CGFloat = 6
        /// 浮动工具条
        static let toolbar: CGFloat = 10
        /// 面板、卡片、HUD
        static let panel: CGFloat = 10
    }

    enum State {
        static let hoverFillAlpha: CGFloat = 0.08
        static let pressedFillAlpha: CGFloat = 0.14
        static let disabledAlpha: CGFloat = 0.35
        /// 浮层阴影：统一一套，不各写各的
        static let shadowOpacity: Float = 0.18
        static let shadowRadius: CGFloat = 12
        static let shadowOffset = CGSize(width: 0, height: -2)
    }

    /// 组件度量。D-115（2026-12-05）按参考图重定：两行等高 54、按钮 34 见方、圆角 14。
    enum Metrics {
        /// 两行工具条的统一高度
        static let toolbarHeight: CGFloat = 54
        /// 工具条图标 15pt、按钮 34×34（图标尺寸设置仍按比例缩放按钮）
        static let toolbarIconSize: CGFloat = 15
        static let toolbarButtonSize = CGSize(width: 34, height: 34)
        /// 分组之间的间距
        static let toolbarGroupGap: CGFloat = 8
        /// 第二行（属性条）高度，与第一行等高
        static let stylePanelHeight: CGFloat = 54
        /// 两行工具条的统一圆角
        static let barRadius: CGFloat = 14
        /// 工具条内按钮的圆角
        static let barButtonRadius: CGFloat = 9
        /// 两行之间的间距
        static let barRowGap: CGFloat = 6
        /// 第一行最左的工具菜单按钮（只剩一个下拉箭头）
        static let toolSelectorSize = CGSize(width: 24, height: 34)
        /// 第二行最左的粗细块
        static let thicknessBlockSize: CGFloat = 36
        /// 色块尺寸与间距
        static let swatchSize: CGFloat = 28
        static let swatchSpacing: CGFloat = 10
        /// 小选区验收尺寸：200×200 时工具条与样式面板不许压住选区内容
        static let smallSelectionProbe = CGSize(width: 200, height: 200)
    }
}

/// 工具条「底片亮度自适应」的全部参数与判定。
///
/// 为什么需要：工具条的玻璃底是「它自己背后那块像素」的模糊拷贝（`ToolbarBackdrop`），
/// 底片可以是纯白网页，也可以是黑猫毛。图标颜色如果只跟 App 外观走，遇到黑底就是黑图标压黑玻璃，
/// 对比度掉到 1.8:1。这里把「怎么看底片」「暗底怎么画」集中成一组常量，逻辑与绘制分开，便于单测。
enum ToolbarTone {

    // MARK: 判定阈值（带滞回）

    /// 低于它 → 深底模式
    static let darkEnter: Double = 118
    /// 高于它 → 浅底模式
    static let lightEnter: Double = 138
    /// 第一次见到底片时按这个分界（滞回区间中点）
    static let initialCut: Double = 128
    /// 浅底兜底纱只在这个亮度以下才开始加，160 以上维持定稿外观
    static let veilCeiling: Double = 160
    /// 兜底纱最大不透明度
    static let veilMax: CGFloat = 0.16

    // MARK: 浅底兜底（B）

    static let veilColor = NSColor(srgbRed: 248 / 255, green: 250 / 255, blue: 253 / 255, alpha: 1)

    /// 线性比例：L ≥ 160 为 0；L = 0 时取满 0.16
    static func veilAlpha(for luminance: Double) -> CGFloat {
        guard luminance < veilCeiling else { return 0 }
        let ratio = (veilCeiling - max(0, luminance)) / veilCeiling
        return veilMax * CGFloat(ratio)
    }

    // MARK: 深底套件（A）

    static let smoke = NSColor(srgbRed: 22 / 255, green: 25 / 255, blue: 32 / 255, alpha: 1)
    static let smokeAlpha: CGFloat = 0.36
    static let sheenTop: CGFloat = 0.16
    static let sheenBottom: CGFloat = 0.04
    static let outlineDark: CGFloat = 0.42
    static let outlineDarkWidth: CGFloat = 0.5
    static let innerTopDark: CGFloat = 0.30
    static let innerBottomDark: CGFloat = 0.08

    static let inkLight = NSColor.white.withAlphaComponent(0.92)
    static let separatorLight = NSColor.white.withAlphaComponent(0.18)
    static let pillFill = NSColor.white.withAlphaComponent(0.22)
    static let pillBorder = NSColor.white.withAlphaComponent(0.35)

    // MARK: 判据（供单测）

    /// 感知亮度，0–255
    static func luminance(red: Double, green: Double, blue: Double) -> Double {
        0.299 * red + 0.587 * green + 0.114 * blue
    }

    /// 条面合成后的亮度估算：底片 → 烟熏/白纱 → 顶部光泽
    static func faceLuminance(backdrop: Double, isDarkBackdrop: Bool) -> Double {
        if isDarkBackdrop {
            let smoked = smokeAlpha * luminance(red: 22, green: 25, blue: 32) + (1 - smokeAlpha) * backdrop
            // 135° 渐变取均值当代表值
            let sheen = (sheenTop + sheenBottom) / 2
            return (1 - sheen) * smoked + sheen * 255
        }
        let veil = veilAlpha(for: backdrop)
        return (1 - veil) * backdrop + veil * luminance(red: 248, green: 250, blue: 253)
    }

    /// 图标与条面的 WCAG 对比度
    static func contrast(backdrop: Double, isDarkBackdrop: Bool) -> Double {
        let face = relativeLuminance(faceLuminance(backdrop: backdrop, isDarkBackdrop: isDarkBackdrop))
        let ink = isDarkBackdrop ? relativeLuminance(255 * 0.92) : relativeLuminance(29)
        let hi = max(face, ink), lo = min(face, ink)
        return (hi + 0.05) / (lo + 0.05)
    }

    static func relativeLuminance(_ value0to255: Double) -> Double {
        let c = max(0, min(1, value0to255 / 255))
        return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
}

/// 滞回闸门：避免亮度在阈值附近抖动时图标来回闪。
struct BackdropToneGate {
    private(set) var isDarkBackdrop: Bool?

    mutating func resolve(luminance: Double) -> Bool {
        let next: Bool
        if let current = isDarkBackdrop {
            if luminance < ToolbarTone.darkEnter {
                next = true
            } else if luminance > ToolbarTone.lightEnter {
                next = false
            } else {
                next = current        // 滞回区间：维持原状态
            }
        } else {
            next = luminance < ToolbarTone.initialCut
        }
        isDarkBackdrop = next
        return next
    }
}

/// 主工具条与二级参数条共享同一判定：谁先量到就定调，另一条直接读。
@MainActor
final class BackdropToneState {
    static let shared = BackdropToneState()

    private var gate = BackdropToneGate()
    private(set) var isDarkBackdrop = false
    private(set) var luminance: Double = 255

    @discardableResult
    func resolve(luminance value: Double) -> Bool {
        luminance = value
        isDarkBackdrop = gate.resolve(luminance: value)
        return isDarkBackdrop
    }

    func reset() {
        gate = BackdropToneGate()
        isDarkBackdrop = false
        luminance = 255
    }
}

private extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
