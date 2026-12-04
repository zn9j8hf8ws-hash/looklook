import AppKit

/// 截图工作流的唯一入口：防重入、权限检查、采集、交给会话。
@MainActor
final class CaptureController {

    static let shared = CaptureController()

    private var session: CaptureSession?
    private(set) var isRunning = false
    private var isRequestingPermission = false

    func trigger() {
        guard !isRunning, session == nil else {
            Log.capture.debug("capture ignored: session already running")
            return
        }
        guard !isRequestingPermission else { return }

        guard PermissionManager.hasScreenRecordingPermission else {
            isRequestingPermission = true
            let granted = PermissionManager.requestScreenRecordingPermission()
            isRequestingPermission = false
            if !granted {
                PermissionManager.presentScreenRecordingAlert()
                return
            }
            // 刚授权时系统通常要求重开应用，这里给出明确说明而不是假装成功
            presentAlert(title: "权限已申请",
                         message: "如果画面仍是空白，请退出并重新打开 looklook 后再截屏。")
            return
        }

        let settings = SettingsStore.shared.settings
        isRunning = true

        Task { @MainActor in
            do {
                let result = try await ScreenCapturer.captureAllDisplays(includeCursor: settings.capture.captureMouseCursor)
                let session = CaptureSession(result: result, settings: settings)
                session.onFinish = { [weak self] in
                    self?.session = nil
                    self?.isRunning = false
                }
                session.onRecordRequest = { region in
                    RecordingController.shared.begin(region: region)
                }
                session.onScrollCapture = { region in
                    ScrollCaptureController.shared.begin(region: region)
                }
                session.onError = { message in
                    Self.presentAlert(title: "操作未完成", message: message)
                }
                self.session = session
                session.start()
                Log.capture.info("capture session started with \(result.displays.count) display(s)")
            } catch {
                self.isRunning = false
                self.session = nil
                Log.capture.error("capture failed: \(ErrorCode.captureFailed, privacy: .public) \(String(describing: error), privacy: .public)")
                Self.presentAlert(title: "截图失败",
                                  message: "无法读取屏幕画面。\n请确认「屏幕录制」权限已勾选，然后重试。\n\n原因：\(error.localizedDescription)")
            }
        }
    }

    private func presentAlert(title: String, message: String) {
        Self.presentAlert(title: title, message: message)
    }

    static func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
