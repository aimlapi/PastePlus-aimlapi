import CryptoKit
import Foundation
import PastePlusSync

/// macOS 与 Windows 共用的对照数据。两边的测试都读同一份文件，任何一端改动破坏互通，测试立即失败。
///
/// 重新生成：`swift run PastePlusCoreBehaviorTests --write-sync-vectors <Noise 公开向量> <输出文件>`。
/// 只有协议有意改动时才应该重新生成；`writer` 为 `csharp` 的样本由 `windows/tools/PastePlus.SyncPeer --samples` 产生，会原样保留。
struct SyncVectors: Codable {
    struct Noise: Codable {
        struct Message: Codable { let payload, ciphertext: String }
        let protocol_name, init_prologue, init_static, init_ephemeral, resp_prologue, resp_static, resp_ephemeral: String
        let init_psks, resp_psks: [String]
        let messages: [Message]
    }
    struct SpaceKey: Codable {
        struct Tag: Codable { let hour: Int; let device, tag: String }
        let seed, recoveryCode, keyID, envelopeKey: String
        let linkKeys: [String]
        let lanTags: [Tag]
    }
    struct RecoveryInput: Codable { let input, result: String }
    struct PairingCode: Codable { let transcript, joinerNonce, hostNonce, commitment, digits: String }
    struct Timestamp: Codable { let latest: String?; let now: Int64; let device, next: String }
    struct TextFingerprint: Codable { let value, fingerprint: String }
    struct PixelFingerprint: Codable { let width, height: Int; let rgba, fingerprint: String }
    struct FileFingerprint: Codable { let items: [SyncFileItem]; let fingerprint: String }
    struct Envelope: Codable { let writer, key: String; let header: SyncEnvelopeHeader; let meta, body: String; let sealed: Data }
    struct Chunk: Codable { let writer: String; let blob: SyncBlobReference; let index: Int; let plain: String; let sealed: Data }
    struct FileNames: Codable { let paths: [String]; let mac, windows: [String?] }
    struct Address: Codable { let host, kind: String }
    struct Endpoint: Codable { let input: String; let host: String?; let port: Int? }
    struct PolicyStep: Codable { let op, fingerprint: String; let id: String?; let presence: SyncPresence?; let now: Double; let wall: Int64?; let expect: String? }

    var noise: [Noise]
    var spaceKeys: [SpaceKey]
    var recoveryInputs: [RecoveryInput]
    var pairingCodes: [PairingCode]
    var timestamps: [Timestamp]
    var textFingerprints: [TextFingerprint]
    var pixelFingerprints: [PixelFingerprint]
    var fileFingerprints: [FileFingerprint]
    var envelopes: [Envelope]
    var chunks: [Chunk]
    var fileNames: [FileNames]
    var addresses: [Address]
    var endpoints: [Endpoint]
    var policy: [PolicyStep]
    /// 每种消息的元数据样本。
    var messages: [String]
    /// 配对时每一步的消息样本。
    var pairingMessages: [String]

    static func load() throws -> SyncVectors {
        guard let url = Bundle.module.url(forResource: "sync-vectors-v1", withExtension: "json", subdirectory: "Fixtures") else {
            fatalError("缺少对照数据 sync-vectors-v1.json")
        }
        return try JSONDecoder().decode(SyncVectors.self, from: Data(contentsOf: url))
    }
}

/// 可重复的随机数（SplitMix64）。
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    /// 不能先乘上 `next()` 里那个步长，否则相邻的种子只是同一串数字错开一位。
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension SyncVectors {
    private static func hex(_ text: String) -> Data { Data(syncHex: text)! }

    static func recoveryResult(_ input: String) -> String {
        do {
            return try SyncSpaceKey(recoveryCode: input).seed.syncHex
        } catch let error as SyncSpaceKey.CodeError {
            return "\(error)"
        } catch {
            return "unexpected"
        }
    }

    static func fileNameResults(_ paths: [String], _ platform: SyncPlatform) -> [String?] {
        var resolver = SyncFileNameResolver(platform: platform)
        return paths.map { resolver.resolve($0) }
    }

    /// 按步骤执行并给出判断，生成和核对用的是同一段代码。
    static func runPolicy(_ steps: [PolicyStep]) -> [String] {
        var policy = SyncRelayPolicy(device: "00000000000000aa")
        return steps.map { step in
            switch step.op {
            case "local":
                switch policy.decideLocal(
                    fingerprint: step.fingerprint, presence: step.presence ?? .away, now: step.now, wallMillis: step.wall ?? 0
                ) {
                case let .send(id): return "send:\(id)"
                case let .skip(reason): return "skip:\(reason)"
                }
            case "arrive":
                policy.didArrive(step.fingerprint, now: step.now)
                return ""
            default:
                return "\(policy.decideRemote(id: SyncTimestamp(step.id!)!, fingerprint: step.fingerprint, now: step.now))"
            }
        }
    }

    // MARK: - 生成

    static func generate(noise: [Noise], keeping old: SyncVectors?) throws -> SyncVectors {
        let seeds = ["00000000000000000000000000000000000000", "fffffffffffffffffffffffffffffffffffffc", "0123456789abcdeffedcba98765432100f1e2c"]
        let spaceKeys = seeds.map { seed in
            let key = SyncSpaceKey(seed: hex(seed))!
            return SpaceKey(
                seed: seed, recoveryCode: key.recoveryCode, keyID: key.keyID, envelopeKey: key.envelopeKey.syncData.syncHex,
                linkKeys: key.linkKeys.map(\.syncHex),
                lanTags: [(490_000, ""), (490_001, ""), (490_000, "a1b2c3d4e5f60718")].map {
                    .init(hour: $0.0, device: $0.1, tag: key.lanTag(hour: $0.0, device: $0.1))
                }
            )
        }
        let code = spaceKeys[2].recoveryCode
        var broken = Array(code)
        broken[0] = broken[0] == "7" ? "8" : "7"
        let inputs = [
            code, code.lowercased().replacingOccurrences(of: "-", with: " "), "  " + code.replacingOccurrences(of: "-", with: "") + "\n",
            code.replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l"),
            String(broken), String(code.dropLast()), code + "0", code.replacingOccurrences(of: "-", with: "_"), "", "你好",
        ]

        let pairing = [(1, 2, 3), (9, 8, 7)].map { a, b, c in
            let parts = [a, b, c].map { Data(repeating: UInt8($0), count: 32) }
            return PairingCode(
                transcript: parts[0].syncHex, joinerNonce: parts[1].syncHex, hostNonce: parts[2].syncHex,
                commitment: SyncPairingCode.commitment(for: parts[1]).syncHex,
                digits: SyncPairingCode.digits(transcript: parts[0], joinerNonce: parts[1], hostNonce: parts[2])
            )
        }

        let clocks: [(String?, Int64)] = [
            (nil, 1_766_500_000_123), ("1766500000123-0000-bb", 1_766_500_000_124), ("1766500000123-0000-bb", 1_766_500_000_123),
            ("1766500009999-0041-bb", 1_766_500_000_000), ("1766500000123-9999-bb", 1_766_500_000_123), (nil, -5),
        ]
        let timestamps = clocks.map { latest, now in
            Timestamp(latest: latest, now: now, device: "aa", next: SyncTimestamp.next(after: latest.flatMap(SyncTimestamp.init), nowMillis: now, device: "aa").description)
        }

        let texts = ["", "abc", "  abc \n", "a\r\nb\rc\n\r\nd", "\u{FEFF}\u{200B}零宽\u{3000}", "跨端同步 🍎→🪟", "e\u{301}", "é", "\u{85}x\u{A0}", "a\u{2028}b\u{2029}"]
        let files: [[SyncFileItem]] = [
            [SyncFileItem(path: "报告.pdf", size: 1024, modifiedMillis: 1_766_500_000_987)],
            [SyncFileItem(path: "e\u{301}", size: 1, modifiedMillis: 1), SyncFileItem(path: "b", isDirectory: true), SyncFileItem(path: "b/x.txt", size: 3, modifiedMillis: 5), SyncFileItem(path: "a.txt", size: 0, modifiedMillis: 1000)],
        ]

        let bodies = ["", "你好，world", String(repeating: "<p style=\"color:#333\">rich 富文本</p>\n", count: 60)]
        let envelopeSpace = SyncSpaceKey(seed: hex(seeds[2]))!
        let envelopeKey = envelopeSpace.envelopeKey
        let envelopes = try bodies.enumerated().map { index, body in
            let header = SyncEnvelopeHeader(k: envelopeSpace.keyID, from: "a1b2c3d4e5f60718", to: index == 0 ? "*" : "1122334455667788", mid: "000000000000000\(index)")
            return Envelope(
                writer: "swift", key: envelopeKey.syncData.syncHex, header: header, meta: #"{"type":"test"}"#, body: body,
                sealed: try SyncEnvelope.seal(header: header, meta: Data(#"{"type":"test"}"#.utf8), body: Data(body.utf8), key: envelopeKey)
            )
        } + (old?.envelopes.filter { $0.writer != "swift" } ?? [])

        let blob = SyncBlobReference(id: "00112233445566ff", size: Int64(SyncProtocol.chunkSize) + 10, key: Data(repeating: 7, count: 32))
        let chunks = [Chunk(
            writer: "swift", blob: blob, index: 1, plain: Data("0123456789".utf8).syncHex,
            sealed: try SyncBlobCipher.seal(Data("0123456789".utf8), index: 1, of: blob)
        )] + (old?.chunks.filter { $0.writer != "swift" } ?? [])

        let pathSets = [
            ["照片.jpg", "a/b/c.txt", "a/b/C.txt", "A/d.txt", "a/b"],
            ["../x"], ["a/../../x"], ["/etc/passwd"], ["a//b"], ["."], [""], ["a/./b"],
            ["CON", "con.txt", "COM1.log", "COM10", "lpt9", "nul.tar.gz", "aux "],
            ["a:b.txt", "a?b.txt", "tab\there", "back\\slash", "..\\..\\x", "trailing. ", "trailing"],
            [".gitignore", ".GITIGNORE", "e\u{301}.txt", "é.txt", "README", "readme", "README"],
            [String(repeating: "长", count: 120) + ".txt", String(repeating: "x", count: 300)],
        ]
        let hosts = [
            "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.32.0.1", "192.168.31.8", "192.169.0.1", "100.64.0.1", "100.127.255.254", "100.128.0.1",
            "169.254.3.4", "198.18.0.1", "198.19.255.1", "8.8.8.8", "::1", "fe80::1%en0", "fd7a:115c:a1e0::1234", "fd00::1", "2408:8000::1", "::ffff:192.168.1.2", "not-an-ip",
        ]
        let typed = [
            "100.64.0.3", " my-mac.tail1234.ts.net ", "192.168.1.5:50000", "[fd7a::1]:50001", "fd7a::1", "[fd7a::1]", "host:0", "host:70000", "300.1.1.1",
            "a b", "", "http://x", "-bad.com", "mac", "x..y", "[mac]:80", "1.2.3.4:",
        ]

        return SyncVectors(
            noise: noise, spaceKeys: spaceKeys, recoveryInputs: inputs.map { .init(input: $0, result: recoveryResult($0)) },
            pairingCodes: pairing, timestamps: timestamps,
            textFingerprints: texts.map { .init(value: $0, fingerprint: SyncFingerprint.text($0)) },
            pixelFingerprints: [(2, 1, "ff0000ff00ff0080"), (3, 2, (0..<24).map { String(format: "%02x", $0 * 11) }.joined())].map {
                .init(width: $0.0, height: $0.1, rgba: $0.2, fingerprint: SyncFingerprint.pixels(width: $0.0, height: $0.1, rgba: hex($0.2)))
            },
            fileFingerprints: files.map { .init(items: $0, fingerprint: SyncFingerprint.files($0)) },
            envelopes: envelopes, chunks: chunks,
            fileNames: pathSets.map { .init(paths: $0, mac: fileNameResults($0, .mac), windows: fileNameResults($0, .windows)) },
            addresses: hosts.map { .init(host: $0, kind: SyncAddress.kind(of: $0).rawValue) },
            endpoints: typed.map { let e = SyncEndpoint(userInput: $0); return .init(input: $0, host: e?.host, port: e.map { Int($0.port) }) },
            policy: policyTrace(), messages: try messageSamples(), pairingMessages: try pairingSamples()
        )
    }

    /// 随机走 500 步，时间间隔有意落在各条规则的边界两侧。
    private static func policyTrace() -> [PolicyStep] {
        var random = SeededGenerator(20_261_224)
        var steps: [PolicyStep] = []
        var now = 100.0
        var issued: [String] = []
        for index in 0..<500 {
            // 中间插一段密集复制，触发“一分钟 40 次”的暂停。
            let burst = (300..<350).contains(index)
            now += burst ? 0.5 : [0.2, 1, 4, 9, 10, 11, 15, 30, 61].randomElement(using: &random)!
            let wall = 1_766_500_000_000 + Int64(now * 1000) - (index % 37 == 0 ? 90_000 : 0)
            // 文字、尺寸相同的图片、只换了修改时间的文件都要有。
            let fingerprint = burst ? "burst\(index)" : [
                "t\(Int.random(in: 0..<4, using: &random))", "t\(index)", "i8x8.\(Int.random(in: 0..<3, using: &random))",
                "f\(Int.random(in: 0..<2, using: &random)).\(Int.random(in: 0..<3, using: &random))",
            ].randomElement(using: &random)!
            let step: PolicyStep
            switch burst ? 0 : Int.random(in: 0..<10, using: &random) {
            case 0..<5:
                step = .init(op: "local", fingerprint: fingerprint, id: nil, presence: burst ? .acting : SyncPresence(rawValue: Int.random(in: 0..<3, using: &random)), now: now, wall: wall, expect: nil)
            default:
                let reuse = !issued.isEmpty && Int.random(in: 0..<5, using: &random) == 0
                let shift = [-120_000, -40, 0, 40, 5000].randomElement(using: &random)!
                let id = reuse ? issued.randomElement(using: &random)! : SyncTimestamp(
                    millis: wall + Int64(shift), counter: Int.random(in: 0..<3, using: &random), device: "00000000000000bb"
                ).description
                issued.append(id)
                step = .init(op: "remote", fingerprint: fingerprint, id: id, presence: nil, now: now, wall: nil, expect: nil)
            }
            steps.append(step)
            if index % 11 == 0 {
                steps.append(.init(op: "arrive", fingerprint: fingerprint, id: nil, presence: nil, now: now + 0.1, wall: nil, expect: nil))
            }
        }
        return zip(steps, runPolicy(steps)).map { step, result in
            .init(op: step.op, fingerprint: step.fingerprint, id: step.id, presence: step.presence, now: step.now, wall: step.wall, expect: result)
        }
    }

    private static let sampleDevice = SyncDeviceRecord(
        id: "a1b2c3d4e5f60718", name: "书房的 Mac", renamedAt: 5, platform: .mac, publicKey: Data(repeating: 3, count: 32),
        addedAt: 1, addresses: [SyncEndpoint(host: "192.168.1.5")], addressesAt: 9, color: 4, coloredAt: 7
    )

    private static func messageSamples() throws -> [String] {
        let id = SyncTimestamp("1766500000123-0000-a1b2c3d4e5f60718")!
        let device = sampleDevice
        // 以后才有的平台：这个版本不认识，也要能读出来并原样转告别人。
        let phone = SyncDeviceRecord(
            id: "ffeeddccbbaa0099", name: "\"手机\" \\ /", renamedAt: 6, platform: SyncPlatform(rawValue: "ios"),
            publicKey: Data(repeating: 0xFB, count: 32), addedAt: 2
        )
        let event = SyncClipEvent(
            id: id, fingerprint: "00ff", representations: [
                SyncRepresentation(type: "text/plain", length: 5),
                SyncRepresentation(type: "image/png", blob: SyncBlobReference(id: "00112233445566ff", size: 9, key: Data(repeating: 1, count: 32))),
                SyncRepresentation(type: "files", files: [
                    SyncFileItem(path: "a", isDirectory: true),
                    SyncFileItem(path: "a/run.sh", size: 3, modifiedMillis: 7, isExecutable: true, isQuarantined: true),
                    SyncFileItem(path: "a/link", link: "run.sh"),
                ]),
            ], source: .init(app: "Safari", id: "com.apple.Safari")
        )
        let samples: [SyncMessage] = [
            .hello(SyncHello(device: device.id, epoch: 3, keyID: "0011223344556677", purpose: .bulk, instance: "ab")),
            .info(SyncInfo(devices: [device, phone], removed: ["ffffffffffffffff"], clock: id, latest: .init(id: id, age: 1500))),
            .info(SyncInfo(devices: [], removed: [], clock: nil, latest: nil)),
            .clip(event, body: Data()), .ack(id), .want(id), .fetch(SyncFetch(blob: "00112233445566ff", index: 4)), .dial,
            .rekey(SyncRekey(epoch: 4, seed: Data(repeating: 4, count: 19), devices: [device], removed: [])), .bye(.outdatedCode),
        ]
        return try samples.map { String(decoding: try $0.encoded().meta, as: UTF8.self) }
    }

    private static func pairingSamples() throws -> [String] {
        let value = Data((0..<32).map { UInt8($0 * 8) })
        let samples: [SyncPairingMessage] = [
            .init(step: .offer, name: "书房的 Mac", platform: .mac, value: value), .init(step: .nonce, name: "PC", platform: .windows, value: value),
            .init(step: .reveal, value: value), .init(step: .confirm, device: sampleDevice),
            .init(step: .welcome, space: SyncRekey(epoch: 2, seed: Data(repeating: 4, count: 19), devices: [sampleDevice], removed: ["ffffffffffffffff"])),
            .init(step: .done), .init(step: .cancel),
        ]
        return try samples.map { String(decoding: try SyncJSON.encode($0), as: UTF8.self) }
    }

    static func write(noisePath: String, to path: String) throws {
        let noise = try JSONDecoder().decode([Noise].self, from: Data(contentsOf: URL(fileURLWithPath: noisePath)))
        let output = URL(fileURLWithPath: path)
        let old = try? JSONDecoder().decode(SyncVectors.self, from: Data(contentsOf: output))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(generate(noise: noise, keeping: old)) + Data("\n".utf8)).write(to: output)
    }

    // MARK: - 核对

    func check() throws {
        expectEqual(noise.count, 2)
        for vector in noise { try Self.checkNoise(vector) }
        for vector in spaceKeys {
            let key = SyncSpaceKey(seed: Self.hex(vector.seed))!
            expectEqual(key.recoveryCode, vector.recoveryCode)
            expectEqual(try SyncSpaceKey(recoveryCode: vector.recoveryCode), key)
            expectEqual(key.keyID, vector.keyID)
            expectEqual(key.envelopeKey.syncData.syncHex, vector.envelopeKey)
            expectEqual(key.linkKeys.map(\.syncHex), vector.linkKeys)
            for tag in vector.lanTags { expectEqual(key.lanTag(hour: tag.hour, device: tag.device), tag.tag) }
        }
        for vector in recoveryInputs { expectEqual(Self.recoveryResult(vector.input), vector.result, "恢复码输入：\(vector.input)") }
        for vector in pairingCodes {
            let (transcript, joiner, host) = (Self.hex(vector.transcript), Self.hex(vector.joinerNonce), Self.hex(vector.hostNonce))
            expectEqual(SyncPairingCode.commitment(for: joiner).syncHex, vector.commitment)
            expectEqual(SyncPairingCode.digits(transcript: transcript, joinerNonce: joiner, hostNonce: host), vector.digits)
        }
        for vector in timestamps {
            let latest = vector.latest.flatMap(SyncTimestamp.init)
            expectEqual(SyncTimestamp.next(after: latest, nowMillis: vector.now, device: vector.device).description, vector.next)
        }
        for vector in textFingerprints { expectEqual(SyncFingerprint.text(vector.value), vector.fingerprint, "文字指纹：\(vector.value)") }
        for vector in pixelFingerprints {
            expectEqual(SyncFingerprint.pixels(width: vector.width, height: vector.height, rgba: Self.hex(vector.rgba)), vector.fingerprint)
        }
        for vector in fileFingerprints { expectEqual(SyncFingerprint.files(vector.items), vector.fingerprint) }
        for vector in envelopes {
            let opened = try SyncEnvelope.open(vector.sealed, key: SymmetricKey(data: Self.hex(vector.key)))
            expectEqual(opened.header, vector.header)
            expectEqual(String(decoding: opened.meta, as: UTF8.self), vector.meta)
            expectEqual(String(decoding: opened.body, as: UTF8.self), vector.body, "\(vector.writer) 写的信封")
        }
        for vector in chunks {
            expectEqual(try SyncBlobCipher.open(vector.sealed, index: vector.index, of: vector.blob).syncHex, vector.plain)
        }
        for vector in fileNames {
            expectEqual(Self.fileNameResults(vector.paths, .mac), vector.mac)
            expectEqual(Self.fileNameResults(vector.paths, .windows), vector.windows)
        }
        for vector in addresses { expectEqual(SyncAddress.kind(of: vector.host).rawValue, vector.kind, vector.host) }
        for vector in endpoints {
            let endpoint = SyncEndpoint(userInput: vector.input)
            expectEqual(endpoint?.host, vector.host, "地址输入：\(vector.input)")
            expectEqual(endpoint.map { Int($0.port) }, vector.port)
        }
        for (index, result) in Self.runPolicy(policy).enumerated() { expectEqual(result, policy[index].expect, "防循环规则第 \(index) 步") }
        for sample in messages {
            let decoded = try SyncMessage(meta: Data(sample.utf8), body: Data())
            expectEqual(String(decoding: try decoded.encoded().meta, as: UTF8.self), sample)
        }
        if case .unknown = try SyncMessage(meta: Data(#"{"type":"future","x":1}"#.utf8), body: Data()) {} else { fatalError("不认识的消息应当忽略") }
        for sample in pairingMessages {
            let decoded = try SyncJSON.decode(SyncPairingMessage.self, from: Data(sample.utf8))
            expectEqual(String(decoding: try SyncJSON.encode(decoded), as: UTF8.self), sample)
        }
    }

    private static func checkNoise(_ vector: Noise) throws {
        func side(_ initiator: Bool) throws -> SyncHandshake {
            let psks = (initiator ? vector.init_psks : vector.resp_psks).map(hex)
            return SyncHandshake(
                initiator: initiator, mode: psks.isEmpty ? .pairing : .link(psks),
                staticKey: try .init(rawRepresentation: hex(initiator ? vector.init_static : vector.resp_static)),
                ephemeralKey: try .init(rawRepresentation: hex(initiator ? vector.init_ephemeral : vector.resp_ephemeral)),
                prologue: hex(initiator ? vector.init_prologue : vector.resp_prologue)
            )
        }
        var (initiator, responder) = (try side(true), try side(false))
        for (index, message) in vector.messages.prefix(3).enumerated() {
            let sent = index == 1 ? try responder.write(hex(message.payload)) : try initiator.write(hex(message.payload))
            expectEqual(sent.syncHex, message.ciphertext, "\(vector.protocol_name) 第 \(index + 1) 条握手消息")
            let received = index == 1 ? try initiator.read(sent) : try responder.read(sent)
            expectEqual(received.syncHex, message.payload)
        }
        var (a, b) = (try initiator.finish(), try responder.finish())
        expectEqual(a.transcript, b.transcript)
        for (index, message) in vector.messages.dropFirst(3).enumerated() {
            let sent = index.isMultiple(of: 2) ? try b.sending.seal(hex(message.payload)) : try a.sending.seal(hex(message.payload))
            expectEqual(sent.syncHex, message.ciphertext, "\(vector.protocol_name) 第 \(index + 1) 条传输消息")
            expectEqual((index.isMultiple(of: 2) ? try a.receiving.open(sent) : try b.receiving.open(sent)).syncHex, message.payload)
        }
    }
}
