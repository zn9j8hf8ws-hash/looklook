import XCTest
@testable import looklook

/// 200×200 小选区是验收硬指标：工具条和样式面板都不许压到选区内容上。
/// 这里把 ToolbarLayout + StylePanelLayout 串起来按真实点位算一遍。
final class StylePanelLayoutTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let toolbarSize = CGSize(width: 523, height: Theme.Metrics.toolbarHeight)
    private let panelSize = CGSize(width: 320, height: Theme.Metrics.stylePanelHeight)

    /// 复刻运行时链路：quartz 选区 → 工具条 quartz 落位 → AppKit 矩形 → 面板落位
    private func layout(selection quartz: CGRect, panelSize: CGSize? = nil) -> (toolbar: CGRect, panel: CGRect) {
        let geometry = ScreenGeometry(primaryHeight: screen.height)
        let panelSize = panelSize ?? self.panelSize
        // 与运行时一致：工具条先预留二级条高度，再让二级条贴同侧
        let toolbarQuartz = ToolbarLayout.frame(selection: quartz,
                                                size: toolbarSize,
                                                screens: [screen],
                                                reserveBelow: StylePanelLayout.gap + panelSize.height)
        let toolbar = geometry.appKitRect(fromQuartz: toolbarQuartz)
        let selection = geometry.appKitRect(fromQuartz: quartz)
        let side: PanelSide = toolbar.maxY > selection.minY + 1 ? .above : .below
        let origin = StylePanelLayout.origin(size: panelSize,
                                            anchor: toolbar,
                                            reference: toolbar,
                                            screen: screen,
                                            side: side)
        return (toolbar, CGRect(origin: origin, size: panelSize ?? self.panelSize))
    }

    func testSmallSelectionAtScreenBottomKeepsBothPanelsOffTheSelection() {
        let selection = CGRect(x: 600, y: 40, width: 200, height: 200) // quartz：贴近屏幕底边
        let result = layout(selection: selection)
        let selectionAppKit = ScreenGeometry(primaryHeight: screen.height).appKitRect(fromQuartz: selection)

        XCTAssertTrue(result.toolbar.intersects(selectionAppKit) == false,
                      "工具条不该压住 200×200 选区：\(result.toolbar) vs \(selectionAppKit)")
        XCTAssertTrue(result.panel.intersects(selectionAppKit) == false,
                      "样式面板不该压住 200×200 选区：\(result.panel) vs \(selectionAppKit)")
        XCTAssertTrue(result.panel.intersects(result.toolbar) == false,
                      "面板不该盖住工具条")
        XCTAssertTrue(screen.contains(result.panel), "面板必须留在屏幕内：\(result.panel)")
    }

    func testSmallSelectionInMiddleStacksBelowToolbar() {
        let selection = CGRect(x: 600, y: 400, width: 200, height: 200)
        let result = layout(selection: selection)
        XCTAssertGreaterThan(result.toolbar.minY, 0)
        // 面板贴在工具条下方，且不压选区、不压工具条
        let selectionAppKit = ScreenGeometry(primaryHeight: screen.height).appKitRect(fromQuartz: selection)
        XCTAssertLessThanOrEqual(result.panel.maxY, result.toolbar.minY + 0.5,
                                 "面板应贴在工具条下方")
        XCTAssertFalse(result.panel.intersects(selectionAppKit))
    }

    func testSmallSelectionAtScreenTopFlipsCleanly() {
        let selection = CGRect(x: 300, y: 640, width: 200, height: 200) // 贴近顶边
        let result = layout(selection: selection)
        let selectionAppKit = ScreenGeometry(primaryHeight: screen.height).appKitRect(fromQuartz: selection)
        XCTAssertFalse(result.toolbar.intersects(selectionAppKit))
        XCTAssertFalse(result.panel.intersects(selectionAppKit))
        XCTAssertTrue(screen.contains(result.panel))
    }

    func testSmallSelectionInCornersStaysOnScreen() {
        let geometry = ScreenGeometry(primaryHeight: screen.height)
        for quartz in [CGRect(x: 0, y: 0, width: 200, height: 200),
                       CGRect(x: 1240, y: 0, width: 200, height: 200),
                       CGRect(x: 0, y: 700, width: 200, height: 200),
                       CGRect(x: 1240, y: 700, width: 200, height: 200)] {
            let result = layout(selection: quartz)
            XCTAssertTrue(screen.contains(result.toolbar), "工具条出屏：\(result.toolbar)")
            XCTAssertTrue(screen.contains(result.panel), "面板出屏：\(result.panel)")
            XCTAssertFalse(result.panel.intersects(geometry.appKitRect(fromQuartz: quartz)))
        }
    }

    /// P3 目标高度 64 也先算一遍，避免到时候才发现放不下
    func testTargetPanelHeightAt64StillAvoidsSelection() {
        let selection = CGRect(x: 600, y: 40, width: 200, height: 200)
        let result = layout(selection: selection, panelSize: CGSize(width: 320, height: 64))
        let selectionAppKit = ScreenGeometry(primaryHeight: screen.height).appKitRect(fromQuartz: selection)
        XCTAssertFalse(result.panel.intersects(selectionAppKit))
        XCTAssertTrue(screen.contains(result.panel))
    }
}
