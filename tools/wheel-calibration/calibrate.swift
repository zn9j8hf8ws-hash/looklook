// 单进程滚轮标定：WKWebView 装一个长页面，进程内同时收滚轮事件与页面 scrollY。
// 两边用同一个系统时钟（Date.now / Date），不需要跨进程对时，也不需要本地服务器。
// 用法：swift calibrate.swift [秒数] [输出目录]
import AppKit
import ApplicationServices
import WebKit

let seconds = CommandLine.arguments.count > 1 ? Double(CommandLine.arguments[1]) ?? 30 : 30
let outDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "data"

final class Calibrator: NSObject, WKNavigationDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    var tap: CFMachPort?
    var events: [[String: Any]] = []
    var eventsLock = NSLock()
    var finishTimer: Timer?

    func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let config = WKWebViewConfiguration()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 780), configuration: config)
        webView.navigationDelegate = self

        window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 900, height: 780),
                          styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "LookLook 滚轮标定"
        window.contentView = webView
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        webView.loadHTMLString(Self.page, baseURL: nil)
        installTap()

        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.finish()
        }
        app.run()
    }

    func installTap() {
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                eventsOfInterest: mask, callback: { _, _, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<Calibrator>.fromOpaque(userInfo).takeUnretainedValue()
            me.record(event)
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())

        guard let tap else {
            fputs("无法建立事件监听：请在「系统设置 → 隐私与安全性 → 辅助功能」勾选运行它的终端\n", stderr)
            exit(2)
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func record(_ event: CGEvent) {
        let item: [String: Any] = [
            "t": Date().timeIntervalSince1970 * 1000,
            "pts": event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            "lines": event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            "continuous": event.getIntegerValueField(.scrollWheelEventIsContinuous),
            "momentum": event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            "app": "WKWebView",
        ]
        eventsLock.lock()
        events.append(item)
        eventsLock.unlock()
    }

    func finish() {
        webView.evaluateJavaScript("JSON.stringify(window.__samples || [])") { result, error in
            let samples = (result as? String).flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
            self.eventsLock.lock()
            let events = self.events
            self.eventsLock.unlock()

            let fm = FileManager.default
            try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

            func write(_ rows: [[String: Any]], _ name: String) {
                let path = (outDir as NSString).appendingPathComponent(name)
                let lines = rows.compactMap { row -> String? in
                    guard let d = try? JSONSerialization.data(withJSONObject: row) else { return nil }
                    return String(data: d, encoding: .utf8)
                }.joined(separator: "\n")
                try? lines.write(toFile: path, atomically: true, encoding: .utf8)
            }

            write(events, "events.jsonl")
            write([["tag": "wkwebview", "offset": 0, "samples": samples]], "scroll.jsonl")
            print("事件 \(events.count) 条，页面采样 \(samples.count) 条 → \(outDir)/")
            NSApplication.shared.terminate(nil)
        }
    }

    static let page = """
    <!doctype html><html><head><meta charset="utf-8">
    <style>
    body{margin:0;font:15px/1.7 -apple-system,"PingFang SC",sans-serif;color:#222}
    header{position:sticky;top:0;background:rgba(255,255,255,.94);border-bottom:1px solid #e6e6e6;padding:10px 22px}
    main{max-width:760px;margin:0 auto;padding:20px 22px 70vh}
    .card{border:1px solid #e6e6e6;border-radius:10px;padding:12px 14px;margin:10px 0}
    .muted{color:#888;font-size:13px}
    </style></head><body>
    <header><strong>LookLook 滚轮标定</strong> <span class="muted" id="s">用触控板或滚轮正常滚动，停 1 秒再继续</span></header>
    <main id="m"></main>
    <script>
    const m=document.getElementById('m');let n=0;
    for(let s=0;s<30;s++){const sec=document.createElement('section');
      sec.innerHTML='<h3>第 '+(s+1)+' 段</h3>'+Array.from({length:4},()=>{n++;
        return '<div class="card"><strong>条目 '+n+'</strong><div class="muted">纹理行，长度不一。</div><p>编号 '+n+' 的第二行，数字 '+(n*7%997)+'。</p></div>';}).join('');
      m.appendChild(sec);}
    window.__samples=[];
    (function tick(){window.__samples.push({t:Date.now(),y:window.scrollY});
      if(window.__samples.length>40000)window.__samples.splice(0,10000);
      requestAnimationFrame(tick);})();
    document.getElementById('s').textContent='用触控板或滚轮正常滚动，停 1 秒再继续';
    </script></body></html>
    """
}

let calibrator = Calibrator()
calibrator.run()
