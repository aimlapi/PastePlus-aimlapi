import Foundation

/// 一次复制的内容。界面层负责和系统剪贴板互相转换。
public struct SyncClipContent: Sendable {
    public enum Kind: Sendable, Equatable { case text, image, files }

    public struct Image: Sendable, Equatable {
        /// 例如 `image/png`。
        public var type: String
        public var data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    /// 历史里记成哪一类，也决定用什么算指纹。
    public var kind: Kind
    public var text: String?
    public var html: Data?
    public var rtf: Data?
    public var url: String?
    public var image: Image?
    /// 设计软件等的私有格式快照，只在相同系统之间发送。
    public var native: Data?
    /// 发送时是原文件，接收时是已经落到本机的副本。
    public var files: [URL]

    public init(
        kind: Kind, text: String? = nil, html: Data? = nil, rtf: Data? = nil, url: String? = nil,
        image: Image? = nil, native: Data? = nil, files: [URL] = []
    ) {
        self.kind = kind
        self.text = text
        self.html = html
        self.rtf = rtf
        self.url = url
        self.image = image
        self.native = native
        self.files = files
    }
}

/// 本机的一次复制，准备交给其他设备。
public struct SyncLocalClip: Sendable {
    public var content: SyncClipContent
    public var fingerprint: String
    /// 有人正在操作这台电脑，且内容没有「来自其他设备」的标记。
    public var isAttended: Bool
    /// 发现这次复制时的单调时钟，见 `SyncClock.now`。
    public var capturedAt: TimeInterval
    public var application: String?
    package var files: SyncFileManifest?
    /// 很小的文件直接随事件发送，省掉一次来回。
    package var inlineFiles: Data?

    /// 计算指纹、列出文件夹里的内容，可能要几十毫秒，在后台调用。
    /// 返回 nil 表示没有能同步的内容；文件太多时抛出 `.tooLarge`。
    public static func prepare(
        _ content: SyncClipContent, isAttended: Bool, capturedAt: TimeInterval, application: String?
    ) throws -> SyncLocalClip? {
        var manifest: SyncFileManifest?
        var inlineFiles: Data?
        let fingerprint: String?
        switch content.kind {
        case .files:
            let built = try SyncFileManifest(urls: content.files)
            manifest = built
            if built.totalSize <= SyncProtocol.inlineBudget { inlineFiles = try built.read(0..<built.totalSize) }
            fingerprint = built.items.isEmpty ? nil : SyncFingerprint.files(built.items)
        case .image:
            fingerprint = content.image.flatMap { SyncFingerprint.image($0.data) }
        case .text:
            fingerprint = content.text.flatMap { SyncFingerprint.canonicalText($0).isEmpty ? nil : SyncFingerprint.text($0) }
        }
        guard let fingerprint else { return nil }
        return SyncLocalClip(
            content: content, fingerprint: fingerprint, isAttended: isAttended,
            capturedAt: capturedAt, application: application, files: manifest, inlineFiles: inlineFiles
        )
    }
}

public enum SyncClock {
    /// 单调时钟的秒数，睡眠期间也在走。
    public static var now: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
    }

    static var wallMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// 从其他设备收到、已经完整的一次复制。
public struct SyncIncomingClip: Sendable {
    public let id: SyncTimestamp
    public let fingerprint: String
    public let content: SyncClipContent
    public let deviceID: String
    public let deviceName: String
    public let application: String?
    /// 由用户点了「接收」才传的大内容。
    public let wasRequested: Bool
}
