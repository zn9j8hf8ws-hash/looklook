import AppKit
import CoreGraphics
import CoreMedia

/// 全局监听鼠标按下，只用于录制时打点击光圈。
///
/// 需要「辅助功能」授权：没授权就拿不到别的 App 里的点击，录制照常进行，只是没有光圈。
final class ClickMonitor {

    struct Click {
        let time: CMTime      // 与录制时间轴同一时钟（host clock 原始值）
        let point: CGPoint    // quartz 全局坐标
        let isRight: Bool
    }

    private var monitor: Any?
    private var onEvent: ((Click) -> Void)?

    static var isTrusted: Bool { AXIsProcessTrusted() }

    func start(onEvent: @escaping (Click) -> Void) {
        guard monitor == nil else { return }
        self.onEvent = onEvent
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return }
            let location = NSEvent.mouseLocation
            let quartz = ScreenGeometry(primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
                .quartzPoint(fromAppKit: location)
            let time = CMTime(seconds: event.timestamp, preferredTimescale: 1_000_000)
            let isRight = event.type == .rightMouseDown
            self.onEvent?(Click(time: time, point: quartz, isRight: isRight))
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onEvent = nil
    }
}
