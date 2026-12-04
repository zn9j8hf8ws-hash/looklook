import AppKit

// 生成 OCR 固定测试样本（非敏感内容，可入库）：白底黑字，48pt，900×300
let samples: [(String, String)] = [
    ("zh", "文字识别测试\n第二行中文内容"),
    ("en", "Hello LookLook\nOCR 2026"),
    ("mixed", "订单号 2026-1204\nTotal ¥128.00")
]

func render(_ text: String, to url: URL) throws {
    let size = NSSize(width: 900, height: 300)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor.white.setFill()
    NSRect(origin: .zero, size: size).fill()
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 12
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 48, weight: .regular),
        .foregroundColor: NSColor.black,
        .paragraphStyle: paragraph
    ]
    (text as NSString).draw(in: NSRect(x: 40, y: 40, width: 820, height: 220), withAttributes: attrs)
    image.unlockFocus()
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "fixture", code: 1)
    }
    try png.write(to: url)
}

let outDir = URL(fileURLWithPath: "Tests/Fixtures/ocr", isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
for (name, text) in samples {
    let url = outDir.appendingPathComponent("\(name).png")
    try render(text, to: url)
    print("wrote \(url.path)")
}
