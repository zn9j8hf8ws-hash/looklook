import Foundation

/// 滚轮运动先验：把用户的滚轮输入累加成"预期位移"，只在能确定的时候给结论。
///
/// 单位约定（关键，避免把某台机器的倍率写死）：
/// - 滚轮事件给的是**点**（`scrollingDeltaY`，精确滚动时 1 点 ≈ 内容移动 1 点，本机实测 1.02，见 docs/PROGRESS.md 3.15）
/// - 先验输出的是**帧像素**：点数 × 本次采集的 pixels-per-point（Retina 2× 得 2，外接 1× 得 1，缩放模式是多少就是多少）
/// - 因此换机器、换分辨率、换缩放模式都不需要重新标定；只有换输入设备类型或换宿主应用的滚动倍增才需要重测
struct ScrollMotionPrior {

    /// 没有新事件超过这个时长就认为手势结束，先验作废
    static let settleInterval: TimeInterval = 0.45
    /// 少于这个点数不产生先验（微动不足以当裁判）
    static let minimumPoints: Double = 24
    /// 反向滚动时上一段至少要结清这么多点，避免来回抖动互相抵消
    static let directionFlipPoints: Double = 6

    private(set) var accumulatedPoints: Double = 0
    private var lastEventTime: TimeInterval = 0
    private var lastDirection: Int = 0

    /// 喂一个滚轮事件。`points` 为 0 或非精确滚动时调用 `reset()`，不要伪造先验。
    mutating func ingest(points: Double, at time: TimeInterval) {
        guard abs(points) > 0.01 else { return }
        let direction = points > 0 ? 1 : -1
        // 反向：先把上一段结清，再重新累计；不结清会让正负抵消成"没动"
        if lastDirection != 0, direction != lastDirection {
            accumulatedPoints = 0
        }
        lastDirection = direction
        accumulatedPoints += points
        lastEventTime = time
    }

    /// 手势是否已经停了（停手后不再累计）
    func isSettled(at time: TimeInterval) -> Bool {
        time - lastEventTime > Self.settleInterval
    }

    /// 预期位移（帧像素）。返回 nil 表示"没有可用的先验"，调用方应当只靠图像判断。
    /// - Parameter scale: 本次采集的 pixels-per-point，取自实际截到的帧与选区尺寸，不在代码里假设。
    func expectedPixels(scale: CGFloat, at time: TimeInterval) -> Int? {
        guard !isSettled(at: time) else { return nil }
        guard abs(accumulatedPoints) >= Self.minimumPoints else { return nil }
        let pixels = accumulatedPoints * Double(scale)
        guard abs(pixels) >= 1 else { return nil }
        return Int(pixels.rounded())
    }

    mutating func reset() {
        accumulatedPoints = 0
        lastDirection = 0
    }
}
