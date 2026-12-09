import AppKit

/// `--selftest-pin`：把三种钉图窗口真开起来截图，补齐 P0 审计里没有证据的钉图界面。
///
/// 只验证视觉：开窗、截图、关窗。不写用户目录，不改任何设置。
@MainActor
enum PinSelfTest {

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failures = 0
        var windows: [PinWindow] = []

        // 图片钉图：480×300 点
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

        // 文字钉图：跟真实入口同一份样式（默认文字样式）
        let style = AnnotationStyle.default(for: .text)
        let text = "钉图文字：行距、字号、背景填充都要能看清。\n第二行用来核对换行后的对齐。"
        let textSize = CGSize(width: 420, height: 120)
        let textWindow = PinWindow(content: .text(text, style), baseSize: textSize,
                                   frame: CGRect(origin: CGPoint(x: 120, y: 120), size: textSize))
        windows.append(textWindow)
        if SelfTestShot.window(textWindow, to: dir.appendingPathComponent("pin-text.png")) {
            print("pin-selftest: text 420x120 -> ok")
        } else {
            print("pin-selftest: text FAIL"); failures += 1
        }

        // 表格钉图：4 行 3 列，跟 --selftest-table 的样张同构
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
        if !Self.lifecycle() { failures += 1 }
        if !Self.transform() { failures += 1 }
        if !Self.output(dir) { failures += 1 }
        if !Self.contentSwap() { failures += 1 }

        for window in windows {
            window.orderOut(nil)
            window.close()
        }

        print(failures == 0 ? "pin-selftest: PASS" : "pin-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }

    /// 组织动作的状态机：锁定 → 关闭 → 恢复 → 关其他 → 关全部。
    /// 这些是纯状态，不靠截图判断，直接断言数量与标记。
    private static func lifecycle() -> Bool {
        let manager = PinManager.shared
        var ok = true
        func expect(_ condition: Bool, _ name: String) {
            print("pin-selftest: \(name) -> \(condition ? "ok" : "FAIL")")
            if !condition { ok = false }
        }
        guard let sample = SelfTestShot.sampleImage(width: 240, height: 160) else {
            print("pin-selftest: 生命周期样张失败")
            return false
        }
        let size = CGSize(width: 120, height: 80)
        // 先清干净，避免上一轮残留影响计数
        manager.resetAll()

        let first = manager.pin(image: sample, pointSize: size)
        let second = manager.pin(image: sample, pointSize: size)
        expect(manager.count == 2, "开两张 count=2")

        guard let first else {
            print("pin-selftest: 第一张没建起来 FAIL")
            return false
        }
        first.setLocked(true)
        expect(first.isLocked, "锁定生效")

        manager.close(first)
        expect(manager.count == 1, "关闭一张 count=1")
        expect(manager.canRestore, "关闭后可恢复")

        let restored = manager.restoreLast()
        expect(restored != nil && manager.count == 2, "恢复后 count=2")
        expect(restored?.isLocked == true, "恢复保留锁定状态")

        guard let keeper = restored else {
            print("pin-selftest: 恢复出来的窗口拿不到 FAIL")
            return false
        }
        manager.closeOthers(keeping: keeper)
        expect(manager.count == 1 && manager.pins.first === keeper, "关其他只留当前")

        manager.closeAll(confirming: false)
        expect(manager.count == 0, "关全部 count=0")

        _ = manager.restoreLast()
        _ = manager.restoreLast()
        _ = manager.restoreLast()
        expect(manager.count >= 1, "连续恢复能找回")
        manager.resetAll()
        expect(manager.count == 0 && !manager.canRestore, "收尾清空")
        _ = second
        return ok
    }

    /// 变换：90° 旋转换宽高、翻转翻标记、缩放跟着旋转后的基准走、重置回原样
    private static func transform() -> Bool {
        var ok = true
        func expect(_ condition: Bool, _ name: String) {
            print("pin-selftest: \(name) -> \(condition ? "ok" : "FAIL")")
            if !condition { ok = false }
        }
        guard let sample = SelfTestShot.sampleImage(width: 240, height: 160) else {
            print("pin-selftest: 变换样张失败")
            return false
        }
        let size = CGSize(width: 240, height: 160)
        let window = PinWindow(content: .image(sample), baseSize: size,
                               frame: CGRect(origin: CGPoint(x: 100, y: 100), size: size))
        window.rotateQuarter()
        expect(window.rotation == 1 && window.frame.width == 160 && window.frame.height == 240,
               "旋转 90° 宽高互换")
        window.flip(horizontal: true)
        expect(window.flipH, "左右翻转置位")
        window.applyScale(2)
        expect(abs(window.frame.width - 320) < 0.5 && abs(window.frame.height - 480) < 0.5,
               "旋转后缩放仍按比例")
        window.resetTransform()
        expect(window.rotation == 0 && !window.flipH && !window.flipV && window.scale == 1,
               "重置回到原状态")
        expect(abs(window.frame.width - 240) < 0.5 && abs(window.frame.height - 160) < 0.5,
               "重置恢复原始尺寸")

        let textWindow = PinWindow(content: .text("锁定与变换", AnnotationStyle.default(for: .text)),
                                   baseSize: CGSize(width: 220, height: 90),
                                   frame: CGRect(origin: .zero, size: CGSize(width: 220, height: 90)))
        textWindow.rotateQuarter()
        expect(!textWindow.supportsTransform && textWindow.rotation == 0, "文字钉图不参与旋转")
        window.orderOut(nil)
        textWindow.orderOut(nil)
        return ok
    }

    /// 输出：复制进剪贴板、保存到指定目录、文件真能再读出来
    private static func output(_ dir: URL) -> Bool {
        var ok = true
        func expect(_ condition: Bool, _ name: String) {
            print("pin-selftest: \(name) -> \(condition ? "ok" : "FAIL")")
            if !condition { ok = false }
        }
        guard let sample = SelfTestShot.sampleImage(width: 240, height: 160) else { return false }
        let size = CGSize(width: 240, height: 160)
        let imagePin = PinWindow(content: .image(sample), baseSize: size,
                                 frame: CGRect(origin: .zero, size: size))
        let outDir = dir.appendingPathComponent("output", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let imageURL = PinManager.shared.save(imagePin, to: outDir)
        expect(imageURL != nil && FileManager.default.fileExists(atPath: imageURL?.path ?? ""),
               "图片保存落盘")
        expect(imageURL.map { ImageEncoder.verify($0) } ?? false, "保存的 PNG 能再解码")

        let textPin = PinWindow(content: .text("输出自检", AnnotationStyle.default(for: .text)),
                                baseSize: CGSize(width: 200, height: 80),
                                frame: CGRect(x: 0, y: 0, width: 200, height: 80))
        let textURL = PinManager.shared.save(textPin, to: outDir)
        let written = textURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        expect(written == "输出自检", "文字保存内容一致")

        PinManager.shared.copyContent(of: imagePin)
        expect(NSPasteboard.general.data(forType: .tiff) != nil || NSPasteboard.general.data(forType: .png) != nil,
               "复制图片进剪贴板")

        PinManager.shared.copyContent(of: textPin)
        expect(NSPasteboard.general.string(forType: .string) == "输出自检", "复制文字进剪贴板")

        imagePin.orderOut(nil)
        textPin.orderOut(nil)
        return ok
    }

    /// 内容：钉剪贴板文字、替换内容后位置大小不变
    private static func contentSwap() -> Bool {
        var ok = true
        func expect(_ condition: Bool, _ name: String) {
            print("pin-selftest: \(name) -> \(condition ? "ok" : "FAIL")")
            if !condition { ok = false }
        }
        PinManager.shared.resetAll()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("自检文字", forType: .string)
        expect(PinManager.shared.pinClipboardText(), "钉剪贴板文字")

        guard let sample = SelfTestShot.sampleImage(width: 240, height: 160) else { return false }
        let size = CGSize(width: 240, height: 160)
        let window = PinWindow(content: .image(sample), baseSize: size,
                               frame: CGRect(x: 50, y: 60, width: 240, height: 160))
        let before = window.frame
        window.replaceContent(.text("换成了文字", AnnotationStyle.default(for: .text)))
        expect(window.frame == before, "替换内容后位置大小不变")
        if case .text = window.content {} else { expect(false, "替换后内容类型是文字") }
        expect(window.frame == before, "替换后窗口没动")

        window.replaceContent(.image(sample))
        if case .image = window.content {} else { expect(false, "能再换回图片") }

        window.orderOut(nil)
        PinManager.shared.resetAll()
        return ok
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
