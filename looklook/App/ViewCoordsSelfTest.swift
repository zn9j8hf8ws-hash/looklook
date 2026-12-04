import AppKit

/// `--selftest-view-coords`：把 AppKit 的两条坐标事实量出来，别再靠推理。
/// 1. flipped 视图里 `convert(point, from: nil)` 到底翻不翻；
/// 2. flipped 视图的 draw() 里 CGContext 的 CTM 是不是已经翻过（d 的正负）。
enum ViewCoordsSelfTest {

    private final class ProbeView: NSView {
        var reportedCTM: CGAffineTransform?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            if reportedCTM == nil { reportedCTM = NSGraphicsContext.current?.cgContext.ctm }
        }
    }

    @MainActor static func run() -> Int32 {
        let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let view = ProbeView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = view

        // 窗口坐标 (0, 40)：在「底部原点」语义下这是靠下；flipped 语义下这是靠上
        let converted = view.convert(CGPoint(x: 0, y: 40), from: nil)
        print("view-coords: convert(window 40) -> view y=\(converted.y) （若 40 表示未翻转，若 260 表示翻转）")
        print("view-coords: window.isVisible=\(window.isVisible) contentView.isFlipped=\(view.isFlipped)")

        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        view.displayIfNeeded()
        if let ctm = view.reportedCTM {
            print("view-coords: draw CTM a=\(ctm.a) b=\(ctm.b) c=\(ctm.c) d=\(ctm.d) tx=\(ctm.tx) ty=\(ctm.ty)")
            print("view-coords: d<0 说明 AppKit 已经把 y 翻成向下，画的时候不需要自己再翻")
        } else {
            print("view-coords: draw 没被调用")
        }
        return 0
    }
}
