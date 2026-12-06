// 冒烟测试用：往当前鼠标位置发滚轮事件。仅用于验证采集链路是否通。
import AppKit
import Foundation

let n = Int(CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "10") ?? 10
let lines = Int32(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "-3") ?? -3
for _ in 0..<n {
    if let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) {
        e.post(tap: .cghidEventTap)
    }
    usleep(60_000)
}
