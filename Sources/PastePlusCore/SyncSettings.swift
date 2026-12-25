import Foundation

/// 跨设备同步的开关。空间密钥和设备名单由同步引擎单独保存，不在这里。
public struct SyncSettings: Codable, Equatable, Sendable {
    public static let `default` = SyncSettings()
    /// 自动接收上限的可选值，单位 MB。更大的内容先问用户。
    public static let automaticLimitOptions = [10, 50, 200, 1000]

    /// 总开关。关闭后不监听端口、不连接任何设备，名单和密钥都保留。
    public var isEnabled: Bool
    public var sendsClipboard: Bool
    public var receivesClipboard: Bool
    public var automaticLimitMB: Int

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case sendsClipboard
        case receivesClipboard
        case automaticLimitMB
    }

    public init(isEnabled: Bool = true, sendsClipboard: Bool = true, receivesClipboard: Bool = true, automaticLimitMB: Int = 50) {
        self.isEnabled = isEnabled
        self.sendsClipboard = sendsClipboard
        self.receivesClipboard = receivesClipboard
        self.automaticLimitMB = min(max(automaticLimitMB, 1), 10_000)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            isEnabled: (try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true,
            sendsClipboard: (try? container.decodeIfPresent(Bool.self, forKey: .sendsClipboard)) ?? true,
            receivesClipboard: (try? container.decodeIfPresent(Bool.self, forKey: .receivesClipboard)) ?? true,
            automaticLimitMB: (try? container.decodeIfPresent(Int.self, forKey: .automaticLimitMB)) ?? 50
        )
    }
}
