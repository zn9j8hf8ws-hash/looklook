import CoreGraphics

/// 长图钉图前的尺寸换算：钉图窗口按点尺寸开，屏幕可见区域会把它夹住，
/// 所以先等比缩到「不超过可见区域的 90%」。纯函数，便于单测。
enum LongShotPinFit {

    static func pointSize(pixelSize: CGSize, scale: CGFloat, visible: CGSize) -> CGSize {
        let factor = max(1, scale)
        let natural = CGSize(width: pixelSize.width / factor, height: pixelSize.height / factor)
        guard natural.width > 0, natural.height > 0 else { return .zero }
        let ratio = min(1, min(visible.width * 0.9 / natural.width, visible.height * 0.9 / natural.height))
        return CGSize(width: (natural.width * ratio).rounded(), height: (natural.height * ratio).rounded())
    }
}
