import AppKit
import XCTest
@testable import looklook

/// 设置窗口的分组与页面完整性。
///
/// 这里不截屏（截屏会带上用户桌面），改成直接量每一页内容的自然高度：
/// 空页、渲染失败、控件全堆在 0 高度上，都会被这一条挡住。
@MainActor
final class SettingsWindowP9Tests: XCTestCase {

    func testPagesAreTheSevenAgreedGroups() {
        XCTAssertEqual(SettingsPage.allCases.map(\.title),
                       ["通用", "快捷键", "截图", "标注", "输出", "录屏", "权限与诊断"])
        XCTAssertFalse(SettingsPage.allCases.contains { $0.title == "工具条" }, "工具条应并入标注页")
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

    /// 玻璃强度必须真的出现在标注页；诊断页必须列出四项权限（含输入监控）
    func testAnnotatePageHasGlassIntensityAndDiagnosticsListInputMonitoring() {
        let window = SettingsWindow()
        window.select(page: .annotate)
        let annotateTexts = textFields(in: window.contentView)
        XCTAssertTrue(annotateTexts.contains("玻璃强度"), "标注页应有玻璃强度：\(annotateTexts)")

        window.select(page: .diagnostics)
        let diagTexts = textFields(in: window.contentView)
        for permission in ["屏幕录制", "辅助功能", "麦克风", "输入监控"] {
            XCTAssertTrue(diagTexts.contains(permission), "诊断页缺 \(permission)：\(diagTexts)")
        }
    }

    private func textFields(in view: NSView?) -> [String] {
        descendants(of: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func descendants(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { descendants(of: $0) }
    }
}
