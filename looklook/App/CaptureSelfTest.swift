import AppKit
import Foundation

/// 非 UI 自检入口：`looklook --selftest-capture <输出路径>`。
/// 用于在授权后快速验证「采集 → 像素尺寸 → 编码落盘 → 回读」链路，
/// 不参与产品功能，只在命令行参数存在时执行。
enum CaptureSelfTest {

    static func run(outputPath: String) -> Int32 {
        guard PermissionManager.hasScreenRecordingPermission else {
            print("permission: denied")
            print("hint: 系统设置 → 隐私与安全性 → 屏幕录制 → 勾选 looklook，然后重开应用")
            return 2
        }
        print("permission: granted")

        var status: Int32 = 1
        let semaphore = DispatchSemaphore(value: 0)

        Task.detached {
            do {
                let result = try await ScreenCapturer.captureAllDisplays()
                print("displays: \(result.displays.count)")
                for display in result.displays {
                    print("display \(display.displayID) frame=\(display.quartzFrame) pixels=\(display.pixelSize)")
                }
                guard let primary = result.displays.first else {
                    print("error: no display captured")
                    status = 3
                    semaphore.signal()
                    return
                }
                let url = URL(fileURLWithPath: outputPath)
                do {
                    try ImageEncoder.write(primary.image, to: url, format: .png)
                    print("wrote: \(url.path) verified=\(ImageEncoder.verify(url))")
                    status = 0
                } catch {
                    print("error: encode failed \(error)")
                    status = 1
                }
            } catch {
                print("error: capture failed \(error)")
                status = 1
            }
            semaphore.signal()
        }

        semaphore.wait()
        return status
    }
}
