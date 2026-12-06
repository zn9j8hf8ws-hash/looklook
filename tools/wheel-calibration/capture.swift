// 滚轮事件采集（CGEventTap，只监听）。输出 JSONL，时间用单调时钟纳秒。
// 用法：swift capture.swift <输出文件> <秒数>
import AppKit
import ApplicationServices
import Foundation

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/wheel.jsonl"
let seconds = CommandLine.arguments.count > 2 ? Double(CommandLine.arguments[2]) ?? 30 : 30

func nowNs() -> UInt64 {
    var ts = timespec()
    clock_gettime(CLOCK_MONOTONIC, &ts)
    return UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec)
}

enum Sink {
    static var handle: FileHandle?
    static var frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
    static var frontCheckedAt: UInt64 = 0
    static var count = 0

    static func emit(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        handle?.write(line.data(using: .utf8)!)
        count += 1
    }
}

FileManager.default.createFile(atPath: outPath, contents: nil)
Sink.handle = FileHandle(forWritingAtPath: outPath)

let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
guard let tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
    eventsOfInterest: mask,
    callback: { _, _, event, _ in
        let t = nowNs()
        if t - Sink.frontCheckedAt > 1_000_000_000 {
            Sink.frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
            Sink.frontCheckedAt = t
        }
        Sink.emit([
            "t": t,
            "pts": event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            "lines": event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            "continuous": event.getIntegerValueField(.scrollWheelEventIsContinuous),
            "phase": event.getIntegerValueField(.scrollWheelEventScrollPhase),
            "momentum": event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            "app": Sink.frontApp,
        ])
        return Unmanaged.passUnretained(event)
    },
    userInfo: nil
) else {
    fputs("capture: 无法建立事件监听，请在「系统设置 → 隐私与安全性 → 辅助功能」里勾选运行它的终端程序\n", stderr)
    exit(2)
}

let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

fputs("capture: 监听 \(Int(seconds)) 秒，输出 \(outPath)\n", stderr)
RunLoop.current.run(until: Date().addingTimeInterval(seconds))
CGEvent.tapEnable(tap: tap, enable: false)
try? Sink.handle?.close()
fputs("capture: 共 \(Sink.count) 条事件\n", stderr)
