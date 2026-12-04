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

        for window in windows {
            window.orderOut(nil)
            window.close()
        }

        print(failures == 0 ? "pin-selftest: PASS" : "pin-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }
}
