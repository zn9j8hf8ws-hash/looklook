import CoreGraphics
import Foundation

/// 长图 OCR：长图往往几千像素高，Vision 直接吃整张会漏行，所以按块切、重叠 80px，再按全局位置去重拼回去。
///
/// 分块不是随便切：块与块之间留重叠，重叠区里同一行会被识别两次，
/// 靠「文本相同 + 全局 y 相近」判定为同一行，只留前面那块的结果（前一块的上下文更完整）。
enum LongShotOCR {

    /// 单块最大高度（像素）。2000 是试出来的折中：再高 Vision 就开始丢行，再低则块数太多、重复行也多
    static let tileHeight = 2000
    static let overlap = 80

    static func recognize(image: CGImage) async -> String {
        let provider = VisionOCRProvider(qos: .userInitiated)
        if image.height <= tileHeight {
            let result = try? await provider.recognize(image: image, options: OCROptions())
            return result?.text ?? ""
        }

        var output: [String] = []
        var accepted: [(y: Double, text: String)] = []
        var top = 0
        while top < image.height {
            let height = min(tileHeight, image.height - top)
            guard let tile = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) else { break }
            if let result = try? await provider.recognize(image: tile, options: OCROptions()) {
                // Vision 的 y 向上，这里换算成「距整图顶部」的坐标，便于跨块比对
                let lines = result.lines.compactMap { line -> (y: Double, text: String)? in
                    let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    let fromTop = Double(height) * (1 - Double(line.boundingBox.midY))
                    return (Double(top) + fromTop, text)
                }.sorted { $0.y < $1.y }

                for line in lines {
                    let duplicated = accepted.contains {
                        abs($0.y - line.y) <= Double(overlap) * 0.75 && normalized($0.text) == normalized(line.text)
                    }
                    if duplicated { continue }
                    accepted.append(line)
                    output.append(line.text)
                }
            }
            if top + height >= image.height { break }
            top += height - overlap
        }
        return output.joined(separator: "\n")
    }

    private static func normalized(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
    }
}
