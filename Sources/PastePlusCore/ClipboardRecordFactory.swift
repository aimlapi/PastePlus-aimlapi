import CryptoKit
import Foundation
import ImageIO

public enum ClipboardRecordFactoryError: Error, Equatable {
    case emptyText
    case emptyImage
    case textTooLarge(maximumBytes: Int)
    case invalidImage
    case imageTooLarge(maximumBytes: Int64)
    case imageTooManyPixels(maximumPixels: Int)
    case emptyFiles
}

public enum ClipboardRecordFactory {
    /// Longest file list kept in one record; extra paths are dropped.
    public static let maximumFilesPerRecord = 200

    public static func record(
        from payload: ClipboardPayload,
        now: Date = Date(),
        limits: ClipboardHistoryLimits = .default
    ) throws -> ClipboardRecord {
        switch payload {
        case let .text(rawText, hasRichText):
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                throw ClipboardRecordFactoryError.emptyText
            }
            guard text.utf8.count <= limits.maximumTextItemBytes else {
                throw ClipboardRecordFactoryError.textTooLarge(
                    maximumBytes: limits.maximumTextItemBytes
                )
            }

            let url = URLDetector.firstURLString(in: text)
            let kind: ClipboardKind = url == nil ? .text : .link
            return ClipboardRecord(
                kind: kind,
                preview: String(text.prefix(240)),
                text: text,
                urlString: url,
                contentHash: ContentHasher.hash(kind: kind, bytes: Data(text.utf8)),
                createdAt: now,
                hasRichText: hasRichText
            )

        case let .files(rawPaths):
            let paths = Array(
                rawPaths
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.hasPrefix("/") }
                    .prefix(maximumFilesPerRecord)
            )
            guard !paths.isEmpty else {
                throw ClipboardRecordFactoryError.emptyFiles
            }
            let names = paths.map { ($0 as NSString).lastPathComponent }
            let joinedPaths = paths.joined(separator: "\n")
            return ClipboardRecord(
                kind: .file,
                preview: String(names.joined(separator: "、").prefix(240)),
                text: joinedPaths,
                contentHash: ContentHasher.hash(kind: .file, bytes: Data(joinedPaths.utf8)),
                createdAt: now
            )

        case let .image(data, fileExtension, pasteboardData):
            guard !data.isEmpty else {
                throw ClipboardRecordFactoryError.emptyImage
            }
            guard Int64(data.count) + Int64(pasteboardData?.count ?? 0) <= limits.maximumImageBytes else {
                throw ClipboardRecordFactoryError.imageTooLarge(
                    maximumBytes: limits.maximumImageBytes
                )
            }
            guard let pixelCount = imagePixelCount(data) else {
                throw ClipboardRecordFactoryError.invalidImage
            }
            guard pixelCount <= limits.maximumImagePixels else {
                throw ClipboardRecordFactoryError.imageTooManyPixels(
                    maximumPixels: Int(min(limits.maximumImagePixels, Int64(Int.max)))
                )
            }

            let requestedExtension = fileExtension
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let normalizedExtension = ["png", "jpg", "jpeg", "tiff"].contains(requestedExtension)
                ? requestedExtension
                : "tiff"
            return ClipboardRecord(
                kind: .image,
                preview: L(
                    "图片 \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))",
                    "Image \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
                ),
                imagePath: nil,
                contentHash: (pasteboardData.map { ContentHasher.hash(kind: .image, parts: [$0, data]) }
                    ?? ContentHasher.hash(kind: .image, bytes: data))
                    + (pasteboardData == nil ? "" : ".source") + ".\(normalizedExtension)",
                createdAt: now
            )
        }
    }

    private static func imagePixelCount(_ data: Data) -> Int64? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }
        let widthValue = width.int64Value
        let heightValue = height.int64Value
        guard widthValue > 0,
              heightValue > 0,
              widthValue <= Int64.max / heightValue else { return nil }
        return widthValue * heightValue
    }
}

public enum URLDetector {
    private static let linkDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )

    public static func firstURLString(in text: String) -> String? {
        guard let detector = linkDetector else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = detector.firstMatch(in: text, options: [], range: range),
              let url = match.url else {
            return nil
        }
        return url.absoluteString
    }
}

public enum ContentHasher {
    public static func hash(kind: ClipboardKind, bytes: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: bytes)
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 源数据只引用预览图，因此哈希须同时覆盖两者；每段带长度前缀，避免拼接歧义。
    public static func hash(kind: ClipboardKind, parts: [Data]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: Data([0]))
        for part in parts {
            withUnsafeBytes(of: UInt64(part.count).bigEndian) { hasher.update(bufferPointer: $0) }
            hasher.update(data: part)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
