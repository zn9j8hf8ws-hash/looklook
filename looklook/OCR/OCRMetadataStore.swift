import AppKit
import CryptoKit
import Foundation

/// OCR 结构化元数据落盘（手册 §7 第 10 条）：文本、逐行位置、语言、耗时、原图指纹。
///
/// 只写本机 `Application Support/looklook/ocr/`，不上传、不进日志（日志里连文本长度都不写全）。
struct OCRRecord: Codable {
    let id: String
    let createdAt: Date
    let imageFingerprint: String
    let pixelWidth: Int
    let pixelHeight: Int
    let pointWidth: Double
    let pointHeight: Double
    let languages: [String]
    let accurate: Bool
    let duration: TimeInterval
    let lineCount: Int
    let text: String
    let lines: [OCRLine]
}

final class OCRMetadataStore {

    static let shared = OCRMetadataStore()

    private let directory: URL
    private let queue = DispatchQueue(label: "com.looklook.ocr.metadata")

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        directory = base.appendingPathComponent("looklook/ocr", isDirectory: true)
    }

    /// 原图指纹：用像素数据算 SHA256，用来把识别结果和原图对上，不保存原图本身
    static func fingerprint(of image: CGImage) -> String {
        var data = Data()
        if let provider = image.dataProvider, let cfData = provider.data {
            data = cfData as Data
        }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    @discardableResult
    func record(_ result: OCRResult, image: CGImage, pointSize: CGSize, accurate: Bool) -> OCRRecord {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        let record = OCRRecord(id: UUID().uuidString,
                               createdAt: Date(),
                               imageFingerprint: Self.fingerprint(of: image),
                               pixelWidth: image.width,
                               pixelHeight: image.height,
                               pointWidth: Double(pointSize.width),
                               pointHeight: Double(pointSize.height),
                               languages: result.languages,
                               accurate: accurate,
                               duration: result.duration,
                               lineCount: result.lines.count,
                               text: result.text,
                               lines: result.lines)

        let url = directory.appendingPathComponent("records-\(formatter.string(from: record.createdAt)).jsonl")
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                var line = try encoder.encode(record)
                line.append(0x0A)
                if FileManager.default.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    try line.write(to: url)
                }
            } catch {
                Log.ocr.error("metadata write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        return record
    }
}
