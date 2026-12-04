import AppKit

/// P5 自检：固定样本 → Vision 识别 → 表格结构推断 → 预览线/表格贴图渲染图。
///
/// 只做开发期验证，不参与正式交互；证据图写进 `build/evidence/` 方便肉眼核对。
enum TableSelfTest {

    static func run(fixtures: String, directory: String) -> Int32 {
        let fixtureDir = URL(fileURLWithPath: fixtures, isDirectory: true)
        let outDir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var failures = 0

        // 1. 规则表格：必须识别出来，且结构对
        if let image = NSImage(contentsOf: fixtureDir.appendingPathComponent("rule.png"))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil),
           let result = recognize(image: image) {
            print("table-selftest: rule recognized lines=\(result.lines.count)")
            for line in result.lines { print(String(format: "  box %.3f-%.3f y %.3f-%.3f  %@", line.boundingBox.minX, line.boundingBox.maxX, line.boundingBox.minY, line.boundingBox.maxY, line.text)) }
            if let grid = TableDetector.detect(from: result) {
                print("  grid: \(grid.rowCount)x\(grid.columnCount) confidence=\(String(format: "%.2f", grid.confidence))")
                for row in grid.rows { print("  | " + row.joined(separator: " | ")) }
                print("  columns: \(grid.columnDividers.map { String(format: "%.3f", $0) })")
                print("  rows: \(grid.rowDividers.map { String(format: "%.3f", $0) })")
                let headerOK = grid.rows.first?.first?.contains("商品") == true
                let hasPrice = grid.rows.contains { $0.contains("660.00") }
                if grid.columnCount == 3 && headerOK && hasPrice {
                    print("  table-selftest: rule PASS")
                } else {
                    print("  table-selftest: rule FAIL (structure mismatch)")
                    failures += 1
                }
                renderOverlay(image: image, grid: grid, to: outDir.appendingPathComponent("table-overlay.png"))
                renderPin(grid: grid, to: outDir.appendingPathComponent("table-pin.png"))
                renderPanel(grid: grid, to: outDir.appendingPathComponent("table-panel.png"))
            } else {
                print("  table-selftest: rule FAIL (no table detected)")
                failures += 1
            }
        } else {
            print("table-selftest: rule FAIL (missing fixture or no text)")
            failures += 1
        }

        // 2. 合并表头：第一行「订单信息」跨两列，必须落成跨列格
        if let image = NSImage(contentsOf: fixtureDir.appendingPathComponent("merged.png"))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil),
           let result = recognize(image: image) {
            if let grid = TableDetector.detect(from: result) {
                print("  merged grid: \(grid.rowCount)x\(grid.columnCount) spans=\(grid.spans.count) confidence=\(String(format: "%.2f", grid.confidence))")
                for row in grid.rows { print("  | " + row.joined(separator: " | ")) }
                let headerOK = grid.rows.first?.first == "订单信息" && grid.rows.first?[1] == ""
                if grid.spans.count == 1 && headerOK {
                    print("  table-selftest: merged PASS")
                } else {
                    print("  table-selftest: merged FAIL (span mismatch)")
                    failures += 1
                }
                renderOverlay(image: image, grid: grid, to: outDir.appendingPathComponent("table-overlay-merged.png"))
                renderPin(grid: grid, to: outDir.appendingPathComponent("table-pin-merged.png"))
            } else {
                print("  table-selftest: merged FAIL (no table detected)")
                failures += 1
            }
        } else {
            print("table-selftest: merged FAIL (missing fixture or no text)")
            failures += 1
        }

        // 3. 普通段落：必须拒绝，不能硬造表格
        if let image = NSImage(contentsOf: fixtureDir.appendingPathComponent("paragraph.png"))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil),
           let result = recognize(image: image) {
            if TableDetector.detect(from: result) == nil {
                print("table-selftest: paragraph PASS (rejected)")
            } else {
                print("table-selftest: paragraph FAIL (built a fake table)")
                failures += 1
            }
        } else {
            print("table-selftest: paragraph FAIL (missing fixture or no text)")
            failures += 1
        }

        print(failures == 0 ? "table-selftest: PASS" : "table-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    private static func recognize(image: CGImage) -> OCRResult? {
        let semaphore = DispatchSemaphore(value: 0)
        var output: OCRResult?
        Task {
            output = try? await VisionOCRProvider().recognize(image: image, options: OCROptions())
            semaphore.signal()
        }
        semaphore.wait()
        return output
    }

    // MARK: - 证据图

    /// 原图 + 推断出的行列线
    private static func renderOverlay(image: CGImage, grid: TableGrid, to url: URL) {
        let size = NSSize(width: image.width, height: image.height)
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        let imageView = NSImageView(frame: container.bounds)
        imageView.image = NSImage(cgImage: image, size: size)
        imageView.imageScaling = .scaleAxesIndependently
        container.addSubview(imageView)
        let overlay = TableOverlayView(frame: container.bounds, grid: grid)
        overlay.autoresizingMask = [.width, .height]
        container.addSubview(overlay)
        save(container, to: url)
    }

    /// 表格贴图的内容视图：看格子、文字、框线是否对
    private static func renderPin(grid: TableGrid, to url: URL) {
        let size = NSSize(width: 600, height: 240)
        let view = PinTableView(frame: NSRect(origin: .zero, size: size), window: nil, grid: grid)
        save(view, to: url)
    }

    /// 截图内表格面板：看列宽、按钮、警告文案是否排得下
    private static func renderPanel(grid: TableGrid, to url: URL) {
        let panel = TablePanel(grid: grid)
        guard let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        save(content, to: url)
    }

    private static func save(_ view: NSView, to url: URL) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
            print("  evidence: \(url.lastPathComponent)")
        }
    }
}
