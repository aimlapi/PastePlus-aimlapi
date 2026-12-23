import Compression
import CryptoKit
import Foundation

/// 信封外面的明文，只放中继转发需要的编号。它参与校验，改一位就解不开。
package struct SyncEnvelopeHeader: Codable, Equatable, Sendable {
    /// 协议版本。
    package var v: Int
    /// 用的是哪一把空间密钥。换钥匙的前后，两把会短暂并存。
    package var k: String
    package var from: String
    /// `*` 表示空间里的所有设备。
    package var to: String
    package var mid: String

    package init(v: Int = SyncProtocol.version, k: String, from: String, to: String = "*", mid: String = Data.syncRandom(8).syncHex) {
        self.v = v
        self.k = k
        self.from = from
        self.to = to
        self.mid = mid
    }
}

/// 每条消息在离开设备前都装进信封，所以换任何通道都是同一份密文。
///
///     "PPE1" | 头长 u32 | 头 JSON | nonce 12 | 密文 | 校验 16
///     密文解开后：压缩标志 u8 | 原长 u32 | 内长 u32 | 内容 | 补齐到 256 的倍数
///     内容（标志为 1 时先解压）：元数据长 u32 | 元数据 JSON | 正文长 u32 | 正文
package enum SyncEnvelope {
    private static let magic = Data("PPE1".utf8)
    private static let maximumHeader = 1024

    package static func seal(header: SyncEnvelopeHeader, meta: Data, body: Data = Data(), key: SymmetricKey) throws -> Data {
        let encodedHeader = try SyncJSON.encode(header)
        guard encodedHeader.count <= maximumHeader else { throw SyncError.tooLarge }
        var out = magic
        out.appendBigEndian(UInt32(encodedHeader.count))
        out.append(encodedHeader)

        var content = Data(capacity: 8 + meta.count + body.count)
        content.appendBigEndian(UInt32(meta.count))
        content.append(meta)
        content.appendBigEndian(UInt32(body.count))
        content.append(body)
        guard content.count <= SyncProtocol.maximumMessage else { throw SyncError.tooLarge }

        let originalCount = content.count
        var flag: UInt8 = 0
        if let compressed = SyncDeflate.compress(content) {
            content = compressed
            flag = 1
        }
        var plaintext = Data(capacity: 9 + content.count + 255)
        plaintext.append(flag)
        plaintext.appendBigEndian(UInt32(originalCount))
        plaintext.appendBigEndian(UInt32(content.count))
        plaintext.append(content)
        // 按 256 字节取整，不暴露短文字的长度。
        plaintext.append(Data(count: (256 - plaintext.count % 256) % 256))

        let box = try AES.GCM.seal(plaintext, using: key, authenticating: out)
        guard let combined = box.combined else { throw SyncError.malformed }
        out.append(combined)
        return out
    }

    /// 只读信封外面的编号，不解密。
    package static func header(of envelope: Data) throws -> SyncEnvelopeHeader {
        try split(envelope).header
    }

    package static func open(_ envelope: Data, key: SymmetricKey) throws -> (header: SyncEnvelopeHeader, meta: Data, body: Data) {
        let parts = try split(envelope)
        guard parts.header.v == SyncProtocol.version else { throw SyncError.unsupportedVersion(parts.header.v) }
        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: parts.sealed), using: key, authenticating: parts.prefix)
        } catch {
            throw SyncError.authenticationFailed
        }
        var reader = SyncByteReader(plaintext)
        let flag = try reader.u8()
        let originalCount = try reader.u32()
        var content = try reader.take(reader.u32())
        guard originalCount <= SyncProtocol.maximumMessage else { throw SyncError.tooLarge }
        switch flag {
        case 0: break
        case 1: content = try SyncDeflate.decompress(content, count: originalCount)
        default: throw SyncError.malformed
        }
        var inner = SyncByteReader(content)
        let meta = try inner.take(inner.u32())
        let body = try inner.take(inner.u32())
        return (parts.header, meta, body)
    }

    private static func split(_ envelope: Data) throws -> (header: SyncEnvelopeHeader, prefix: Data, sealed: Data) {
        var reader = SyncByteReader(envelope)
        guard try reader.take(4) == magic else { throw SyncError.malformed }
        let count = try reader.u32()
        guard count <= maximumHeader else { throw SyncError.malformed }
        let encoded = try reader.take(count)
        let header = try SyncJSON.decode(SyncEnvelopeHeader.self, from: encoded)
        return (header, Data(envelope.prefix(8 + count)), reader.rest())
    }
}

package enum SyncJSON {
    package static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    package static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw SyncError.malformed
        }
    }
}

/// 不带文件头的 DEFLATE，两端系统库都支持。
enum SyncDeflate {
    /// 太短，或省不到 10% 时返回 nil，按原样发送。苹果的压缩函数遇到压不动的数据会返回 0，同样按原样发送。
    static func compress(_ data: Data) -> Data? {
        guard data.count > 512 else { return nil }
        var out = Data(count: data.count)
        let written = out.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                    source.bindMemory(to: UInt8.self).baseAddress!, source.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0, written * 10 < data.count * 9 else { return nil }
        return Data(out.prefix(written))
    }

    static func decompress(_ data: Data, count: Int) throws -> Data {
        guard count > 0, !data.isEmpty else { throw SyncError.malformed }
        var out = Data(count: count)
        let written = out.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                    source.bindMemory(to: UInt8.self).baseAddress!, source.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == count else { throw SyncError.malformed }
        return out
    }
}
