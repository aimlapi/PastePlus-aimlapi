import Foundation

// 信封里的消息。字段名尽量短，两端必须一致；新增字段要允许缺省，旧版本会忽略不认识的字段和类型。

package enum SyncMessageType: String {
    case hello, info, clip, ack, want, fetch, dial, rekey, bye, direct
}

private struct SyncMessageTag: Decodable {
    let type: String
}

package enum SyncMessage: Sendable {
    case hello(SyncHello)
    case info(SyncInfo)
    case clip(SyncClipEvent, body: Data)
    /// 已经收到这个事件。
    case ack(SyncTimestamp)
    /// 连接建立后，向最初复制的那台设备要它最近的一次复制。
    case want(SyncTimestamp)
    /// 取一份大内容里的一段。
    case fetch(SyncFetch)
    /// 请对方再拨一条专门传大内容的连接过来。
    case dial
    case rekey(SyncRekey)
    case bye(SyncRejection)
    /// 指定发给一台设备的内容，两边互相告诉进展。
    case direct(SyncDirectReport)
    /// 更高版本新增的消息，忽略即可。
    case unknown

    private struct Tag: Encodable { let type: String }
    private struct Tagged<Value: Encodable>: Encodable {
        let type: SyncMessageType
        let value: Value
        func encode(to encoder: Encoder) throws {
            try value.encode(to: encoder)
            try Tag(type: type.rawValue).encode(to: encoder)
        }
    }
    private struct Reference: Codable { let id: SyncTimestamp }
    private struct Empty: Codable {}
    private struct Bye: Codable { let reason: String }

    package func encoded() throws -> (meta: Data, body: Data) {
        switch self {
        case let .hello(value): (try SyncJSON.encode(Tagged(type: .hello, value: value)), Data())
        case let .info(value): (try SyncJSON.encode(Tagged(type: .info, value: value)), Data())
        case let .clip(event, body): (try SyncJSON.encode(Tagged(type: .clip, value: event)), body)
        case let .ack(id): (try SyncJSON.encode(Tagged(type: .ack, value: Reference(id: id))), Data())
        case let .want(id): (try SyncJSON.encode(Tagged(type: .want, value: Reference(id: id))), Data())
        case let .fetch(value): (try SyncJSON.encode(Tagged(type: .fetch, value: value)), Data())
        case .dial: (try SyncJSON.encode(Tagged(type: .dial, value: Empty())), Data())
        case let .rekey(value): (try SyncJSON.encode(Tagged(type: .rekey, value: value)), Data())
        case let .bye(reason): (try SyncJSON.encode(Tagged(type: .bye, value: Bye(reason: reason.rawValue))), Data())
        case let .direct(value): (try SyncJSON.encode(Tagged(type: .direct, value: value)), Data())
        case .unknown: throw SyncError.malformed
        }
    }

    package init(meta: Data, body: Data) throws {
        guard let type = SyncMessageType(rawValue: try SyncJSON.decode(SyncMessageTag.self, from: meta).type) else {
            self = .unknown
            return
        }
        switch type {
        case .hello: self = .hello(try SyncJSON.decode(SyncHello.self, from: meta))
        case .info: self = .info(try SyncJSON.decode(SyncInfo.self, from: meta))
        case .clip: self = .clip(try SyncJSON.decode(SyncClipEvent.self, from: meta), body: body)
        case .ack: self = .ack(try SyncJSON.decode(Reference.self, from: meta).id)
        case .want: self = .want(try SyncJSON.decode(Reference.self, from: meta).id)
        case .fetch: self = .fetch(try SyncJSON.decode(SyncFetch.self, from: meta))
        case .dial: self = .dial
        case .rekey: self = .rekey(try SyncJSON.decode(SyncRekey.self, from: meta))
        case .bye:
            let reason = try SyncJSON.decode(Bye.self, from: meta).reason
            self = .bye(SyncRejection(rawValue: reason) ?? .stopped)
        case .direct: self = .direct(try SyncJSON.decode(SyncDirectReport.self, from: meta))
        }
    }
}

/// 握手后的第一条消息。对方可能还拿着旧钥匙，甚至已经被移除，所以只放确认身份必需的内容。
package struct SyncHello: Codable, Equatable, Sendable {
    package enum Purpose: String, Codable, Sendable {
        case main
        /// 专门传大内容的连接，免得堵住小消息。
        case bulk
    }

    package var device: String
    /// 第几代空间密钥；用恢复码加入、还不知道是第几代时为 0。
    package var epoch: Int
    package var keyID: String
    package var purpose: Purpose
    /// 每次启动都不同。钥匙相同而它不同，说明有另一台电脑用着同一个身份。
    package var instance: String

    package init(device: String, epoch: Int, keyID: String, purpose: Purpose, instance: String) {
        self.device = device
        self.epoch = epoch
        self.keyID = keyID
        self.purpose = purpose
        self.instance = instance
    }
}

/// 确认是同一空间的设备以后才交换的内容。
package struct SyncInfo: Codable, Equatable, Sendable {
    package struct Latest: Codable, Equatable, Sendable {
        package var id: SyncTimestamp
        /// 多少毫秒以前复制的，由发送方按自己的时钟算好，不跨设备比较时钟。
        package var age: Int64

        package init(id: SyncTimestamp, age: Int64) {
            self.id = id
            self.age = age
        }
    }

    package var devices: [SyncDeviceRecord]
    package var removed: [String]
    /// 见过的最大时刻。两台电脑的时钟可能差几小时，对齐之后，后复制的才总是排在后面。
    package var clock: SyncTimestamp?
    /// 本机自己最近的一次复制，只在它仍是当前共享内容时才带上。
    package var latest: Latest?
    /// 本机现在愿不愿意接收。没有这一项的是早期版本，还不认识「指定发给一台设备」。
    package var receives: Bool?

    package init(devices: [SyncDeviceRecord], removed: [String], clock: SyncTimestamp?, latest: Latest?, receives: Bool? = nil) {
        self.devices = devices
        self.removed = removed
        self.clock = clock
        self.latest = latest
        self.receives = receives
    }
}

/// 名单里的一台设备。
public struct SyncDeviceRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    /// 改名的时间，两边不一致时以较新的为准。
    var renamedAt: Int64
    /// 颜色的编号和选定的时间，规则和名字一样。早期版本没有这两项。
    var color: Int?
    var coloredAt: Int64?
    public var platform: SyncPlatform
    let publicKey: Data
    public var addedAt: Int64
    public var addresses: [SyncEndpoint]
    /// 地址是什么时候由这台设备自己报告的。
    var addressesAt: Int64

    enum CodingKeys: String, CodingKey {
        case id, name, renamedAt, color, coloredAt = "colorAt"
        case platform = "os", publicKey = "pub", addedAt, addresses = "addrs", addressesAt = "addrsAt"
    }

    package init(
        id: String, name: String, renamedAt: Int64, platform: SyncPlatform, publicKey: Data,
        addedAt: Int64, addresses: [SyncEndpoint] = [], addressesAt: Int64 = 0, color: Int? = nil, coloredAt: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.renamedAt = renamedAt
        self.color = color
        self.coloredAt = coloredAt
        self.platform = platform
        self.publicKey = publicKey
        self.addedAt = addedAt
        self.addresses = addresses
        self.addressesAt = addressesAt
    }

    package var isValid: Bool {
        id.count == 16 && Data(syncHex: id) != nil && publicKey.count == 32 && !name.isEmpty
            && name.count <= 128 && platform.rawValue.count <= 32 && addresses.count <= 64
    }

    /// 合并另一台设备手里的同一条记录：名字、颜色和地址各取较新的。
    /// - Returns: 内容有没有变化。只有时间变了不算，不值得再转告别人。
    mutating func merge(_ other: SyncDeviceRecord) -> Bool {
        guard other.id == id, other.publicKey == publicKey else { return false }
        let before = (name, color, addresses)
        if other.renamedAt > renamedAt { (name, renamedAt) = (other.name, other.renamedAt) }
        if other.coloredAt ?? 0 > coloredAt ?? 0 { (color, coloredAt) = (other.color, other.coloredAt) }
        if other.addressesAt > addressesAt { (addresses, addressesAt) = (other.addresses, other.addressesAt) }
        addedAt = min(addedAt, other.addedAt)
        return before != (name, color, addresses)
    }
}

package struct SyncFetch: Codable, Equatable, Sendable {
    package var blob: String
    package var index: Int

    package init(blob: String, index: Int) {
        self.blob = blob
        self.index = index
    }
}

/// 换钥匙：移除设备之后，把新的空间密钥交给还在名单里的设备。
package struct SyncRekey: Codable, Equatable, Sendable {
    package var epoch: Int
    package var seed: Data
    package var devices: [SyncDeviceRecord]
    package var removed: [String]

    package init(epoch: Int, seed: Data, devices: [SyncDeviceRecord], removed: [String]) {
        self.epoch = epoch
        self.seed = seed
        self.devices = devices
        self.removed = removed
    }
}

/// 一次复制。
package struct SyncClipEvent: Codable, Equatable, Sendable {
    package struct Source: Codable, Equatable, Sendable {
        package var app: String?
        /// Mac 应用的 Bundle ID。对方也装了这个应用的话，就能显示它的图标。
        package var id: String?

        package init(app: String?, id: String? = nil) {
            self.app = app
            self.id = id
        }
    }

    package var id: SyncTimestamp
    package var fingerprint: String
    package var representations: [SyncRepresentation]
    package var source: Source
    /// 用户指定发给这台设备的。没有这一项就是平时的同步。
    package var direct: Bool?

    package init(id: SyncTimestamp, fingerprint: String, representations: [SyncRepresentation], source: Source, direct: Bool? = nil) {
        self.id = id
        self.fingerprint = fingerprint
        self.representations = representations
        self.source = source
        self.direct = direct
    }

    enum CodingKeys: String, CodingKey {
        case id, fingerprint = "fp", representations = "reps", source = "src", direct
    }
}

/// 指定发给一台设备的内容现在怎么样了。发送的一方只会说「不发了」，其余都由接收的一方说。
package struct SyncDirectReport: Codable, Equatable, Sendable {
    package enum State: String, Sendable {
        case running, done
        /// 关着接收。
        case declined
        case cancelled, failed
    }

    package var id: SyncTimestamp
    private var stateName: String
    /// 已经收到多少字节。
    package var received: Int64?
    private var reason: String?

    enum CodingKeys: String, CodingKey {
        case id, stateName = "state", received = "got", reason
    }

    package init(id: SyncTimestamp, state: State, received: Int64? = nil, error: SyncError? = nil) {
        (self.id, stateName, self.received) = (id, state.rawValue, received)
        reason = error.map { Self.reasons[$0] ?? "malformed" }
    }

    /// 更高版本新增的状态是 nil，忽略即可。
    package var state: State? { State(rawValue: stateName) }

    package var error: SyncError { Self.reasons.first { $0.value == reason }?.key ?? .malformed }

    private static let reasons: [SyncError: String] = [.diskFull: "diskFull", .sourceUnavailable: "source", .timedOut: "timedOut"]
}

package struct SyncRepresentation: Codable, Equatable, Sendable {
    package enum Format {
        package static let text = "text/plain"
        package static let html = "text/html"
        package static let rtf = "text/rtf"
        package static let url = "text/uri"
        package static let files = "files"
        /// 设计软件等的私有格式，只在相同系统之间有用。
        package static func native(_ platform: SyncPlatform) -> String { "native/\(platform.rawValue)" }
    }

    package var type: String
    /// 随事件一起发送时的长度，内容按顺序放在正文里。
    package var length: Int?
    package var blob: SyncBlobReference?
    /// 只有文件才有：清单里的内容按顺序首尾相接，就是 `blob`。
    package var files: [SyncFileItem]?

    package init(type: String, length: Int? = nil, blob: SyncBlobReference? = nil, files: [SyncFileItem]? = nil) {
        self.type = type
        self.length = length
        self.blob = blob
        self.files = files
    }

    enum CodingKeys: String, CodingKey {
        case type = "t", length = "len", blob, files
    }
}

/// 文件清单里的一项。
public struct SyncFileItem: Codable, Equatable, Sendable {
    /// 相对路径，用 `/` 分隔。
    public var path: String
    public var size: Int64
    public var modifiedMillis: Int64
    public var isDirectory: Bool
    var isExecutable: Bool
    /// 原文件带有「来自互联网」的标记，副本也要带上。
    var isQuarantined: Bool
    /// 符号链接的目标，只在 Mac 之间有用。
    var link: String?

    enum CodingKeys: String, CodingKey {
        case path = "n", size = "s", modifiedMillis = "m", isDirectory = "d", isExecutable = "x", isQuarantined = "q", link = "l"
    }

    package init(
        path: String, size: Int64 = 0, modifiedMillis: Int64 = 0, isDirectory: Bool = false,
        isExecutable: Bool = false, isQuarantined: Bool = false, link: String? = nil
    ) {
        self.path = path
        self.size = size
        self.modifiedMillis = modifiedMillis
        self.isDirectory = isDirectory
        self.isExecutable = isExecutable
        self.isQuarantined = isQuarantined
        self.link = link
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        size = try container.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        modifiedMillis = try container.decodeIfPresent(Int64.self, forKey: .modifiedMillis) ?? 0
        isDirectory = try container.decodeIfPresent(Bool.self, forKey: .isDirectory) ?? false
        isExecutable = try container.decodeIfPresent(Bool.self, forKey: .isExecutable) ?? false
        isQuarantined = try container.decodeIfPresent(Bool.self, forKey: .isQuarantined) ?? false
        link = try container.decodeIfPresent(String.self, forKey: .link)
    }

    /// 取默认值的字段不写，两千个文件的清单能小很多。
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        if size != 0 { try container.encode(size, forKey: .size) }
        if modifiedMillis != 0 { try container.encode(modifiedMillis, forKey: .modifiedMillis) }
        if isDirectory { try container.encode(true, forKey: .isDirectory) }
        if isExecutable { try container.encode(true, forKey: .isExecutable) }
        if isQuarantined { try container.encode(true, forKey: .isQuarantined) }
        try container.encodeIfPresent(link, forKey: .link)
    }

    /// 占用传输流的字节数。
    package var streamSize: Int64 { isDirectory || link != nil ? 0 : size }
}
