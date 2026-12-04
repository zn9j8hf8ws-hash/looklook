import AppKit
import CoreGraphics

/// 长截图自检/单测共用的「合成长页面」。
///
/// 之所以不用等距条纹：等距图案在整数像素平移下会出现大量零误差的等价解，
/// 估算器只能在 299/300/301 之间随便挑一个，测出来的偏差并不代表算法有问题。
/// 这里铺「伪文字」——每行一串高度 2–6 的小块、起点和宽度都不重复，纵向细粒度足够，
/// 对齐偏 1 像素就会立刻体现成误差。
enum ScrollTestPage {

    static func render(width: Int = 640, height: Int = 2400) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % 1000)
        }

        for line in stride(from: 0, to: height, by: 18) {
            var x = 6
            let bars = 14 + next() % 8
            for _ in 0..<bars {
                let barWidth = 3 + next() % 12
                let barHeight = 2 + next() % 5
                let dy = next() % 7
                let shade = CGFloat(next() % 6) / 7.0
                context.setFillColor(NSColor(white: shade, alpha: 1).cgColor)
                context.fill(CGRect(x: x, y: height - line - dy - barHeight, width: barWidth, height: barHeight))
                x += barWidth + 2 + next() % 6
                if x > width - 20 { break }
            }
        }
        return context.makeImage()!
    }

    /// 固定表头：顶部一条不随滚动变化的栏
    static func header(width: Int, height: Int = 90) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor(white: 0.86, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(NSColor(white: 0.2, alpha: 1).cgColor)
        context.fill(CGRect(x: 12, y: height - 40, width: 180, height: 18))
        context.fill(CGRect(x: width - 120, y: height - 34, width: 60, height: 10))
        return context.makeImage()!
    }
}
