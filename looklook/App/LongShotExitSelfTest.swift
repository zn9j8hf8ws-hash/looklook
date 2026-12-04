import AppKit

/// `--selftest-longshot-exit`：长截图收尾面板的视觉证据。
///
/// 这个面板平时只在采集结束那一刻出现，没有入口就会被漏掉。这里直接按两种典型尺寸开窗截图：
/// 普通长图（窄）与超长图（分段存盘的情况）。
@MainActor
enum LongShotExitSelfTest {

    static func run(directory: String) -> Int32 {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failures = 0

        let cases: [(String, CGSize)] = [
            ("longshot-exit-normal.png", CGSize(width: 1200, height: 4800)),
            ("longshot-exit-tall.png", CGSize(width: 1280, height: 22000))
        ]

        for (name, size) in cases {
            let panel = LongShotExitPanel(imageSize: size)
            panel.show(detail: "贴图会缩到 0.9 屏高 · 识别文字可直接转表格")
            if SelfTestShot.window(panel, to: dir.appendingPathComponent(name)) {
                print("longshot-exit-selftest: \(name) -> ok")
            } else {
                print("longshot-exit-selftest: \(name) FAIL"); failures += 1
            }
            panel.orderOut(nil)
            panel.close()
        }

        let hud = ScrollCaptureHUD()
        hud.update(height: 4860, screens: 3.6)
        if SelfTestShot.window(hud, to: dir.appendingPathComponent("longshot-hud.png")) {
            print("longshot-exit-selftest: longshot-hud.png -> ok")
        } else {
            print("longshot-exit-selftest: longshot-hud.png FAIL"); failures += 1
        }
        hud.orderOut(nil)

        print(failures == 0 ? "longshot-exit-selftest: PASS" : "longshot-exit-selftest: FAIL")
        return failures == 0 ? 0 : 1
    }
}
