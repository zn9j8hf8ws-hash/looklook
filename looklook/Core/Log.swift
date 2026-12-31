import Foundation
import os

/// 日志只记录阶段、错误码、耗时等非敏感信息；禁止写入截图像素、OCR 文本、剪贴板内容（基线 §11.2）。
enum Log {
    private static let subsystem = "com.looklook.app"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let capture = Logger(subsystem: subsystem, category: "capture")
    static let settings = Logger(subsystem: subsystem, category: "settings")
    static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    static let output = Logger(subsystem: subsystem, category: "output")
    static let ocr = Logger(subsystem: subsystem, category: "ocr")
    /// 长截图逐帧决策：偏移、置信度、增长量。只记数字，不记像素
    static let scroll = Logger(subsystem: subsystem, category: "scroll")
    static let update = Logger(subsystem: subsystem, category: "update")
}

enum ErrorCode {
    static let screenPermissionDenied = "capture.permission_denied"
    static let captureFailed = "capture.failed"
    static let clipboardWriteFailed = "output.clipboard_failed"
    static let saveFailed = "output.save_failed"
    static let hotkeyRegisterFailed = "hotkey.register_failed"
}
