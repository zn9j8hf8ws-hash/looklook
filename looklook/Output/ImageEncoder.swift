import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 图像编码。是否可写由运行时 ImageIO 支持列表决定，不能只看扩展名（基线 §9.2）。
enum ImageEncoder {

    enum Format: String, CaseIterable {
        case png, jpeg, heic, webp

        var utType: UTType {
            switch self {
            case .png: return .png
            case .jpeg: return .jpeg
            case .heic: return .heic
            case .webp: return .webP
            }
        }

        var fileExtension: String { utType.preferredFilenameExtension ?? rawValue }
    }

    enum EncodeError: Error {
        case unsupportedFormat(Format)
        case destinationUnavailable
        case encodeFailed
    }

    /// 当前系统 ImageIO 真正支持的编码格式。
    static func availableFormats() -> [Format] {
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        let set = Set(identifiers)
        return Format.allCases.filter { set.contains($0.utType.identifier) }
    }

    static func encode(_ image: CGImage, as format: Format = .png, quality: Double = 0.9) throws -> Data {
        guard availableFormats().contains(format) else { throw EncodeError.unsupportedFormat(format) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData,
                                                                 format.utType.identifier as CFString,
                                                                 1,
                                                                 nil) else {
            throw EncodeError.unsupportedFormat(format)
        }
        var properties: [CFString: Any] = [:]
        if format == .jpeg || format == .heic || format == .webp {
            properties[kCGImageDestinationLossyCompressionQuality] = max(0, min(1, quality))
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw EncodeError.encodeFailed }
        return data as Data
    }

    /// 写入磁盘并回读校验：文件存在、非空、可重新解码（基线 §9.2）。
    @discardableResult
    static func write(_ image: CGImage,
                      to url: URL,
                      format: Format = .png,
                      quality: Double = 0.9) throws -> URL {
        let data = try encode(image, as: format, quality: quality)
        try data.write(to: url, options: .atomic)
        guard verify(url) else { throw EncodeError.encodeFailed }
        return url
    }

    /// 回读校验：文件存在、非空、可解析出图像。
    /// 解码用 `kCGImageSourceShouldCache: false`——只要证明文件能被解析，不必把整帧像素解到内存里
    /// （校验本身会在每次保存时跑一遍，全解码等于白烧一次 CPU）。
    static func verify(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, size.intValue > 0 else { return false }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) != nil else { return false }
        return true
    }
}
