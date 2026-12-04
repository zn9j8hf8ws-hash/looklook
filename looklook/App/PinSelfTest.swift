import AppKit

/// `--selftest-pin`：把三种贴图窗口真开起来截图，补齐 P0 审计里没有证据的贴图界面。
///
/// 只验证视觉：开窗、截图、关窗。不写用户目录，不改任何设置。
@MainActor
enum PinSelfTest {

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failures = 0
        var windows: [PinWindow] = []

        // 图片贴图：480×300 点
        if let image = SelfTestShot.sampleImage(width: 960, height: 600) {
            let size = CGSize(width: 480, height: 300)
            let window = PinWindow(content: .image(image), baseSize: size,
                                   frame: CGRect(origin: CGPoint(x: 120, y: 120), size: size))
            windows.append(window)
            if SelfTestShot.window(window, to: dir.appendingPathComponent("pin-image.png")) {
                print("pin-selftest: image 480x300 -> ok")
            } else {
                print("pin-selftest: image FAIL"); failures += 1
            }
        } else {
            print("pin-selftest: 样张生成失败"); failures += 1
        }

        // 文字贴图：跟真实入口同一份样式（默认文字样式）
        let style = AnnotationStyle.default(for: .text)
        let text = "贴图文字：行距、字号、背景填充都要能看清。\n第二行用来核对换行后的对齐。"
        let textSize = CGSize(width: 420, height: 120)
        let textWindow = PinWindow(content: .text(text, style), baseSize: textSize,
                                   frame: CGRect(origin: CGPoint(x: 120, y: 120), size: textSize))
        windows.append(textWindow)
        if SelfTestShot.window(textWindow, to: dir.appendingPathComponent("pin-text.png")) {
            print("pin-selftest: text 420x120 -> ok")
        } else {
            print("pin-selftest: text FAIL"); failures += 1
        }

        // 表格贴图：4 行 3 列，跟 --selftest-table 的样张同构
        let grid = TableGrid(rows: [["商品名称", "单价", "数量"],
                                    ["电脑桌 B", "660.00", "45"],
                                    ["办公椅", "320.00", "12"],
                                    ["文件柜", "480.00", "8"]],
                             confidence: 0.98,
                             warnings: [],
                             columnDividers: [],
                             rowDividers: [])
        let tableSize = CGSize(width: 520, height: 200)
        let tableWindow = PinWindow(content: .table(grid), baseSize: tableSize,
                                    frame: CGRect(origin: CGPoint(x: 120, y: 120), size: tableSize))
        windows.append(tableWindow)
        if SelfTestShot.window(tableWindow, to: dir.appendingPathComponent("pin-table.png")) {
            print("pin-selftest: table 520x200 -> ok")
        } else {
            print("pin-selftest: table FAIL"); failures += 1
        }

        if !Self.borderMatrix(dir) { failures += 1 }

        for window in windows {
            window.orderOut(nil)
            window.close()
        }

        print(failures == 0 ? "pin-selftest: PASS" : "pin-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    /// 描边参数冻结前的背景矩阵：白 / 黑 / 高饱和红，三种底上都要能看出边，又不能抢眼。
    /// 只出图，不做数值断言——"清不清晰、抢不抢眼"是视觉判断，交给证据图。
    private static func borderMatrix(_ dir: URL) -> Bool {
        guard let sample = SelfTestShot.sampleImage(width: 560, height: 320) else {
            print("pin-selftest: 背景矩阵样张失败")
            return false
        }
        let canvas = NSSize(width: 360, height: 240)
        let content = NSRect(x: 40, y: 40, width: 280, height: 160)
        let backdrops: [(String, NSColor)] = [
            ("white", .white),
            ("black", .black),
            ("red", NSColor(srgbRed: 0.96, green: 0.21, blue: 0.18, alpha: 1)),
        ]
        var ok = true
        for (name, color) in backdrops {
            let root = BackdropView(frame: NSRect(origin: .zero, size: canvas))
            root.fillColor = color
            let image = NSImageView(frame: content)
            image.image = NSImage(cgImage: sample, size: content.size)
            image.imageScaling = .scaleAxesIndependently
            let overlay = PinBorderOverlay(frame: content)
            root.addSubview(image)
            root.addSubview(overlay)
            let url = dir.appendingPathComponent("pin-bg-\(name).png")
            if SelfTestShot.view(root, to: url) {
                print("pin-selftest: 背景 \(name) -> ok")
            } else {
                print("pin-selftest: 背景 \(name) FAIL")
                ok = false
            }
        }
        return ok
    }
}

/// 纯色底：不用 layer，走 cacheDisplay 才能把子视图（图片 + 描边）一起画进图里
private final class BackdropView: NSView {
    var fillColor: NSColor = .white

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        bounds.fill()
    }
}
