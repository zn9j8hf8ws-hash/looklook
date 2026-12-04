import Foundation

/// 滚轮调节闸门：一次滑动只放一档。
///
/// 之所以单独抽出来，是因为这块已经错了两版：按手势相位会在相位为空的设备上永久卡死，
/// 按累计距离会在一次滑动里连跳到底。规则简单到可以一眼看懂：
/// 一次手势（或停手 300ms 之后的下一次事件）只放一档，其余全吞掉。
struct ScrollStepGate {

    /// 停手多久算「新的一次滑动」
    static let idleGap: TimeInterval = 0.3

    private var consumed = false
    private var lastEventTime: TimeInterval = -.greatestFiniteMagnitude

    mutating func reset() {
        consumed = false
        lastEventTime = -.greatestFiniteMagnitude
    }

    /// 返回 +1/-1 表示这一档的方向，nil 表示这次事件被吞掉
    mutating func step(now: TimeInterval, phaseBegan: Bool, delta: CGFloat) -> CGFloat? {
        guard abs(delta) > 0.2 else { return nil }
        let isNewGesture = phaseBegan || now - lastEventTime > Self.idleGap
        lastEventTime = now
        if isNewGesture { consumed = false }
        guard !consumed else { return nil }
        consumed = true
        return delta > 0 ? 1 : -1
    }
}
