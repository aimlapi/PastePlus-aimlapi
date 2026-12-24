import CryptoKit
import Foundation

/// 跨设备同步的错误。界面按类型给出说明，日志只写类型，不写内容。
public enum SyncError: Error, Equatable, Sendable {
    /// 格式不对或被截断。
    case malformed
    /// 解不开：钥匙不对，或内容被改过。
    case authenticationFailed
    /// 对方用了这个版本不认识的协议。
    case unsupportedVersion(Int)
    case tooLarge
    case timedOut
    case closed
    /// 来源内容在传输途中变了，或已经不在了。
    case sourceUnavailable
    case diskFull
}

public enum SyncRejection: String, Codable, Equatable, Sendable {
    /// 自己已被其他设备移除。
    case removed
    /// 恢复码是换钥匙之前的旧码。
    case outdatedCode = "outdated"
    /// 已经有一条更合适的连接。
    case duplicate
    /// 对方关闭了同步。
    case stopped
    /// 对方退出了同步空间。
    case left
}

/// 按大端序读取。协议里的整数都是大端序。
package struct SyncByteReader {
    private let data: Data
    private var position: Data.Index

    package init(_ data: Data) {
        self.data = data
        position = data.startIndex
    }

    package var remaining: Int { data.endIndex - position }

    /// 返回从 0 开始编号的独立副本，调用方不用处理切片下标。
    package mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, count <= remaining else { throw SyncError.malformed }
        defer { position += count }
        return Data(data[position..<(position + count)])
    }

    package mutating func u8() throws -> UInt8 {
        guard remaining >= 1 else { throw SyncError.malformed }
        defer { position += 1 }
        return data[position]
    }

    package mutating func u32() throws -> Int {
        guard remaining >= 4 else { throw SyncError.malformed }
        defer { position += 4 }
        return data[position..<(position + 4)].reduce(0) { $0 << 8 | Int($1) }
    }

    package mutating func rest() -> Data {
        defer { position = data.endIndex }
        return Data(data[position...])
    }
}

package extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    mutating func appendBigEndian(_ value: UInt64) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    static func bigEndian(_ value: UInt32) -> Data {
        var data = Data(capacity: 4)
        data.appendBigEndian(value)
        return data
    }

    var syncHex: String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(count * 2)
        for byte in self {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 15)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    init?(syncHex text: String) {
        let bytes = Array(text.utf8)
        guard bytes.count.isMultiple(of: 2) else { return nil }
        func nibble(_ value: UInt8) -> UInt8? {
            switch value {
            case 48...57: value - 48
            case 65...70: value - 55
            case 97...102: value - 87
            default: nil
            }
        }
        var out = Data(capacity: bytes.count / 2)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            guard let high = nibble(bytes[index]), let low = nibble(bytes[index + 1]) else { return nil }
            out.append(high << 4 | low)
        }
        self = out
    }

    static func syncRandom(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    static func syncSHA256(_ parts: Data...) -> Data {
        var hash = SHA256()
        for part in parts { hash.update(data: part) }
        return Data(hash.finalize())
    }
}

package extension SymmetricKey {
    var syncData: Data { withUnsafeBytes { Data($0) } }
}

/// 协议常量。改动任何一个都会让新旧版本互不相通。
public enum SyncProtocol {
    public static let version = 1
    /// IANA 未登记；被占用时改用系统分配的端口。
    public static let defaultPort: UInt16 = 47823
    public static let serviceType = "_pasteplus-sync._tcp"

    /// 随事件一起发送的内容上限，超过的部分改为对方来取。
    package static let inlineBudget = 256 * 1024
    /// 块越小，线路慢的时候断开重连要重传的越少。
    package static let chunkSize = 256 * 1024
    /// 握手完成前只接受很小的数据，避免陌生连接占用内存。
    package static let maximumHandshakeFrame = 1024
    package static let maximumFrame = 1536 * 1024
    /// 解压后的消息上限，防止很小的密文解出巨大的内容。
    package static let maximumMessage = 8 << 20
    /// 一次复制里文件和文件夹的数量上限。
    public static let maximumFileItems = 2000
    /// 第几代空间密钥。没有人会换上百万次钥匙，超出的一定是坏数据。
    package static let epochs = 0...1_000_000
}
