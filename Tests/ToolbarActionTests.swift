import XCTest
@testable import looklook

final class ToolbarActionTests: XCTestCase {

    func testRecordButtonIsClickable() {
        XCTAssertTrue(ToolbarAction.record.isImplementedInCurrentStage)
    }

    func testScrollCaptureButtonIsClickable() {
        XCTAssertTrue(ToolbarAction.scrollCapture.isImplementedInCurrentStage)
    }

    func testUnfinishedActionsStayGrey() {
        // 荧光笔、橡皮擦仍未做（用户已明确不做），按钮保持置灰
        XCTAssertFalse(ToolbarAction.highlighter.isImplementedInCurrentStage)
        XCTAssertFalse(ToolbarAction.eraser.isImplementedInCurrentStage)
    }

    func testDefaultToolbarContainsRecord() {
        XCTAssertTrue(ToolbarAction.defaultActions.contains(.record))

        // 工具条只画 inlineTools，defaultActions 里的动作必须三处都有落点，
        // 否则新工具会像 2026-12-06 的编号一样"代码加了、界面没有"
        let placed = Set(CaptureToolbarPanel.inlineTools + CaptureToolbarPanel.moreActions)
        for action in ToolbarAction.defaultActions {
            XCTAssertTrue(placed.contains(action), "\(action.rawValue) 没有出现在工具条任何位置")
        }
        XCTAssertTrue(CaptureToolbarPanel.markGroup.contains(.number))
        // 2026-12-06 用户把撤销/重做/关闭/复制从条上撤掉：快捷键与双击接管，界面不该再出现
        for removed in [ToolbarAction.undo, .redo, .close, .copy] {
            XCTAssertFalse(placed.contains(removed), "\(removed.rawValue) 不该再占工具条位置")
        }
        // 一次性动作不能留成"正在使用的工具"
        for action in [ToolbarAction.scrollCapture, .record, .pin, .save, .beautify, .ocr, .colorPick] {
            XCTAssertFalse(action.isToolLike, "\(action.rawValue) 是一次性动作，不该高亮成当前工具")
        }
        XCTAssertTrue(ToolbarAction.rect.isToolLike)
        // 工具条按钮只发 onAction，会话必须能把动作映射回工具，否则点了没反应
        XCTAssertEqual(AnnotationTool.number.toolbarAction, .number)
        for tool in AnnotationTool.allCases {
            XCTAssertNotNil(tool.toolbarAction)
        }
    }

    func testScrollCaptureGlyphIsTemplateAndSized() {
        let image = ToolbarGlyph.scrollCapture(pointSize: 19)
        XCTAssertEqual(image.size.width, 19, accuracy: 0.01)
        XCTAssertEqual(image.size.height, 19, accuracy: 0.01)
        XCTAssertTrue(image.isTemplate, "自绘图要当模板用，才能跟着 tint 变色")
    }

    func testToolbarIconsShareOneWeight() {
        // 2026-12-06 参考图是稍重的线框：regular 在 19pt 下太细
        XCTAssertEqual(Theme.toolbarSymbolWeight, .medium)
        XCTAssertEqual(Theme.toolbarSymbolScale, 19.0 / 28.0, accuracy: 0.0001)
    }

    @MainActor
    func testGlassChromeUsesOneRoundedVisualEffect() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 54))
        container.wantsLayer = true
        ToolbarChrome.addBackground(to: container, size: container.frame.size, backdrop: .popover)
        let glass = container.subviews.compactMap { $0 as? ToolbarGlassView }
        XCTAssertEqual(glass.count, 1, "背景只该有一层玻璃，叠两层会发灰")
        XCTAssertEqual(glass.first?.layer?.cornerRadius, Theme.Metrics.barRadius)
        XCTAssertEqual(glass.first?.layer?.masksToBounds, true)
        let effects = glass.first?.subviews.compactMap { $0 as? NSVisualEffectView } ?? []
        XCTAssertEqual(effects.count, 1)
        XCTAssertEqual(effects.first?.blendingMode, .behindWindow)
    }

    /// 玻璃强度：默认 0.5 必须等于改造前的固定值，否则一升级外观就变
    func testGlassToneDefaultsMatchShippedLook() {
        let light = GlassTone.glazeAlphas(isDark: false, intensity: 0.5)
        XCTAssertEqual(light.top, 0.26, accuracy: 0.001)
        XCTAssertEqual(light.mid, 0.10, accuracy: 0.001)
        XCTAssertEqual(light.bottom, 0.04, accuracy: 0.001)
        XCTAssertEqual(GlassTone.innerShadeAlpha(isDark: false, intensity: 0.5), 0.05, accuracy: 0.001)
        XCTAssertEqual(GlassTone.tintAlpha(isDark: false, intensity: 0.5), 0, accuracy: 0.001)

        let dark = GlassTone.glazeAlphas(isDark: true, intensity: 0.5)
        XCTAssertEqual(dark.top, 0.10, accuracy: 0.001)
        XCTAssertEqual(dark.mid, 0.05, accuracy: 0.001)
        XCTAssertEqual(dark.bottom, 0.02, accuracy: 0.001)
        XCTAssertEqual(GlassTone.innerShadeAlpha(isDark: true, intensity: 0.5), 0.16, accuracy: 0.001)
        XCTAssertEqual(GlassTone.tintAlpha(isDark: true, intensity: 0.5), 0.46, accuracy: 0.001)
    }

    /// 排序数据与定稿工具条必须一致，否则改顺序就等于偷偷改了默认外观
    func testDefaultOrderMatchesShippedToolbar() {
        XCTAssertEqual(ToolbarOrder.defaultInlineIDs, CaptureToolbarPanel.inlineTools.map(\.rawValue))
        XCTAssertEqual(ToolbarOrder.visibleActions(order: [], hidden: []), CaptureToolbarPanel.inlineTools)
    }

    func testOrderFillsMissingAndDropsUnknown() {
        let normalized = ToolbarOrder.normalizedOrder(["save", "pin", "erase-everything", "save"])
        XCTAssertEqual(Array(normalized.prefix(2)), ["save", "pin"])
        XCTAssertEqual(normalized.count, ToolbarOrder.defaultInlineIDs.count)
        XCTAssertEqual(Set(normalized), Set(ToolbarOrder.defaultInlineIDs))
    }

    func testHiddenToolsAreRemovedButNeverAll() {
        let visible = ToolbarOrder.visibleActions(order: [], hidden: ["mosaic", "record"])
        XCTAssertFalse(visible.contains(.mosaic))
        XCTAssertFalse(visible.contains(.record))
        XCTAssertEqual(visible.count, 8)

        // 全隐时保底留一个，不能画出一条空玻璃
        let fallback = ToolbarOrder.visibleActions(order: [], hidden: ToolbarOrder.defaultInlineIDs)
        XCTAssertEqual(fallback.count, 1)
        XCTAssertEqual(fallback.first, .rect)
    }

    func testMoveReordersWithoutLosingItems() {
        let moved = ToolbarOrder.move(order: [], from: 0, to: 3)
        XCTAssertEqual(moved[3], "rect")
        XCTAssertEqual(moved.count, ToolbarOrder.defaultInlineIDs.count)
        XCTAssertEqual(Set(moved), Set(ToolbarOrder.defaultInlineIDs))
    }

    /// 强度单调：越大越实，且越界输入被夹住
    func testGlassToneIsMonotonicAndClamped() {
        let low = GlassTone.glazeAlphas(isDark: false, intensity: 0)
        let high = GlassTone.glazeAlphas(isDark: false, intensity: 1)
        XCTAssertLessThan(low.top, high.top)
        XCTAssertLessThan(low.mid, high.mid)
        XCTAssertLessThan(GlassTone.tintAlpha(isDark: true, intensity: 0),
                          GlassTone.tintAlpha(isDark: true, intensity: 1))

        let over = GlassTone.glazeAlphas(isDark: false, intensity: 3)
        let one = GlassTone.glazeAlphas(isDark: false, intensity: 1)
        XCTAssertEqual(over.top, one.top, accuracy: 0.001, "超过 1 要夹到 1")
        let under = GlassTone.tintAlpha(isDark: true, intensity: -2)
        XCTAssertEqual(under, GlassTone.tintAlpha(isDark: true, intensity: 0), accuracy: 0.001)
    }

    @MainActor
    func testActiveButtonLeavesFillToSlidingHighlight() {
        // 按钮自己再填一层灰，会和滑动胶囊叠出深一块浅一块
        let button = ToolbarButton()
        button.wantsLayer = true
        button.isActiveTool = true
        XCTAssertEqual(button.layer?.backgroundColor, NSColor.clear.cgColor)
        button.isActiveTool = false
        XCTAssertEqual(button.layer?.backgroundColor, NSColor.clear.cgColor)
    }

    // MARK: 底片亮度自适应（A 自适应 + B 兜底）

    func testBackdropGateHysteresis() {
        var gate = BackdropToneGate()
        // 首次按 128 分界
        XCTAssertTrue(gate.resolve(luminance: 70))
        // 暗底后进入滞回区间：维持暗底，不闪回
        XCTAssertTrue(gate.resolve(luminance: 128))
        XCTAssertTrue(gate.resolve(luminance: 130))
        // 越过 138 才切浅底
        XCTAssertFalse(gate.resolve(luminance: 145))
        // 浅底后 118…138 区间维持浅底
        XCTAssertFalse(gate.resolve(luminance: 120))
        XCTAssertFalse(gate.resolve(luminance: 130))
        // 低于 118 再切回暗底
        XCTAssertTrue(gate.resolve(luminance: 110))
    }

    func testBackdropGateInitialCut() {
        var low = BackdropToneGate()
        XCTAssertTrue(low.resolve(luminance: 127))
        var high = BackdropToneGate()
        XCTAssertFalse(high.resolve(luminance: 128))
    }

    func testBackdropToneContrastMeetsThreshold() {
        // 黑猫毛：70 → 深底浅图标
        XCTAssertGreaterThanOrEqual(ToolbarTone.contrast(backdrop: 70, isDarkBackdrop: true), 3.0)
        // 临界 128：维持原状态两种都不能低于 3:1
        XCTAssertGreaterThanOrEqual(ToolbarTone.contrast(backdrop: 128, isDarkBackdrop: true), 3.0)
        XCTAssertGreaterThanOrEqual(ToolbarTone.contrast(backdrop: 128, isDarkBackdrop: false), 3.0)
        // 白底：220 → 浅底深图标
        XCTAssertGreaterThanOrEqual(ToolbarTone.contrast(backdrop: 220, isDarkBackdrop: false), 3.0)
    }

    func testVeilFloorIsLinearAndBounded() {
        XCTAssertEqual(ToolbarTone.veilAlpha(for: 0), ToolbarTone.veilMax, accuracy: 0.0001)
        XCTAssertEqual(ToolbarTone.veilAlpha(for: 160), 0, accuracy: 0.0001)
        XCTAssertEqual(ToolbarTone.veilAlpha(for: 200), 0, accuracy: 0.0001)
        XCTAssertEqual(ToolbarTone.veilAlpha(for: 80), ToolbarTone.veilMax * 0.5, accuracy: 0.0001)
    }
}
