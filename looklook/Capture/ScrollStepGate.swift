import AppKit

/// 滚轮调节闸门：一次滑动只走一档，且能反复一下一下调。
///
/// 这块错过三版，教训写在这里：
/// 1. 按“手势相位 + 手势结束才复位”会卡死——`ended` 帧的 delta 常为 0，被早退吞掉就再不复位；
/// 2. 按“时间窗节流”会在慢慢滑时连放七八档；
/// 3. 按“累计距离分档”会在一次手势的几十个事件里连跳到底。
///
/// 现在的规则贴着实机事件语义走：
/// - 触控板（精确滚动）：`phase == .began` 或事件流中断 0.25s 算新手势，一次手势只放一档；
///   `momentumPhase` 非空（惯性滑动）一律忽略，既不算新手势也不消耗档位。
/// - 鼠标滚轮（非精确滚动）：系统已经按“格”发事件，一个事件就是一档，不节流。
struct ScrollStepGate {

    /// 事件流中断多久算“新的一次滑动”（只给拿不到 phase 的设备兜底）
    static let idleGap: TimeInterval = 0.25

    /// 兜底冷却：即使设备一直不发 ended（相位停不下来），也不会永久卡死
    static let fallbackCooldown: TimeInterval = 0.35

    private var consumed = false
    private var lastEventTime: TimeInterval = -.greatestFiniteMagnitude
    private var lastStepTime: TimeInterval = -.greatestFiniteMagnitude

    mutating func reset() {
        consumed = false
        lastEventTime = -.greatestFiniteMagnitude
        lastStepTime = -.greatestFiniteMagnitude
    }

    /// 返回 +1/-1 = 这一档的方向，nil = 这次事件被吞掉
    mutating func step(now: TimeInterval,
                       phase: NSEvent.Phase,
                       momentumPhase: NSEvent.Phase,
                       isPrecise: Bool,
                       delta: CGFloat) -> CGFloat? {
        // 鼠标滚轮：一格一档，不参与手势判定
        if !isPrecise {
            guard abs(delta) > 0.2 else { return nil }
            return delta > 0 ? 1 : -1
        }

        // 惯性阶段：只更新“还在动”的时间戳，不算新手势、也不消耗档位
        if !momentumPhase.isEmpty {
            lastEventTime = now
            return nil
        }

        // 手势边界永远优先于 delta：delta 为 0 的 began/ended 帧也必须处理，否则标记过期
        if phase.contains(.began) || phase.contains(.mayBegin) {
            consumed = false
        } else if phase.contains(.ended) || phase.contains(.cancelled) {
            consumed = false          // 手势收尾，下一次滑动可以再调一档
            lastEventTime = now
            return nil
        } else if now - lastEventTime > Self.idleGap {
            consumed = false          // 拿不到 phase 的设备：停手就算新手势
        }

        lastEventTime = now
        // 相位永远不结束的设备：距上次放档超过冷确认也要能继续调，否则就是“只能调两次”
        if consumed, now - lastStepTime > Self.fallbackCooldown {
            consumed = false
        }
        guard abs(delta) > 0.2 else { return nil }
        guard !consumed else { return nil }
        consumed = true
        lastStepTime = now
        return delta > 0 ? 1 : -1
    }
}
