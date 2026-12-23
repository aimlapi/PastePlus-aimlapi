import Foundation

/// 混合时钟的一个时刻：毫秒时间、同一毫秒内的计数、产生它的设备。
///
/// 它同时是事件的编号：同一台设备只增不减，不同设备带着各自的编号，所以全局唯一。
/// 只要收到过对方的上一次复制，本机之后的复制就一定更新，不受两台电脑时钟误差影响。
public struct SyncTimestamp: Comparable, Hashable, Sendable, Codable, CustomStringConvertible {
    public let millis: Int64
    public let counter: Int
    public let device: String

    package static let maximumCounter = 9999
    private static let maximumMillis: Int64 = 9_999_999_999_999

    package init(millis: Int64, counter: Int, device: String) {
        self.millis = millis
        self.counter = counter
        self.device = device
    }

    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].utf8.count == 13, parts[1].utf8.count == 4, !parts[2].isEmpty,
              parts[0].utf8.allSatisfy({ (48...57).contains($0) }),
              parts[1].utf8.allSatisfy({ (48...57).contains($0) }),
              let millis = Int64(parts[0]), let counter = Int(parts[1])
        else { return nil }
        self.init(millis: millis, counter: counter, device: String(parts[2]))
    }

    /// 位数固定，所以按字符串比较先后，结果和按数值比较相同。
    public var description: String { String(format: "%013lld-%04d-", millis, counter) + device }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.millis != rhs.millis { return lhs.millis < rhs.millis }
        if lhs.counter != rhs.counter { return lhs.counter < rhs.counter }
        return lhs.device < rhs.device
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let value = Self(try container.decode(String.self)) else { throw SyncError.malformed }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    /// 本机的下一个时刻：不早于现在，也一定晚于见过的任何时刻。
    package static func next(after latest: SyncTimestamp?, nowMillis: Int64, device: String) -> SyncTimestamp {
        let now = min(max(nowMillis, 0), maximumMillis)
        guard let latest, latest.millis >= now else { return SyncTimestamp(millis: now, counter: 0, device: device) }
        // 同一毫秒里的计数用完了，就把毫秒加一。
        return latest.counter < maximumCounter
            ? SyncTimestamp(millis: latest.millis, counter: latest.counter + 1, device: device)
            : SyncTimestamp(millis: latest.millis + 1, counter: 0, device: device)
    }
}
