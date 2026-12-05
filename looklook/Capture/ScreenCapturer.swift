import AppKit
import CoreGraphics
import ScreenCaptureKit

struct CapturedDisplay {
    let displayID: UInt32
    /// SCDisplay.frame，quartz 全局点坐标。
    let quartzFrame: CGRect
    let pixelSize: CGSize
    let image: CGImage

    var geometry: DisplayGeometry {
        DisplayGeometry(displayID: displayID, quartzFrame: quartzFrame, pixelSize: pixelSize)
    }
}

struct DetectedWindow: Equatable {
    let windowID: UInt32
    let appName: String?
    let title: String?
    let quartzFrame: CGRect
}

struct CaptureResult {
    let displays: [CapturedDisplay]
    let windows: [DetectedWindow]
    let geometry: ScreenGeometry
}

enum CaptureError: Error {
    case noDisplay
    case permissionDenied
    case underlying(String)
}

enum ScreenCapturer {

    /// 最近一次抓屏的两段耗时（毫秒）：枚举窗口/显示器 与 逐屏取图。自检与日志共用。
    private(set) static var lastEnumerationMs: Double = 0
    private(set) static var lastCaptureMs: Double = 0
    private(set) static var lastWindowScanMs: Double = 0

    /// 主显示器高度（AppKit 世界），用于两套坐标互转。
    static func currentGeometry() -> ScreenGeometry {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return ScreenGeometry(primaryHeight: height)
    }

    static func screenFrameInQuartz(_ screen: NSScreen, geometry: ScreenGeometry) -> CGRect {
        geometry.quartzRect(fromAppKit: screen.frame)
    }

    /// 冻结画面：按显示器逐个采集（跨屏选区之后按交集合成），
    /// 保证 Retina 下按物理像素取图，避免「截图模糊」。
    static func captureAllDisplays(includeCursor: Bool = false) async throws -> CaptureResult {
        let geometry = currentGeometry()
        let enumerateStart = CACurrentMediaTime()
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.underlying("shareableContent: \(error.localizedDescription)")
        }
        guard !content.displays.isEmpty else { throw CaptureError.noDisplay }
        lastEnumerationMs = (CACurrentMediaTime() - enumerateStart) * 1000
        let captureStart = CACurrentMediaTime()

        let ownBundleID = Bundle.main.bundleIdentifier
        let ownApps = content.applications.filter { $0.bundleIdentifier == ownBundleID }

        // 多屏并行取图：各显示器互不依赖，串行等于把 N 屏的耗时相加
        let displays = content.displays
        let shots = try await withThrowingTaskGroup(of: (Int, CapturedDisplay).self) { group in
            for (index, display) in displays.enumerated() {
                group.addTask {
                    (index, try await captureOne(display: display,
                                                 ownApps: ownApps,
                                                 includeCursor: includeCursor))
                }
            }
            var ordered: [(Int, CapturedDisplay)] = []
            for try await shot in group { ordered.append(shot) }
            return ordered.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let captured = shots
        lastCaptureMs = (CACurrentMediaTime() - captureStart) * 1000

        let windowStart = CACurrentMediaTime()
        let windows = detectedWindows(from: content, geometry: geometry)
        lastWindowScanMs = (CACurrentMediaTime() - windowStart) * 1000
        return CaptureResult(displays: captured, windows: windows, geometry: geometry)
    }

    /// 单块屏取图：配置 + 一次全分辨率截图（Retina 按物理像素，不缩放）
    private static func captureOne(display: SCDisplay,
                                   ownApps: [SCRunningApplication],
                                   includeCursor: Bool) async throws -> CapturedDisplay {
        let filter = SCContentFilter(display: display,
                                     excludingApplications: ownApps,
                                     exceptingWindows: [])
        let scale = scaleFactor(for: display.displayID)
        let pixelSize = CGSize(width: (display.frame.width * scale).rounded(),
                               height: (display.frame.height * scale).rounded())

        let config = SCStreamConfiguration()
        config.width = Int(max(1, pixelSize.width))
        config.height = Int(max(1, pixelSize.height))
        config.showsCursor = includeCursor
        config.scalesToFit = false
        config.captureResolution = .best

        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                   configuration: config)
            return CapturedDisplay(displayID: display.displayID,
                                   quartzFrame: display.frame,
                                   pixelSize: CGSize(width: image.width, height: image.height),
                                   image: image)
        } catch {
            throw CaptureError.underlying("screenshot display \(display.displayID): \(error.localizedDescription)")
        }
    }

    private static func scaleFactor(for displayID: CGDirectDisplayID) -> CGFloat {
        for screen in NSScreen.screens {
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            if number?.uint32Value == displayID {
                return screen.backingScaleFactor
            }
        }
        return NSScreen.main?.backingScaleFactor ?? 2
    }

    /// 窗口吸附使用系统窗口信息，不依赖辅助功能授权（基线 §3.5）。
    private static func detectedWindows(from content: SCShareableContent,
                                        geometry: ScreenGeometry) -> [DetectedWindow] {
        let ownBundleID = Bundle.main.bundleIdentifier
        let desktopLevelWindows = content.windows.filter { window in
            guard window.isOnScreen else { return false }
            guard window.windowLayer == 0 else { return false }
            guard window.frame.width >= 40, window.frame.height >= 40 else { return false }
            if let bundleID = window.owningApplication?.bundleIdentifier, bundleID == ownBundleID { return false }
            if window.owningApplication?.applicationName == "Window Server" { return false }
            return true
        }
        // 面积小的窗口优先（更贴近用户意图），避免总被全屏窗口盖住
        return desktopLevelWindows
            .sorted { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) }
            .map { window in
                DetectedWindow(windowID: window.windowID,
                               appName: window.owningApplication?.applicationName,
                               title: window.title,
                               quartzFrame: window.frame)
            }
    }
}

enum WindowDetector {

    /// 命中点所在的最上层窗口（列表已按面积升序，取包含该点且面积最小者）。
    static func window(at point: CGPoint, in windows: [DetectedWindow]) -> DetectedWindow? {
        windows.first { $0.quartzFrame.contains(point) }
    }
}
