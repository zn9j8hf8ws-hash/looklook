import AppKit

/// 叠层截图（最多 2 层）的层级换算。
///
/// 为什么要叠：反馈 bug、教别人用，需要把"正在截图的这一屏"（含遮罩和工具条）再截一次。
/// 第二层必须整层压在旧一层上面，否则新遮罩被旧覆盖层挡住；每层 10 级间隔，
/// 层内的窗口仍按原来的 +1/+2/+3 排（工具条 > 覆盖层，二级条 > 工具条）。
enum CaptureLayer {

    /// 允许的最深层号：0 = 第一层，1 = 第二层。再往上不做，内存和 Esc 语义都不划算。
    static let maxDepth = 1

    /// 当前拿到焦点的那一层的层号。窗口在自己 init 里读它来定 level。
    static var depth = 0

    /// 层内偏移：同一层里，覆盖层 +0、工具条 +1、二级参数条 +2、长截图 HUD +3
    static func level(_ base: NSWindow.Level = .screenSaver, offset: Int) -> NSWindow.Level {
        NSWindow.Level(rawValue: base.rawValue + depth * 10 + offset)
    }
}
