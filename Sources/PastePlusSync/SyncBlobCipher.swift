import CryptoKit
import Foundation

/// 大内容的描述，随事件一起发送。钥匙是一次性的，每份内容一把。
public struct SyncBlobReference: Codable, Equatable, Sendable {
    public let id: String
    public let size: Int64
    package let key: Data

    package init(id: String = Data.syncRandom(8).syncHex, size: Int64, key: Data = .syncRandom(32)) {
        self.id = id
        self.size = size
        self.key = key
    }

    package var isValid: Bool { id.count == 16 && Data(syncHex: id) != nil && size > 0 && key.count == 32 }
    package var chunkCount: Int { Int((size + Int64(SyncProtocol.chunkSize) - 1) / Int64(SyncProtocol.chunkSize)) }

    package func chunkRange(_ index: Int) -> Range<Int64> {
        let start = Int64(index) * Int64(SyncProtocol.chunkSize)
        return start..<min(size, start + Int64(SyncProtocol.chunkSize))
    }
}

/// 分块加密：`nonce 12 | 密文 | 校验 16`。编号、序号和总大小都参与校验，换位置、截断或拼接都会被发现。
/// nonce 用随机数而不是序号：来源文件中途被改写时，也不会用同样的钥匙和 nonce 加密两份不同的内容。
package enum SyncBlobCipher {
    package static func seal(_ chunk: Data, index: Int, of blob: SyncBlobReference) throws -> Data {
        guard Int64(chunk.count) == Int64(blob.chunkRange(index).count) else { throw SyncError.sourceUnavailable }
        guard let combined = try AES.GCM.seal(
            chunk, using: SymmetricKey(data: blob.key), authenticating: associated(index, blob)
        ).combined else { throw SyncError.malformed }
        return combined
    }

    package static func open(_ sealed: Data, index: Int, of blob: SyncBlobReference) throws -> Data {
        guard index >= 0, index < blob.chunkCount else { throw SyncError.malformed }
        let chunk: Data
        do {
            chunk = try AES.GCM.open(
                AES.GCM.SealedBox(combined: sealed), using: SymmetricKey(data: blob.key), authenticating: associated(index, blob)
            )
        } catch {
            throw SyncError.authenticationFailed
        }
        guard Int64(chunk.count) == Int64(blob.chunkRange(index).count) else { throw SyncError.malformed }
        return chunk
    }

    private static func associated(_ index: Int, _ blob: SyncBlobReference) -> Data {
        var data = Data(blob.id.utf8)
        data.appendBigEndian(UInt32(index))
        data.appendBigEndian(UInt64(blob.size))
        return data
    }
}
