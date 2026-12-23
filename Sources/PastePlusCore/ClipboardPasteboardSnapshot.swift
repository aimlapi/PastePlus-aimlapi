import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ClipboardPasteboardSnapshotError: Error, Equatable {
    /// 源应用的原生格式无法读取，保存的源数据会不完整。
    case unreadableNativeData
    case unreadableRepresentation(type: String)
    /// 记录引用了预览图，但恢复时没有提供预览数据。
    case missingPreview
}

/// 按原始项目和格式顺序保存剪贴板，保留 Illustrator 等应用的可编辑数据。
public struct ClipboardPasteboardSnapshot: Codable, Equatable, Sendable {
    private struct Representation: Codable, Equatable, Sendable {
        let type: String
        let data: Data
        /// 与预览图完全相同的位图只记引用，避免同一份数据计入两次预算。旧快照没有此字段。
        let usesPreview: Bool?
    }

    private let items: [[Representation]]

    /// 进程绑定、延迟文件承诺、剪贴板工具标记或跨设备标记；不应触发快照，也不应被保存或回放。
    private static let ephemeralTypes: Set<String> = [
        "com.apple.nsfilepromiseitemmetadata",
        "com.apple.pasteboard.nsfilepromiseid",
        "apple files promise pasteboard type",
        "nsfilespromisepboardtype",
        "dyn.ah62d4rv4gu8yc6durvwwa3xmrvw1gkdusm1044pxqyuha2pxsvw0e55bsmwca7d3sbwu",
        "com.apple.is-remote-clipboard",
        "de.petermaurer.transientpasteboardtype",
        "com.typeit4me.clipping",
        "pasteboard generator type",
        "com.agilebits.onepassword"
    ]

    private static let ephemeralTypePrefixes: [String] = [
        "org.nspasteboard.",
        "com.apple.pasteboard.promised-",
        "com.apple.cocoa.pasteboard.promised-"
    ]

    /// 普通图片、网页和文本常带的通用格式；只有这些格式时按普通图片保存即可。
    private static let commodityTypes: Set<String> = [
        "public.png", "public.jpeg", "public.tiff", "com.compuserve.gif", "public.heic",
        "public.heif", "org.webmproject.webp", "com.microsoft.bmp",
        "public.utf8-plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text",
        "public.plain-text", "com.apple.traditional-mac-plain-text",
        "public.html", "public.url", "public.url-name", "public.file-url",
        "com.apple.webarchive", "org.chromium.source-url", "org.chromium.web-custom-data"
    ]

    private static let rtfTypes: Set<String> = [
        "public.rtf", "com.apple.rtfd", "com.apple.flat-rtfd"
    ]

    private static func isEphemeral(_ type: NSPasteboard.PasteboardType) -> Bool {
        let rawValue = type.rawValue.lowercased()
        return ephemeralTypes.contains(rawValue)
            || ephemeralTypePrefixes.contains { rawValue.hasPrefix($0) }
    }

    private static func isCommodity(_ type: NSPasteboard.PasteboardType) -> Bool {
        commodityTypes.contains(type.rawValue.lowercased())
    }

    /// 按项目顺序单次读取首个非空表示，读不到时回退到剪贴板聚合读取。
    /// 避免 `Array.lazy.compactMap { $0.data(forType:) }.first` 触发双次跨进程读取及中途失效时的强制解包崩溃。
    @MainActor
    public static func firstNonEmptyData(
        forType type: NSPasteboard.PasteboardType,
        in items: [NSPasteboardItem],
        fallback pasteboard: NSPasteboard
    ) -> Data? {
        for item in items {
            if let data = item.data(forType: type), !data.isEmpty {
                return data
            }
        }
        if let data = pasteboard.data(forType: type), !data.isEmpty {
            return data
        }
        return nil
    }

    /// 多个项目或带有原生格式（如 AICB、PDF、RTF）时才需要保存源数据。
    @MainActor
    public static func needsSnapshot(_ pasteboard: NSPasteboard) -> Bool {
        let items = pasteboard.pasteboardItems ?? []
        let significantItems = items.filter { item in
            item.types.contains { !isEphemeral($0) }
        }
        return significantItems.count > 1
            || significantItems.contains { item in
                item.types.contains { !isEphemeral($0) && !isCommodity($0) }
            }
    }

    /// 剪贴板没有位图预览但原生提供 PDF 图稿（如 Illustrator 的 PDF + AICB / SVG）时返回 true。
    /// 若同时带有纯文本且仅附带 PDF/RTF，则视为富文本而不抢占文本记录。
    @MainActor
    public static func shouldCapturePDFArtwork(_ pasteboard: NSPasteboard) -> Bool {
        let items = pasteboard.pasteboardItems ?? []
        guard items.contains(where: { $0.types.contains(.pdf) }) else { return false }
        let hasNonEmptyString: Bool = {
            guard items.contains(where: { $0.types.contains(.string) }),
                  let text = pasteboard.string(forType: .string) else {
                return false
            }
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }()
        if !hasNonEmptyString {
            return true
        }
        return items.contains { item in
            item.types.contains { type in
                let rawValue = type.rawValue.lowercased()
                return !isEphemeral(type)
                    && !isCommodity(type)
                    && type != .pdf
                    && !rtfTypes.contains(rawValue)
            }
        }
    }

    /// 将 PDF 首页渲染为透明背景 PNG 预览图，供无位图表示的矢量图稿在历史面板展示。
    public static func renderPDFPreview(from pdfData: Data, maxPixelEdge: Int = 1600) -> Data? {
        guard maxPixelEdge > 0,
              let provider = CGDataProvider(data: pdfData as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else {
            return nil
        }
        let cropBox = page.getBoxRect(.cropBox)
        guard cropBox.width.isFinite, cropBox.height.isFinite,
              cropBox.width > 0, cropBox.height > 0 else {
            return nil
        }
        let isRotated = (page.rotationAngle % 180) != 0
        let orientedWidth = Double(isRotated ? cropBox.height : cropBox.width)
        let orientedHeight = Double(isRotated ? cropBox.width : cropBox.height)
        let scale = min(2.0, Double(maxPixelEdge) / max(orientedWidth, orientedHeight))
        let pixelWidth = max(1, Int((orientedWidth * scale).rounded()))
        let pixelHeight = max(1, Int((orientedHeight * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        let targetRect = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        context.clear(targetRect)
        let transform = page.getDrawingTransform(
            .cropBox,
            rect: targetRect,
            rotate: 0,
            preserveAspectRatio: true
        )
        context.concatenate(transform)
        context.drawPDFPage(page)
        guard let cgImage = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// 立即读取延迟提供的数据。与预览相同的位图只记引用，不计入预算；
    /// 进程绑定/承诺标记类型忽略，通用格式读不出时略过，原生格式读不出时拒绝保存残缺的源数据。
    /// 传入 `only` 时只取这些格式。
    @MainActor
    public static func capture(
        from pasteboard: NSPasteboard,
        preview: Data? = nil,
        previewType: NSPasteboard.PasteboardType? = nil,
        only wantedTypes: Set<NSPasteboard.PasteboardType>? = nil,
        maximumBytes: Int64
    ) throws -> Data {
        let changeCount = pasteboard.changeCount
        var items: [[Representation]] = []
        var totalBytes: Int64 = 0
        for item in pasteboard.pasteboardItems ?? [] {
            let persistentTypes = item.types.filter { !isEphemeral($0) && wantedTypes?.contains($0) ?? true }
            guard !persistentTypes.isEmpty else { continue }
            var representations: [Representation] = []
            for type in persistentTypes {
                guard let data = item.data(forType: type) else {
                    if isCommodity(type) { continue }
                    throw ClipboardPasteboardSnapshotError.unreadableRepresentation(type: type.rawValue)
                }
                if type == previewType, let preview, data == preview {
                    representations.append(Representation(type: type.rawValue, data: Data(), usesPreview: true))
                    continue
                }
                totalBytes += Int64(data.count)
                guard totalBytes <= maximumBytes else {
                    throw ClipboardRecordFactoryError.imageTooLarge(maximumBytes: maximumBytes)
                }
                representations.append(Representation(type: type.rawValue, data: data, usesPreview: nil))
            }
            guard !representations.isEmpty else { throw ClipboardPasteboardSnapshotError.unreadableNativeData }
            items.append(representations)
        }
        guard !items.isEmpty, pasteboard.changeCount == changeCount else {
            throw ClipboardPasteboardSnapshotError.unreadableNativeData
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Self(items: items))
        guard Int64(data.count) <= maximumBytes else {
            throw ClipboardRecordFactoryError.imageTooLarge(maximumBytes: maximumBytes)
        }
        return data
    }

    /// 把「与预览图相同」的引用换回真正的数据，之后就不再依赖预览图。
    public static func embeddingPreview(_ preview: Data, in snapshot: Data) throws -> Data {
        let decoded = try PropertyListDecoder().decode(Self.self, from: snapshot)
        let items = decoded.items.map { representations in
            representations.map { $0.usesPreview == true ? Representation(type: $0.type, data: preview, usesPreview: nil) : $0 }
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Self(items: items))
    }

    /// 先验证和准备全部格式，成功后再替换目标剪贴板。
    @MainActor
    public static func restore(_ data: Data, preview: Data? = nil, to pasteboard: NSPasteboard) throws -> Bool {
        let items = try restoredItems(data, preview: preview)
        pasteboard.clearContents()
        return pasteboard.writeObjects(items)
    }

    @MainActor
    public static func restoredItems(_ data: Data, preview: Data? = nil) throws -> [NSPasteboardItem] {
        let snapshot = try PropertyListDecoder().decode(Self.self, from: data)
        guard !snapshot.items.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var restored: [NSPasteboardItem] = []
        for representations in snapshot.items {
            let persistent = representations.filter {
                !isEphemeral(NSPasteboard.PasteboardType($0.type))
            }
            guard !persistent.isEmpty else { continue }
            let item = NSPasteboardItem()
            for representation in persistent {
                let bytes: Data
                if representation.usesPreview == true {
                    guard let preview else { throw ClipboardPasteboardSnapshotError.missingPreview }
                    bytes = preview
                } else {
                    bytes = representation.data
                }
                guard item.setData(
                    bytes,
                    forType: NSPasteboard.PasteboardType(representation.type)
                ) else { throw CocoaError(.fileReadCorruptFile) }
            }
            restored.append(item)
        }
        guard !restored.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return restored
    }
}
