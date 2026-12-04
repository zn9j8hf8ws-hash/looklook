import AppKit
import CoreGraphics

/// 增量拼接画布：每接一帧只把新露出来的那条画上去，不保留全部帧。
///
/// **借鉴 ScrollSnap（https://github.com/brkgng/ScrollSnap，MIT License）的 `StitchingWorker`**：
/// - 只追加增长部分（`growth`），内存是 O(结果尺寸) 而不是 O(帧数 × 屏高)
/// - 回滚时保留已采集的范围，只接下方新内容，不会把拼好的部分缩回去
/// - `refresh` 重画上一段的尾部：异步加载的内容常常在下一帧才画好，重画一次能补上
/// - 某一帧认不出滚动量时保留上一个可靠锚点，后面还能接上
@MainActor
final class ScrollCanvas {

    private(set) var image: CGImage?
    private(set) var height = 0
    /// 有没有出现过「认不出滚动量」的帧（用于提示可能有缺块）
    private(set) var hasUnmatchedFrame = false

    private var previous: CGImage?
    private var position = 0
    private var lastAppendHeight = 0
    private var scale: CGFloat = 2

    func start(with frame: CGImage, scale: CGFloat) {
        image = frame
        previous = frame
        height = frame.height
        position = 0
        lastAppendHeight = 0
        hasUnmatchedFrame = false
        self.scale = max(1, scale)
    }

    /// 接一帧；返回是否真的长高了
    @discardableResult
    func add(_ frame: CGImage) -> Bool {
        guard let base = image, let anchor = previous else {
            start(with: frame, scale: scale)
            return true
        }
        guard let estimate = ScrollOffsetEstimator.estimate(current: frame, previous: anchor),
              estimate.isConfident else {
            hasUnmatchedFrame = true
            return false        // 锚点不动，等下一帧追上来
        }

        let nextPosition = position + estimate.offset
        let growth = nextPosition + frame.height - base.height
        // 上次追加的尾巴在视口上半部分时，允许重画（异步内容可能刚画好）
        let refresh = growth >= 0 && lastAppendHeight + growth <= frame.height / 2 ? lastAppendHeight : 0

        if growth > 0 || refresh > 0 {
            guard let result = composite(base: base, next: frame, growth: growth, replacing: refresh) else {
                hasUnmatchedFrame = true
                return false
            }
            image = result
            height = result.height
        }
        position = nextPosition
        lastAppendHeight = max(0, growth)
        previous = frame
        hasUnmatchedFrame = false
        return growth > 0
    }

    private func composite(base: CGImage, next: CGImage, growth: Int, replacing: Int) -> CGImage? {
        guard base.width == next.width else { return nil }
        let stripHeight = growth + replacing
        guard stripHeight > 0, stripHeight <= next.height,
              let strip = next.cropping(to: CGRect(x: 0, y: next.height - stripHeight,
                                                   width: next.width, height: stripHeight)),
              let context = CGContext(data: nil, width: base.width, height: base.height + growth,
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(base, in: CGRect(x: 0, y: growth, width: base.width, height: base.height))
        context.draw(strip, in: CGRect(x: 0, y: 0, width: strip.width, height: strip.height))
        return context.makeImage()
    }
}
