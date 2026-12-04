import AppKit

/// `--selftest-record-flow`：走一遍控制器真实链路
/// （HUD → 启动 → 录 2.5s → 停止 → 存到 ~/Movies），只跳过人工框选。
enum RecordFlowSelfTest {

    private final class State {
        var url: URL?
        var done = false
    }

    private static func pump(until done: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return done()
    }

    static func run() -> Int32 {
        guard PermissionManager.hasScreenRecordingPermission else {
            print("FAIL: 缺少屏幕录制权限")
            return 1
        }
        let state = State()
        let region = CGRect(x: 40, y: 40, width: 640, height: 360)
        MainActor.assumeIsolated {
            RecordingController.shared.beginForSelfTest(region: region, seconds: 2.5) { url in
                state.url = url
                state.done = true
            }
        }
        guard pump(until: { state.done }, timeout: 25) else {
            print("FAIL: 流程超时")
            return 1
        }
        guard let url = state.url else {
            print("FAIL: 没有拿到录制文件")
            return 1
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        print("## 控制器链路自检")
        print("- 文件：`\(url.path)`")
        print("- 大小：\(size / 1024) KB")
        let passed = size > 10_000
        print(passed ? "PASS" : "FAIL")
        return passed ? 0 : 1
    }
}
