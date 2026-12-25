import AppKit
import ImageIO
import PastePlusCore
import PastePlusSync
import UniformTypeIdentifiers

/// 剪贴板内容和同步内容的互相转换。
///
/// 历史里只存纯文本，网页格式、RTF 等只在复制的那一刻还在剪贴板上，所以要直接从剪贴板取。
enum ClipboardSyncContent {
    /// 文字超过这个长度就不再读附带格式：Excel 之类的应用要现场生成，大选区会卡住主线程。
    private static let maximumFormattedTextBytes = 256 << 10
    /// 附带格式各自的上限。超过就只同步文字，免得一段话因为内嵌图片迟迟不能粘贴。
    private static let maximumFormatBytes = 2 << 20
    private static let maximumNativeBytes = 20 << 20

    // MARK: - 发出

    /// `payload` 必须就是 `pasteboard` 上现在的内容。
    @MainActor
    static func outgoing(_ payload: ClipboardPayload, from pasteboard: NSPasteboard) -> SyncClipContent {
        switch payload {
        case let .text(text, _):
            var content = SyncClipContent(kind: .text, text: text)
            guard text.utf8.count <= maximumFormattedTextBytes else { return content }
            func read(_ type: NSPasteboard.PasteboardType) -> Data? {
                guard let data = pasteboard.data(forType: type), !data.isEmpty, data.count <= maximumFormatBytes else { return nil }
                return data
            }
            content.html = read(.html).flatMap(utf8HTML)
            content.rtf = read(.rtf)
            content.url = pasteboard.string(forType: .URL)
            // 备忘录、文本编辑等把文字里的图片放在 RTFD 里，只有 Mac 认得。
            if pasteboard.availableType(from: [.rtfd]) != nil {
                content.native = try? ClipboardPasteboardSnapshot.capture(
                    from: pasteboard, only: [.rtfd], maximumBytes: Int64(maximumFormatBytes)
                )
            }
            return content
        case let .image(data, fileExtension, native):
            return SyncClipContent(kind: .image, image: .init(type: mimeType(fileExtension), data: data), native: native)
        case let .files(paths):
            return SyncClipContent(kind: .files, files: paths.map { URL(fileURLWithPath: $0) })
        }
    }

    /// 历史里的一条记录。要读文件，在后台调用。
    static func outgoing(_ record: ClipboardRecord) throws -> SyncClipContent {
        switch record.kind {
        case .text, .link:
            return SyncClipContent(kind: .text, text: record.text ?? record.urlString ?? record.preview)
        case .image:
            guard let path = record.imagePath, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                throw SyncError.sourceUnavailable
            }
            let url = URL(fileURLWithPath: path)
            // 设计软件等复制的图片，旁边存着原来的私有格式。
            let native = url.deletingPathExtension().pathExtension == "source"
                ? try? Data(contentsOf: ClipboardImageStorage.pasteboardURL(for: url)) : nil
            return SyncClipContent(kind: .image, image: .init(type: mimeType(url.pathExtension.lowercased()), data: data), native: native)
        case .file:
            let files = FileRecordSupport.existingURLs(for: record)
            guard !files.isEmpty else { throw SyncError.sourceUnavailable }
            return SyncClipContent(kind: .files, files: files)
        }
    }

    /// 发送前的整理，可能要几百毫秒，在后台调用。
    static func prepared(_ content: SyncClipContent) -> SyncClipContent {
        guard let image = content.image else { return content }
        var content = content
        // TIFF 通常没有压缩，一张 5K 截图有几十 MB；转成 PNG 也让 Windows 不用处理 TIFF。
        if image.type == "image/tiff", let png = png(from: image.data) {
            // 私有格式里原本用「同预览图」代替的部分，要换回真正的数据。
            content.native = content.native.flatMap { try? ClipboardPasteboardSnapshot.embeddingPreview(image.data, in: $0) }
            content.image = .init(type: "image/png", data: png)
        }
        if let native = content.native, native.count > maximumNativeBytes { content.native = nil }
        return content
    }

    // MARK: - 收到

    /// 记进历史的样子。
    static func payload(for content: SyncClipContent) -> ClipboardPayload? {
        switch content.kind {
        case .text:
            guard let text = content.text else { return nil }
            return .text(text, hasRichText: content.html != nil || content.rtf != nil)
        case .image:
            guard let image = content.image else { return nil }
            let fileExtension = switch image.type {
            case "image/png": "png"
            case "image/jpeg": "jpg"
            case "image/tiff": "tiff"
            default: ""
            }
            if !fileExtension.isEmpty { return .image(data: image.data, fileExtension: fileExtension, pasteboardData: content.native) }
            return png(from: image.data).map { .image(data: $0, fileExtension: "png") }
        case .files:
            return content.files.isEmpty ? nil : .files(content.files.map(\.path))
        }
    }

    /// 写进系统剪贴板的样子。
    @MainActor
    static func pasteboardItems(for content: SyncClipContent) -> [NSPasteboardWriting] {
        switch content.kind {
        case .files:
            return content.files as [NSURL]
        case .image:
            guard case let .image(data, fileExtension, native)? = payload(for: content) else { return [] }
            if let native, let items = try? ClipboardPasteboardSnapshot.restoredItems(native, preview: data) { return items }
            let item = NSPasteboardItem()
            item.setData(data, forType: pasteboardType(fileExtension))
            return [item]
        case .text:
            guard let text = content.text else { return [] }
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if let html = content.html { item.setData(declaringUTF8(html), forType: .html) }
            if let rtf = content.rtf { item.setData(rtf, forType: .rtf) }
            if let url = content.url { item.setString(url, forType: .URL) }
            if let native = content.native, let extra = try? ClipboardPasteboardSnapshot.restoredItems(native).first {
                for type in extra.types where !item.types.contains(type) {
                    if let data = extra.data(forType: type) { item.setData(data, forType: type) }
                }
            }
            return [item]
        }
    }

    // MARK: - 小工具

    /// 约定网页格式一律是 UTF-8。个别老应用给 UTF-16，转一下；认不出的编码就不发。
    private static func utf8HTML(_ data: Data) -> Data? {
        if String(data: data, encoding: .utf8) != nil { return data }
        guard data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) else { return nil }
        return String(data: data, encoding: .utf16).map { Data($0.utf8) }
    }

    /// Windows 上复制的网页片段通常没有写明编码，macOS 的应用会当成西文，中文变成乱码。
    private static func declaringUTF8(_ html: Data) -> Data {
        let head = String(decoding: html.prefix(1024), as: UTF8.self).lowercased()
        return head.contains("charset") ? html : Data(#"<meta charset="utf-8">"#.utf8) + html
    }

    private static func mimeType(_ fileExtension: String) -> String {
        switch fileExtension {
        case "jpg", "jpeg": "image/jpeg"
        case "tif", "tiff": "image/tiff"
        default: "image/png"
        }
    }

    private static func pasteboardType(_ fileExtension: String) -> NSPasteboard.PasteboardType {
        switch fileExtension {
        case "jpg": NSPasteboard.PasteboardType(UTType.jpeg.identifier)
        case "tiff": .tiff
        default: .png
        }
    }

    private static func png(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        // 带上分辨率等信息，粘贴后的大小不变。
        CGImageDestinationAddImage(destination, image, CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
