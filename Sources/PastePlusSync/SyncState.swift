import CryptoKit
import Foundation

/// 保存密钥的地方：macOS 是钥匙串，Windows 是用系统数据保护加密的文件。密钥不进数据库，也不进设置导出。
public protocol SyncSecretStore: Sendable {
    func read() throws -> Data?
    func write(_ data: Data) throws
}

/// 只存在于系统钥匙串里的内容。
struct SyncSecrets: Codable {
    struct Retired: Codable {
        var seed: Data
        var retiredAt: Int64
    }

    var deviceID: String
    var privateKey: Data
    var seed: Data?
    /// 换掉的旧钥匙，只用来认出还没换新钥匙的设备，30 天后删除。
    var retired: [Retired] = []
}

/// 不含密钥的本机状态：名单、去重记录和上次可用的地址。
struct SyncState: Codable {
    var version = 1
    var name: String
    var renamedAt: Int64
    var color: Int?
    var coloredAt: Int64?
    /// 这份状态属于哪台电脑。迁移助理会把它连同密钥一起搬到新电脑，靠它发现并换一个新身份。
    var host: String
    /// 第几代空间密钥；用恢复码加入、还没连上任何设备时为 0。
    var epoch = 0
    /// 本机加入同步的时间。比它更晚加入的设备才提示「某某加入了同步」。
    var joinedAt: Int64 = 0
    var devices: [SyncDeviceRecord] = []
    var removed: [String] = []
    var latest: SyncTimestamp?
    var seen: [SyncTimestamp] = []
    /// 每台设备上次连通的地址，下次先试它。
    var reachable: [String: SyncEndpoint] = [:]
    var lastSeen: [String: Int64] = [:]

    /// 本机的名字和颜色改了。
    mutating func describeItself(as own: SyncDeviceRecord) {
        (name, renamedAt, color, coloredAt) = (own.name, own.renamedAt, own.color, own.coloredAt)
    }
}

/// 读写本机状态。只在引擎的队列上使用。
final class SyncVault {
    static let retiredKeyLifetime: Int64 = 30 * 24 * 3600 * 1000
    /// 每次握手都要逐把试，不能无限攒下去。
    static let maximumRetiredKeys = 16

    private let file: URL
    private let secretStore: SyncSecretStore
    private(set) var identity: SyncDeviceIdentity
    private(set) var space: SyncSpaceKey?
    private(set) var retired: [(key: SyncSpaceKey, retiredAt: Int64)] = []
    var state: SyncState
    /// 身份或钥匙变了，还没有存进钥匙串。
    private var hasUnsavedSecrets = false

    init(directory: URL, secrets: SyncSecretStore, name: String, host: String, now: Int64) throws {
        file = directory.appendingPathComponent("sync-state.json")
        secretStore = secrets
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) }
        let stored = try secrets.read().flatMap { try? JSONDecoder().decode(SyncSecrets.self, from: $0) }
        state = saved ?? SyncState(name: name, renamedAt: now, host: host)
        space = stored?.seed.flatMap(SyncSpaceKey.init(seed:))
        retired = (stored?.retired ?? []).compactMap { item in
            SyncSpaceKey(seed: item.seed).map { ($0, item.retiredAt) }
        }.filter { now - $0.retiredAt < Self.retiredKeyLifetime }
        if let stored, let known = SyncDeviceIdentity(id: stored.deviceID, privateKey: stored.privateKey), state.host == host {
            identity = known
        } else {
            // 第一次使用，或者这份数据是从另一台电脑迁移过来的：两台电脑不能共用一个身份。
            identity = SyncDeviceIdentity()
            if state.host != host { (state.host, state.name, state.renamedAt) = (host, name, now) }
            hasUnsavedSecrets = true
            try save()
        }
    }

    /// 已经建立或加入了同步空间。
    var isConfigured: Bool { space != nil }

    /// 当前钥匙在前，后面是还没过期的旧钥匙。
    var usableKeys: [SyncSpaceKey] { (space.map { [$0] } ?? []) + retired.map(\.key) }

    func key(withID id: String) -> SyncSpaceKey? { usableKeys.first { $0.keyID == id } }

    // 下面几个只改内存，改完要调用 `save()`。

    func adopt(_ key: SyncSpaceKey, epoch: Int, now: Int64) {
        if let space, space != key { retired.insert((space, now), at: 0) }
        retired.removeAll { $0.key == key || now - $0.retiredAt >= Self.retiredKeyLifetime }
        retired = Array(retired.prefix(Self.maximumRetiredKeys))
        space = key
        state.epoch = epoch
        hasUnsavedSecrets = true
    }

    /// 退出同步：忘掉钥匙和名单，换一个新身份，以后重新加入时就是一台新设备。
    func forget() {
        space = nil
        retired = []
        identity = SyncDeviceIdentity()
        // 颜色也忘掉：下次加入的可能是另一组设备，要重新分一种没人用的。
        state = SyncState(name: state.name, renamedAt: state.renamedAt, host: state.host, latest: state.latest)
        hasUnsavedSecrets = true
    }

    func renewIdentity() {
        identity = SyncDeviceIdentity()
        hasUnsavedSecrets = true
    }

    /// 先存钥匙，再存名单。钥匙存不进去时名单也不动，重启后读到的两份才对得上。
    func save() throws {
        if hasUnsavedSecrets {
            let secrets = SyncSecrets(
                deviceID: identity.id, privateKey: identity.privateKey.rawRepresentation, seed: space?.seed,
                retired: retired.map { .init(seed: $0.key.seed, retiredAt: $0.retiredAt) }
            )
            try secretStore.write(JSONEncoder().encode(secrets))
            hasUnsavedSecrets = false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(state).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
