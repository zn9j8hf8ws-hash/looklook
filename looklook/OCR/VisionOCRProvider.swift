import CoreGraphics
import Foundation
import Vision

/// Apple Vision 离线识别。全程不出本机，不需要网络。
final class VisionOCRProvider: OCRProvider {

    private let qos: DispatchQoS.QoSClass

    /// 预识别用 `.utility`：宁可慢一点，也不跟画标注抢 CPU
    init(qos: DispatchQoS.QoSClass = .userInitiated) {
        self.qos = qos
    }

    func recognize(image: CGImage, options: OCROptions) async throws -> OCRResult {
        if Task.isCancelled { throw OCRError.cancelled }
        let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<OCRResult, Error>) in
            DispatchQueue.global(qos: self.qos).async {
                do {
                    continuation.resume(returning: try Self.recognizeSync(image: image, options: options))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        // Vision 本身不支持中途取消：取消发生在飞行途中时，这里把已算完的结果丢掉
        if Task.isCancelled { throw OCRError.cancelled }
        return result
    }

    /// 逐字框：Vision 支持对任意字符区间返回包围盒，这是精确选字的基础。
    /// 任何一个字拿不到框就整体返回空，调用方退化成按行选择——不用按比例插值假装精确。
    static func characterBoxes(of candidate: VNRecognizedText) -> [CGRect] {
        var boxes: [CGRect] = []
        var index = candidate.string.startIndex
        while index < candidate.string.endIndex {
            let next = candidate.string.index(after: index)
            guard let observation = try? candidate.boundingBox(for: index..<next) else {
                return []
            }
            boxes.append(observation.boundingBox)
            index = next
        }
        return boxes.count == candidate.string.count ? boxes : []
    }

    private static func recognizeSync(image: CGImage, options: OCROptions) throws -> OCRResult {
        let started = Date()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = options.accurate ? .accurate : .fast
        request.recognitionLanguages = options.languages
        request.usesLanguageCorrection = true
        if options.minimumTextHeight > 0 {
            // 比例值，不是点数
            request.minimumTextHeight = Float(options.minimumTextHeight)
        }

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw OCRError.failed(error.localizedDescription)
        }

        let observations = request.results ?? []
        guard !observations.isEmpty else { throw OCRError.noText }

        var lines: [OCRLine] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return OCRLine(text: candidate.string,
                           confidence: candidate.confidence,
                           boundingBox: observation.boundingBox,
                           charBoxes: Self.characterBoxes(of: candidate))
        }
        // Vision 的 y 轴向上：先按上边（maxY）降序，同一行内再按 x 升序
        lines.sort { lhs, rhs in
            if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.01 {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        let text = lines.map(\.text).joined(separator: "\n")
        return OCRResult(text: text,
                         lines: lines,
                         languages: options.languages,
                         duration: Date().timeIntervalSince(started),
                         imageSize: CGSize(width: image.width, height: image.height))
    }
}
