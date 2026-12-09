import AppKit

/// 一张钉图的内容。
///
/// 手册 §6 要求「不要把不同内容强行渲染成位图」：图片是位图，文字保留字符串+样式，
/// 文件保留 URL，各自有自己的显示方式，只是共用同一个窗口/管理层。
enum PinContent {
    case image(CGImage)
    case text(String, AnnotationStyle)
    /// 表格钉图存结构化二维数据，不是渲染位图
    case table(TableGrid)
    case file(URL)

    var kind: Kind {
        switch self {
        case .image: return .image
        case .text: return .text
        case .table: return .table
        case .file: return .file
        }
    }

    enum Kind: String {
        case image, text, table, file
    }
}

/// 钉图的纯几何计算，脱离窗口也能测。
enum PinGeometry {

    static let minScale: CGFloat = 0.1
    static let maxScale: CGFloat = 6

    /// 一档缩放 10%：幅度小到能停住，又不至于滑半天没反应
    static let stepFactor: CGFloat = 1.1

    /// 按“档”缩放，而不是按原始 delta 连续指数——后者在触控板上一次滑动就冲到上下限
    static func scaled(_ scale: CGFloat, steps: Int) -> CGFloat {
        min(maxScale, max(minScale, scale * pow(stepFactor, CGFloat(steps))))
    }

    /// 透明度：⌥+滚轮，一档 8%，0.2 到 1（不做全透明，否则用户找不到钉图）
    static func opacity(_ value: CGFloat, steps: Int) -> CGFloat {
        min(1, max(0.2, value + CGFloat(steps) * 0.08))
    }

    /// 新钉图放在鼠标附近，并整体夹进屏幕可见区域
    static func origin(centeredAt point: CGPoint, size: CGSize, in visible: CGRect) -> CGPoint {
        var x = point.x - size.width / 2
        var y = point.y - size.height / 2
        x = min(max(visible.minX, x), visible.maxX - size.width)
        y = min(max(visible.minY, y), visible.maxY - size.height)
        return CGPoint(x: x, y: y)
    }

    /// 多张钉图依次错开 24pt，避免完全重叠看不出有几张
    static func cascaded(_ origin: CGPoint, index: Int, size: CGSize, in visible: CGRect) -> CGPoint {
        let step = CGFloat(index % 8) * 24
        return Self.origin(centeredAt: CGPoint(x: origin.x + size.width / 2 + step,
                                               y: origin.y + size.height / 2 - step),
                           size: size,
                           in: visible)
    }
}


/// 钉图滚轮闸门：把连续滚轮事件换成“档”。
///
/// 截图那边的教训同样适用：原始 delta 直接喂给指数映射，触控板一次滑动几十个事件，
/// 几毫秒就顶到 6 倍或 0.1 倍。这里的规则：
/// - 鼠标滚轮（非精确）：一格一档，系统已经按格发事件，不连接也没法累计；
/// - 触控板（精确）：累计滑动距离，每 40pt 走一档，单个事件最多出一档；
/// - 惯性阶段一律忽略；手势开始/结束清空累计；停手 0.25s 也算新手势。
struct PinZoomGate {

    static let pointsPerStep: CGFloat = 40
    static let idleGap: TimeInterval = 0.25

    private var accumulated: CGFloat = 0
    private var lastEventTime: TimeInterval = -.greatestFiniteMagnitude

    mutating func reset() {
        accumulated = 0
        lastEventTime = -.greatestFiniteMagnitude
    }

    /// 返回这一事件该走几档（-1/0/+1），0 表示被吞掉
    mutating func steps(now: TimeInterval,
                        phase: NSEvent.Phase,
                        momentumPhase: NSEvent.Phase,
                        isPrecise: Bool,
                        delta: CGFloat) -> Int {
        if !momentumPhase.isEmpty {
            lastEventTime = now
            return 0
        }
        if phase.contains(.began) || phase.contains(.mayBegin) {
            accumulated = 0
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            accumulated = 0
            lastEventTime = now
            return 0
        }
        if now - lastEventTime > Self.idleGap {
            accumulated = 0
        }
        lastEventTime = now

        if !isPrecise {
            guard abs(delta) > 0.2 else { return 0 }
            return delta > 0 ? 1 : -1
        }

        accumulated += delta
        guard abs(accumulated) >= Self.pointsPerStep else { return 0 }
        let step = accumulated > 0 ? 1 : -1
        accumulated -= CGFloat(step) * Self.pointsPerStep
        return step
    }
}
