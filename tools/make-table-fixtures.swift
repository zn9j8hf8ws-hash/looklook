import AppKit

let dir = URL(fileURLWithPath: "Tests/Fixtures/table", isDirectory: true)
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

func save(_ image: NSImage, _ name: String) throws {
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
}

// 规则表格：3 列 × 4 行（含表头），有框线
let size = NSSize(width: 900, height: 360)
let table = NSImage(size: size)
table.lockFocus()
NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
let xs: [CGFloat] = [40, 300, 560, 860]
let ys: [CGFloat] = [320, 250, 180, 110, 40]
let headers = ["商品名称", "单价", "数量"]
let body = [["电脑桌B", "660.00", "45"], ["办公椅", "320.00", "12"], ["文件柜", "480.00", "8"]]
NSColor.gray.setStroke()
let grid = NSBezierPath(); grid.lineWidth = 1.5
for x in xs { grid.move(to: NSPoint(x: x, y: ys.last!)); grid.line(to: NSPoint(x: x, y: ys.first!)) }
for y in ys { grid.move(to: NSPoint(x: xs.first!, y: y)); grid.line(to: NSPoint(x: xs.last!, y: y)) }
grid.stroke()
for (column, text) in headers.enumerated() {
    (text as NSString).draw(at: NSPoint(x: xs[column] + 16, y: ys[0] - 42),
        withAttributes: [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.black])
}
for (rowIndex, row) in body.enumerated() {
    for (column, text) in row.enumerated() {
        (text as NSString).draw(at: NSPoint(x: xs[column] + 16, y: ys[rowIndex + 1] - 42),
            withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
    }
}
table.unlockFocus()
try save(table, "rule.png")

// 普通段落：不应被识别成表格
let paragraph = NSImage(size: NSSize(width: 900, height: 300))
paragraph.lockFocus()
NSColor.white.setFill(); NSRect(origin: .zero, size: NSSize(width: 900, height: 300)).fill()
let lines = ["这是一段普通说明文字，每行只有一块内容，", "第二行继续写，没有列结构也没有对齐的边界，", "第三行收尾。"]
for (index, text) in lines.enumerated() {
    (text as NSString).draw(at: NSPoint(x: 50, y: 220 - CGFloat(index) * 60),
        withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
}
paragraph.unlockFocus()
try save(paragraph, "paragraph.png")
print("fixtures written to \(dir.path)")
