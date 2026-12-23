import CryptoKit
import Foundation

/// 一个方向的加密状态。同一把钥匙下计数器只增不减，收发两端各自同步递增。
package struct SyncCipherState: Sendable {
    private let key: SymmetricKey
    private var counter: UInt64 = 0

    package init(key: SymmetricKey) {
        self.key = key
    }

    private var nonce: AES.GCM.Nonce {
        get throws {
            var bytes = Data(count: 4)
            bytes.appendBigEndian(counter)
            return try AES.GCM.Nonce(data: bytes)
        }
    }

    package mutating func seal(_ plaintext: Data, authenticating associated: Data = Data()) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: associated)
        counter += 1
        var out = Data(capacity: plaintext.count + 16)
        out.append(box.ciphertext)
        out.append(box.tag)
        return out
    }

    package mutating func open(_ ciphertext: Data, authenticating associated: Data = Data()) throws -> Data {
        guard ciphertext.count >= 16 else { throw SyncError.authenticationFailed }
        do {
            let box = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: ciphertext.dropLast(16),
                tag: ciphertext.suffix(16)
            )
            let plaintext = try AES.GCM.open(box, using: key, authenticating: associated)
            counter += 1
            return plaintext
        } catch {
            throw SyncError.authenticationFailed
        }
    }
}

/// Noise 握手（https://noiseprotocol.org/noise.html）的 XX 模式，三条消息：
/// → e　← e, ee, s, es　→ s, se
///
/// - `link`：平时连接用，混入两把由空间密钥推导的钥匙。不属于同一空间的设备，第一条消息就解不开。
/// - `pairing`：配对时用。新设备还没有空间密钥，靠用户核对 6 位数字来排除中间人。
package struct SyncHandshake: Sendable {
    package enum Mode: Sendable {
        case link([Data])
        case pairing

        var name: String {
            switch self {
            case .link: "Noise_XXpsk0+psk3_25519_AESGCM_SHA256"
            case .pairing: "Noise_XX_25519_AESGCM_SHA256"
            }
        }

        package var prologue: Data {
            switch self {
            case .link: Data("pasteplus-link-v1".utf8)
            case .pairing: Data("pasteplus-pair-v1".utf8)
            }
        }
    }

    package struct Session: Sendable {
        package var sending: SyncCipherState
        package var receiving: SyncCipherState
        /// 双方独立算出的握手摘要，配对时用来生成 6 位数字。
        package let transcript: Data
        package let remotePublicKey: Data
    }

    private typealias Agreement = Curve25519.KeyAgreement

    package let isInitiator: Bool
    private let presharedKeys: [Data]
    private let staticKey: Agreement.PrivateKey
    private let ephemeralKey: Agreement.PrivateKey
    private var remoteStatic: Agreement.PublicKey?
    private var remoteEphemeral: Agreement.PublicKey?
    private var hash: Data
    private var chainingKey: Data
    private var cipher: SyncCipherState?
    private var step = 0

    package init(
        initiator: Bool,
        mode: Mode,
        staticKey: Curve25519.KeyAgreement.PrivateKey,
        ephemeralKey: Curve25519.KeyAgreement.PrivateKey = .init(),
        prologue: Data? = nil
    ) {
        isInitiator = initiator
        self.staticKey = staticKey
        self.ephemeralKey = ephemeralKey
        if case let .link(keys) = mode { presharedKeys = keys } else { presharedKeys = [] }
        let name = Data(mode.name.utf8)
        hash = name.count <= 32 ? name + Data(count: 32 - name.count) : Data.syncSHA256(name)
        chainingKey = hash
        mixHash(prologue ?? mode.prologue)
    }

    /// 是否轮到自己发送。
    package var isMyTurn: Bool { step < 3 && step.isMultiple(of: 2) == isInitiator }
    package var isFinished: Bool { step == 3 }

    package mutating func write(_ payload: Data = Data()) throws -> Data {
        guard isMyTurn else { throw SyncError.malformed }
        var out = Data()
        switch step {
        case 0:
            mixPresharedKey(0)
            out += writeEphemeral()
        case 1:
            out += writeEphemeral()
            try mixAgreement(ephemeralKey, remoteEphemeral)
            out += try encrypt(staticKey.publicKey.rawRepresentation)
            try mixAgreement(staticKey, remoteEphemeral)
        default:
            out += try encrypt(staticKey.publicKey.rawRepresentation)
            try mixAgreement(staticKey, remoteEphemeral)
            mixPresharedKey(1)
        }
        out += try encrypt(payload)
        step += 1
        return out
    }

    @discardableResult
    package mutating func read(_ message: Data) throws -> Data {
        guard step < 3, !isMyTurn else { throw SyncError.malformed }
        var reader = SyncByteReader(message)
        switch step {
        case 0:
            mixPresharedKey(0)
            try readEphemeral(reader.take(32))
        case 1:
            try readEphemeral(reader.take(32))
            try mixAgreement(ephemeralKey, remoteEphemeral)
            remoteStatic = try publicKey(decrypt(reader.take(48)))
            try mixAgreement(ephemeralKey, remoteStatic)
        default:
            remoteStatic = try publicKey(decrypt(reader.take(48)))
            try mixAgreement(ephemeralKey, remoteStatic)
            mixPresharedKey(1)
        }
        let payload = try decrypt(reader.rest())
        step += 1
        return payload
    }

    package func finish() throws -> Session {
        guard isFinished, let remoteStatic else { throw SyncError.malformed }
        let keys = Self.expand(chainingKey, Data(), 2).map { SyncCipherState(key: SymmetricKey(data: $0)) }
        return Session(
            sending: keys[isInitiator ? 0 : 1],
            receiving: keys[isInitiator ? 1 : 0],
            transcript: hash,
            remotePublicKey: remoteStatic.rawRepresentation
        )
    }

    // MARK: - Noise 的基本运算

    private static func expand(_ chainingKey: Data, _ material: Data, _ count: Int) -> [Data] {
        let extracted = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(
            for: material, using: SymmetricKey(data: chainingKey)
        )))
        var out: [Data] = []
        for index in 1...count {
            let input = (out.last ?? Data()) + Data([UInt8(index)])
            out.append(Data(HMAC<SHA256>.authenticationCode(for: input, using: extracted)))
        }
        return out
    }

    private mutating func mixHash(_ data: Data) {
        hash = Data.syncSHA256(hash, data)
    }

    private mutating func mixKey(_ material: Data) {
        let keys = Self.expand(chainingKey, material, 2)
        chainingKey = keys[0]
        cipher = SyncCipherState(key: SymmetricKey(data: keys[1]))
    }

    private mutating func mixPresharedKey(_ index: Int) {
        guard !presharedKeys.isEmpty else { return }
        let keys = Self.expand(chainingKey, presharedKeys[index], 3)
        chainingKey = keys[0]
        mixHash(keys[1])
        cipher = SyncCipherState(key: SymmetricKey(data: keys[2]))
    }

    private mutating func mixAgreement(_ mine: Agreement.PrivateKey, _ theirs: Agreement.PublicKey?) throws {
        guard let theirs else { throw SyncError.malformed }
        do {
            let secret = try mine.sharedSecretFromKeyAgreement(with: theirs)
            mixKey(secret.withUnsafeBytes { Data($0) })
        } catch {
            throw SyncError.authenticationFailed
        }
    }

    private mutating func writeEphemeral() -> Data {
        let key = ephemeralKey.publicKey.rawRepresentation
        mixHash(key)
        if !presharedKeys.isEmpty { mixKey(key) }
        return key
    }

    private mutating func readEphemeral(_ key: Data) throws {
        remoteEphemeral = try publicKey(key)
        mixHash(key)
        if !presharedKeys.isEmpty { mixKey(key) }
    }

    private func publicKey(_ data: Data) throws -> Agreement.PublicKey {
        guard let key = try? Agreement.PublicKey(rawRepresentation: data) else { throw SyncError.malformed }
        return key
    }

    private mutating func encrypt(_ plaintext: Data) throws -> Data {
        let out = try cipher?.seal(plaintext, authenticating: hash) ?? plaintext
        mixHash(out)
        return out
    }

    private mutating func decrypt(_ ciphertext: Data) throws -> Data {
        let out = try cipher?.open(ciphertext, authenticating: hash) ?? ciphertext
        mixHash(ciphertext)
        return out
    }
}

/// 配对时给用户核对的 6 位数字。
///
/// 加入的一方先发出随机数的承诺值，等对方公开随机数以后，才公开自己的。中间人必须在看到对方的随机数之前
/// 就定下自己的，所以没有办法凑出两边相同的数字，每次尝试只有百万分之一的机会。
package enum SyncPairingCode {
    package static func commitment(for nonce: Data) -> Data {
        Data.syncSHA256(Data("pasteplus-commit-v1".utf8), nonce)
    }

    package static func digits(transcript: Data, joinerNonce: Data, hostNonce: Data) -> String {
        let digest = Data.syncSHA256(Data("pasteplus-sas-v1".utf8), transcript, joinerNonce, hostNonce)
        let value = digest.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return String(format: "%06llu", value % 1_000_000)
    }
}
