import AppKit

/// 截图工作流的唯一入口：防重入、权限检查、采集、交给会话。
///
/// 叠层截图：同一时间最多两层。第一层正在框选时再按一次快捷键，
/// 新的一层把「第一层的遮罩 + 工具条」当作画面内容截下来（取图不再排除自家 App），
/// Esc 一层一层退。内存代价是每层一张全屏位图，所以只给两层。
@MainActor
final class CaptureController {

    static let shared = CaptureController()

    /// 底 → 顶。末位是当前拿到焦点的那一层。
    private var sessions: [CaptureSession] = []
    /// 正在采集（已触发、还没建会话）。这段时间再按快捷键直接忽略。
    private var isCapturing = false
    private var isRequestingPermission = false

    var isRunning: Bool { !sessions.isEmpty || isCapturing }
    var layerCount: Int { sessions.count }

    func trigger() {
        guard !isCapturing else {
            Log.capture.debug("capture ignored: already capturing")
            return
        }
        // 两层已经在屏上：不再叠，闪一下菜单栏图标告诉用户"到顶了"
        guard sessions.count <= CaptureLayer.maxDepth else {
            Log.capture.debug("capture ignored: layer limit reached")
            flashStatusIcon()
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
        isCapturing = true
        let depth = sessions.count

        Task { @MainActor in
            do {
                // 旧一层这时还在屏上，会被一起拍进底片——正是"二次截图"要的效果
                let result = try await ScreenCapturer.captureAllDisplays(includeCursor: settings.capture.captureMouseCursor)
                // 先把层号落好，会话里新建的窗口才会用对层级
                CaptureLayer.depth = depth
                let session = CaptureSession(result: result, settings: settings, layerDepth: depth)
                session.onFinish = { [weak self] in
                    self?.handleFinish(of: session)
                }
                session.onRecordRequest = { region in
                    RecordingController.shared.begin(region: region)
                }
                session.onScrollCapture = { region in
                    // 长截图要驱动页面滚动，会把下面那层的冻结画面滚乱，只允许第一层用
                    guard session.layerDepth == 0 else {
                        Self.presentAlert(title: "这一层不能长截图",
                                          message: "长截图要滚动页面，会把下面那层的画面滚花。先按 Esc 退回第一层再截。")
                        return
                    }
                    ScrollCaptureController.shared.begin(region: region)
                }
                session.onError = { message in
                    Self.presentAlert(title: "操作未完成", message: message)
                }
                self.sessions.append(session)
                self.isCapturing = false
                session.start()
                Log.capture.info("capture session started: layer \(depth), \(result.displays.count) display(s)")
            } catch {
                self.isCapturing = false
                CaptureLayer.depth = max(0, self.sessions.count - 1)
                Log.capture.error("capture failed: \(ErrorCode.captureFailed, privacy: .public) \(String(describing: error), privacy: .public)")
                Self.presentAlert(title: "截图失败",
                                  message: "无法读取屏幕画面。\n请确认「屏幕录制」权限已勾选，然后重试。\n\n原因：\(error.localizedDescription)")
            }
        }
    }

    /// 一层结束：从栈里摘掉，把焦点还给下面那层；没有下层就彻底收工
    private func handleFinish(of session: CaptureSession) {
        sessions.removeAll { $0 === session }
        CaptureLayer.depth = 0
        guard let top = sessions.last else { return }
        CaptureLayer.depth = top.layerDepth
        top.resumeAfterUncover()
    }

    private func flashStatusIcon() {
        (NSApp.delegate as? AppDelegate)?.flashStatusIcon()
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
