import CryptoKit
import Foundation

/// 空间密钥：150 比特随机数。写成 32 个字符（含 10 比特校验）就是给用户抄写的恢复码，
/// 其他钥匙都由它推导，用途互相独立。
public struct SyncSpaceKey: Equatable, Sendable {
    public enum CodeError: Error, Equatable, Sendable {
        case wrongLength
        case invalidCharacter
        case checksumMismatch
    }

    /// 去掉了容易看错的 I、L、O、U。
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private static let checksumLabel = Data("pasteplus-recovery-v1".utf8)
    private static let salt = Data("pasteplus-sync-v1".utf8)

    /// 19 字节，最后 2 比特恒为 0。
    package let seed: Data

    public init() {
        var bytes = Data.syncRandom(19)
        bytes[18] &= 0b1111_1100
        seed = bytes
    }

    package init?(seed: Data) {
        guard seed.count == 19, seed[seed.endIndex - 1] & 0b11 == 0 else { return nil }
        self.seed = Data(seed)
    }

    /// 接受大小写、空格和短横线的任意写法，并把常见的看错字符纠正过来。
    public init(recoveryCode: String) throws {
        var values: [UInt8] = []
        for character in recoveryCode.uppercased() where !character.isWhitespace && character != "-" && character != "–" && character != "—" {
            let corrected: Character = switch character {
            case "O": "0"
            case "I", "L": "1"
            default: character
            }
            guard let index = Self.alphabet.firstIndex(of: corrected) else { throw CodeError.invalidCharacter }
            values.append(UInt8(index))
        }
        guard values.count == 32 else { throw CodeError.wrongLength }
        var packed = Data(count: 20)
        for (index, value) in values.enumerated() {
            for bit in 0..<5 where value >> (4 - bit) & 1 == 1 {
                let position = index * 5 + bit
                packed[position / 8] |= 0x80 >> (position % 8)
            }
        }
        var seed = Data(packed.prefix(19))
        seed[18] &= 0b1111_1100
        let checksum = Int(packed[18] & 0b11) << 8 | Int(packed[19])
        guard checksum == Self.checksum(of: seed) else { throw CodeError.checksumMismatch }
        self.seed = seed
    }

    /// 8 组、每组 4 个字符，用短横线分开。
    public var recoveryCode: String {
        let checksum = Self.checksum(of: seed)
        var packed = seed + Data([UInt8(checksum & 0xFF)])
        packed[18] |= UInt8(checksum >> 8)
        var out = ""
        for index in 0..<32 {
            if index > 0, index.isMultiple(of: 4) { out.append("-") }
            var value = 0
            for bit in 0..<5 {
                let position = index * 5 + bit
                value = value << 1 | Int(packed[position / 8] >> (7 - position % 8) & 1)
            }
            out.append(Self.alphabet[value])
        }
        return out
    }

    private static func checksum(of seed: Data) -> Int {
        let digest = Data.syncSHA256(checksumLabel, seed)
        return Int(digest[0]) << 2 | Int(digest[1] >> 6)
    }

    package func derive(_ info: String, count: Int = 32) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: seed),
            salt: Self.salt,
            info: Data(info.utf8),
            outputByteCount: count
        )
    }

    /// 用来判断两台设备手里是不是同一把钥匙，本身不泄露钥匙。
    package var keyID: String { derive("key-id", count: 8).syncData.syncHex }
    package var envelopeKey: SymmetricKey { derive("envelope") }
    package var linkKeys: [Data] { [derive("link-psk0").syncData, derive("link-psk3").syncData] }

    /// 局域网广播里的标签：每小时换一次，只有同一空间的设备算得出来。
    /// `device` 为空时是整个空间的标签，否则是某台设备的标签。
    package func lanTag(hour: Int, device: String = "") -> String {
        let message = Data("\(hour)|\(device)".utf8)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: derive("lan-tag"))).prefix(8).syncHexString
    }
}

private extension Data {
    var syncHexString: String { Data(self).syncHex }
}

/// 本机的长期身份：随机编号加一对 X25519 密钥。
public struct SyncDeviceIdentity: Sendable {
    public let id: String
    package let privateKey: Curve25519.KeyAgreement.PrivateKey

    public init() {
        id = Data.syncRandom(8).syncHex
        privateKey = Curve25519.KeyAgreement.PrivateKey()
    }

    package init?(id: String, privateKey: Data) {
        guard id.count == 16, Data(syncHex: id) != nil,
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
        else { return nil }
        self.id = id
        self.privateKey = key
    }

    package var publicKey: Data { privateKey.publicKey.rawRepresentation }
}
