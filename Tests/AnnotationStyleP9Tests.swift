import AppKit
import XCTest
@testable import looklook

/// P9 标注样式：预设映射、样式与颜色/粗细独立、渲染与预览都能真的画出东西。
final class AnnotationStyleP9Tests: XCTestCase {

    // MARK: 预设映射

    func testArrowPresetMappingKeepsCurrentAppearance() {
        // 默认必须是「实心 + 实线」：改版前 ArrowHead.solid 就是这个外观
        XCTAssertEqual(ArrowPreset.solidRounded.head, .solid)
        XCTAssertEqual(ArrowPreset.solidRounded.shaft, .solid)
        XCTAssertEqual(ArrowPreset.standardRounded.head, .hollow)
        XCTAssertEqual(ArrowPreset.dashedRounded.shaft, .dashed)
        XCTAssertEqual(ArrowPreset.doubleRounded.shaft, .double)
        XCTAssertEqual(AnnotationDefaults().arrowPreset, "solidRounded")
    }

    func testInvalidArrowPresetFallsBackToSolidRounded() {
        XCTAssertEqual(ArrowPreset.from("nonsense"), .solidRounded)
        XCTAssertEqual(ArrowPreset.from(""), .solidRounded)
    }

    func testMatchingRecoversPresetFromStyle() {
        for preset in ArrowPreset.allCases {
            XCTAssertEqual(ArrowPreset.matching(head: preset.head, shaft: preset.shaft), preset)
        }
    }

    // MARK: 三者独立

    func testSwitchingPenStyleDoesNotTouchColorOrWidth() {
        var style = AnnotationStyle.default(for: .pen)
        style.color = RGBAColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.81)
        style.lineWidth = 17
        let color = style.color
        let width = style.lineWidth
        for pen in PenStyle.allCases {
            style.penStyle = pen
            XCTAssertEqual(style.color, color, "切样式不能改颜色")
            XCTAssertEqual(style.lineWidth, width, "切样式不能改粗细")
        }
    }

    func testSwitchingArrowShaftDoesNotTouchColorOrWidth() {
        var style = AnnotationStyle.default(for: .arrow)
        style.color = RGBAColor(red: 0.4, green: 0.5, blue: 0.6, alpha: 1)
        style.lineWidth = 9
        let color = style.color
        let width = style.lineWidth
        for shaft in ShaftStyle.allCases {
            style.shaftStyle = shaft
            XCTAssertEqual(style.color, color)
            XCTAssertEqual(style.lineWidth, width)
        }
    }

    // MARK: 共用数值口径

    func testRenderSpecIsStable() {
        XCTAssertEqual(AnnotationRenderSpec.headLength(lineWidth: 1), 14, accuracy: 0.001)
        XCTAssertEqual(AnnotationRenderSpec.headLength(lineWidth: 10), 60, accuracy: 0.001)
        XCTAssertEqual(AnnotationRenderSpec.headWidth(lineWidth: 10), 60 * 0.62, accuracy: 0.001)
        XCTAssertEqual(AnnotationRenderSpec.penOpacity(.standard), 1, accuracy: 0.001)
        XCTAssertEqual(AnnotationRenderSpec.penOpacity(.highlighter), 0.38, accuracy: 0.001)
        XCTAssertEqual(AnnotationRenderSpec.penWidthScale(.highlighter), 2.4, accuracy: 0.001)

        let dash = AnnotationRenderSpec.dashPattern(width: 5)
        XCTAssertEqual(dash.count, 2)
        XCTAssertEqual(dash[0], 12, accuracy: 0.001)
        XCTAssertEqual(dash[1], 9, accuracy: 0.001)
        XCTAssertGreaterThan(AnnotationRenderSpec.dashPattern(width: 0.5)[0], 0, "极细线不能除出 0 长度的划")

        let shaft = AnnotationRenderSpec.doubleShaft(width: 10)
        XCTAssertEqual(shaft.offset, 5.5, accuracy: 0.001)
        XCTAssertEqual(shaft.lineWidth, 5, accuracy: 0.001)

        let glow = AnnotationRenderSpec.glowUnderlay(width: 6)
        XCTAssertEqual(glow.width, 12.6, accuracy: 0.001)
        XCTAssertEqual(glow.alpha, 0.30, accuracy: 0.001)
    }

    // MARK: 导出路径：四种画笔 + 四种箭头都必须画得出东西

    func testRendererDrawsEveryPenStyle() {
        for pen in PenStyle.allCases {
            var style = AnnotationStyle.default(for: .pen)
            style.penStyle = pen
            let image = render(tool: .pen, style: style)
            XCTAssertNotNil(image, "\(pen) 没渲染出图")
            XCTAssertGreaterThan(inkPixels(image), 20, "\(pen) 几乎没画东西")
        }
    }

    func testRendererDrawsEveryArrowPreset() {
        for preset in ArrowPreset.allCases {
            var style = AnnotationStyle.default(for: .arrow)
            style.arrowHead = preset.head
            style.shaftStyle = preset.shaft
            let image = render(tool: .arrow, style: style)
            XCTAssertNotNil(image, "\(preset) 没渲染出图")
            XCTAssertGreaterThan(inkPixels(image), 20, "\(preset) 几乎没画东西")
        }
    }

    // MARK: 预览路径：设置页缩略图必须和非空

    func testPreviewDrawerDrawsEveryStyle() throws {
        for pen in PenStyle.allCases {
            var style = AnnotationStyle.default(for: .pen)
            style.penStyle = pen
            XCTAssertGreaterThan(try previewInkPixels(tool: .pen, style: style), 20, "\(pen) 预览是空的")
        }
        for preset in ArrowPreset.allCases {
            var style = AnnotationStyle.default(for: .arrow)
            style.arrowHead = preset.head
            style.shaftStyle = preset.shaft
            XCTAssertGreaterThan(try previewInkPixels(tool: .arrow, style: style), 20, "\(preset) 预览是空的")
        }
    }

    // MARK: 辅助

    private func object(tool: AnnotationTool, style: AnnotationStyle) -> AnnotationObject {
        if tool == .arrow {
            return AnnotationObject(tool: .arrow,
                                    rect: CGRect(x: 10, y: 10, width: 100, height: 20),
                                    points: [CGPoint(x: 10, y: 20), CGPoint(x: 105, y: 20)],
                                    style: style)
        }
        return AnnotationObject(tool: .pen,
                                rect: CGRect(x: 10, y: 8, width: 100, height: 24),
                                points: [CGPoint(x: 10, y: 20),
                                         CGPoint(x: 40, y: 8),
                                         CGPoint(x: 70, y: 32),
                                         CGPoint(x: 105, y: 20)],
                                style: style)
    }

    private func render(tool: AnnotationTool, style: AnnotationStyle) -> CGImage? {
        AnnotationRenderer.render(base: nil,
                                  canvasSize: CGSize(width: 120, height: 40),
                                  objects: [object(tool: tool, style: style)],
                                  scale: 1)
    }

    private func inkPixels(_ image: CGImage?) -> Int {
        guard let image else { return 0 }
        let rep = NSBitmapImageRep(cgImage: image)
        var count = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent < 0.95 || color.greenComponent < 0.95 || color.blueComponent < 0.95 {
                    count += 1
                }
            }
        }
        return count
    }

    /// 用真实的 AnnotationPreviewDrawer 画到离屏位图上，统计非透明像素
    private func previewInkPixels(tool: AnnotationTool, style: AnnotationStyle) throws -> Int {
        let width = 120, height = 40
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: width,
                                                 pixelsHigh: height,
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        rep.size = NSSize(width: width, height: height)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        AnnotationPreviewDrawer.draw(object(tool: tool, style: style),
                                     in: context.cgContext,
                                     canvasOrigin: CGPoint(x: 0, y: height),
                                     sourceImage: nil,
                                     sourceScale: 1)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        var count = 0
        for y in 0..<height {
            for x in 0..<width {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { count += 1 }
            }
        }
        return count
    }
}
