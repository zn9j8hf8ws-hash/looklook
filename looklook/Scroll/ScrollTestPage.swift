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

    /// 固定栏（表头/底栏）：整条不随滚动变化，但要有文字图标那样的结构，
    /// 否则会被边带检测当成「空白」，而真实网页的固定栏绝不会是纯色一块。
    static func header(width: Int, height: Int = 90) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        var seed: UInt64 = 0x2545_F491_4F6C_DD1D
        func next() -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % 1000)
        }

        // 上下留边，中间铺几行「文字/图标」块，高度 2–6
        let lines = max(1, height / 14)
        for line in 0..<lines {
            let y = height - 4 - (line + 1) * (height / (lines + 1))
            var x = 8
            while x < width - 24 {
                let barWidth = 6 + next() % 30
                let barHeight = 2 + next() % 5
                context.setFillColor(NSColor(white: 0.1 + CGFloat(next() % 5) / 12.0, alpha: 1).cgColor)
                context.fill(CGRect(x: x, y: y - barHeight, width: barWidth, height: barHeight))
                x += barWidth + 4 + next() % 10
            }
        }
        // 竖向细分隔线：保证每一行都有水平方向的结构（真实固定栏有图标、分隔线），
        // 否则行间空白会被边带检测当成「无结构」而把条带切短
        context.setFillColor(NSColor(white: 0.35, alpha: 1).cgColor)
        var divider = 24
        while divider < width - 8 {
            context.fill(CGRect(x: divider, y: 2, width: 2, height: height - 4))
            divider += 24
        }
        return context.makeImage()!
    }
}
