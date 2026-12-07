import AppKit
import XCTest
@testable import looklook

/// 设置窗口的分组与页面完整性。
///
/// 这里不截屏（截屏会带上用户桌面），改成直接量每一页内容的自然高度：
/// 空页、渲染失败、控件全堆在 0 高度上，都会被这一条挡住。
@MainActor
final class SettingsWindowP9Tests: XCTestCase {

    func testPagesAreTheAgreedGroups() {
        XCTAssertEqual(SettingsPage.allCases.map(\.title),
                       ["通用", "外观", "快捷键", "截图", "标注", "输出", "录屏", "权限与诊断"])
        XCTAssertFalse(SettingsPage.allCases.contains { $0.title == "工具条" }, "工具条应并进外观页，不单开一页")
    }

    func testEveryPageRendersContent() {
        let window = SettingsWindow()
        for page in SettingsPage.allCases {
            window.select(page: page)
            let height = window.contentHeightForTesting
            XCTAssertGreaterThan(height, 120, "\(page.title) 页几乎是空的（height=\(height)）")
        }
    }

    func testAnnotatePageHasStylePreviews() {
        let window = SettingsWindow()
        window.select(page: .annotate)
        let previews = descendants(of: window.contentView).compactMap { $0 as? AnnotationStylePreviewView }
        XCTAssertEqual(previews.count, 2, "标注页应有画笔和箭头两个真实渲染缩略图")
        for preview in previews {
            XCTAssertGreaterThan(preview.style.lineWidth, 0)
        }
    }

    /// 默认箭头必须是「实心圆角」：这是改版前的外观，换默认会让老用户箭头全变样
    func testDefaultArrowPresetMatchesLegacyLook() {
        let defaults = AnnotationDefaults()
        let preset = ArrowPreset.from(defaults.arrowPreset)
        XCTAssertEqual(preset, .solidRounded)
        XCTAssertEqual(preset.head, .solid)
        XCTAssertEqual(preset.shaft, .solid)
    }

    /// 外观项必须收在外观页；标注页不再重复摆工具条设置；诊断页列四项权限
    func testAppearancePageOwnsToolbarAndDiagnosticsListInputMonitoring() {
        let window = SettingsWindow()
        window.select(page: .appearance)
        let appearanceTexts = textFields(in: window.contentView)
        for item in ["主题", "工具条通透度", "减弱透明", "工具条", "菜单栏图标"] {
            XCTAssertTrue(appearanceTexts.contains(item), "外观页缺 \(item)：\(appearanceTexts)")
        }

        window.select(page: .annotate)
        let annotateTexts = textFields(in: window.contentView)
        XCTAssertFalse(annotateTexts.contains("工具条通透度"), "工具条设置不该再留在标注页")

        window.select(page: .diagnostics)
        let diagTexts = textFields(in: window.contentView)
        for permission in ["屏幕录制", "辅助功能", "麦克风", "输入监控"] {
            XCTAssertTrue(diagTexts.contains(permission), "诊断页缺 \(permission)：\(diagTexts)")
        }
    }

    /// 整窗毛玻璃的结构：窗口不画底，背后垫一层 behind-window vibrancy。
    /// 像素级效果只能真机看，这里至少保证「不是又改回了实底窗口」。
    func testSettingsWindowIsWholeWindowGlass() {
        let window = SettingsWindow()
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor.alphaComponent, 0, accuracy: 0.001)
        let effects = descendants(of: window.contentView).compactMap { $0 as? NSVisualEffectView }
        XCTAssertTrue(effects.contains {
            $0.material == .underWindowBackground && $0.blendingMode == .behindWindow
        }, "整窗玻璃需要一层 behind-window 的 underWindowBackground")
    }

    private func textFields(in view: NSView?) -> [String] {
        descendants(of: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func descendants(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { descendants(of: $0) }
    }
}
