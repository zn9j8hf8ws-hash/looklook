import AppKit

/// 预览底板：透明背景的成品必须能一眼看出"这里是空的"，
/// 不能像以前那样垫一块深灰——那会让人以为成品真的带深灰底。
final class BeautifyCheckerboardView: NSView {

    private let cell: CGFloat = 9

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.18, alpha: 1).setFill()
        bounds.fill()
        NSColor(white: 0.26, alpha: 1).setFill()
        let columns = Int(ceil(bounds.width / cell))
        let rows = Int(ceil(bounds.height / cell))
        for row in 0..<rows {
            for column in 0..<columns where (row + column) % 2 == 1 {
                let rect = NSRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell,
                                  width: cell, height: cell)
                rect.fill()
            }
        }
    }
}
