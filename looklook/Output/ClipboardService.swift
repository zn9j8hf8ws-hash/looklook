import AppKit
import CoreGraphics

/// 剪贴板写入。失败必须返回 false，由调用方保留界面（基线 §9.3）。
enum ClipboardService {

    enum CopyError: Error {
        case dataUnavailable
        case writeFailed
    }

    @discardableResult
    static func copyImage(_ image: CGImage) throws -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw CopyError.dataUnavailable
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let ok = pasteboard.setData(png, forType: .png)
        guard ok, pasteboard.data(forType: .png) != nil else {
            throw CopyError.writeFailed
        }
        return ok
    }

    /// 读剪贴板里的图片（贴图入口用）
    static func readImage() -> NSImage? {
        let pasteboard = NSPasteboard.general
        if let data = pasteboard.data(forType: .png), let image = NSImage(data: data) {
            return image
        }
        if let image = pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage {
            return image
        }
        return nil
    }

    @discardableResult
    static func copyText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
