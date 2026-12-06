import CoreGraphics
import Foundation

/// 一行识别结果。坐标沿用 Vision 的归一化约定：原点左下、y 向上。
struct OCRLine: Codable, Equatable {
    let text: String
    let confidence: Float
    /// 整行框（Vision 归一化坐标，原点左下、y 向上）
    let boundingBox: CGRect
    /// 逐字框，与 `text` 的字符一一对应；引擎拿不到时为空数组（此时只允许按行选择，绝不按比例假造）
    let charBoxes: [CGRect]

    init(text: String, confidence: Float, boundingBox: CGRect, charBoxes: [CGRect] = []) {
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.charBoxes = charBoxes
    }
}

/// 一次识别的完整结果。`text` 是按阅读顺序拼好的全文，`lines` 保留逐行位置。
struct OCRResult: Codable, Equatable {
    let text: String
    let lines: [OCRLine]
    let languages: [String]
    let duration: TimeInterval
    let imageSize: CGSize

    var isEmpty: Bool { lines.isEmpty }
}

/// 识别参数。`minimumTextHeight` 是**相对图像高度的比例**（0…1），不是点数——
/// 基线里记过一次把 8 当点数传进去、结果一行都识别不出来的坑。
struct OCROptions {
    var languages: [String] = ["zh-Hans", "zh-Hant", "en-US"]
    var accurate: Bool = true
    /// 0 表示不设，交给 Vision 默认策略
    var minimumTextHeight: CGFloat = 0
}

enum OCRError: LocalizedError {
    case noText
    case failed(String)
    /// 超过请求级超时；底层 Vision 可能仍在跑，结果会被丢弃
    case timedOut
    /// 调用方主动取消
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noText: return "这块区域里没有识别到文字。"
        case let .failed(reason): return "文字识别失败：\(reason)"
        case .timedOut: return "文字识别超时，请重试。"
        case .cancelled: return "已取消识别。"
        }
    }

    /// 空结果不是故障：调用方通常只想提示"没字"，不想弹错误
    var isEmptyResult: Bool {
        if case .noText = self { return true }
        return false
    }
}

/// OCR 能力入口。第一版只有 Vision 离线实现；之后要换引擎（或加云端）只换这一层。
protocol OCRProvider {
    func recognize(image: CGImage, options: OCROptions) async throws -> OCRResult
}
