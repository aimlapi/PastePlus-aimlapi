import AppKit
import CryptoKit
import Foundation
import PastePlusSync
import UniformTypeIdentifiers

/// 跨设备同步的检查。只跑这一组：`swift run PastePlusCoreBehaviorTests --sync`。
enum SyncBehaviorTests {
    static func runAll() async throws {
        try SyncVectors.load().check()
        try handshakeRejectsStrangersAndTampering()
        try envelopeRejectsTamperingAndOversizedContent()
        try blobChunksAreBoundToTheirPlace()
        try imageFingerprintSurvivesReencoding()
        filesFingerprintIgnoresLocation()
        symbolicLinksCannotEscape()
        inboundFilterAcceptsOnlyNearbyNetworks()
        relayPolicyFollowsTheRules()
        relayPolicyRemembersAcrossRestarts()
        await relayPolicyNeverLoops()
        try await SyncEngineTests.runAll()
        print("Sync checks passed")
    }

    private static func handshakeRejectsStrangersAndTampering() throws {
        let key = SyncSpaceKey()
        func pair(_ a: SyncHandshake.Mode, _ b: SyncHandshake.Mode) -> (SyncHandshake, SyncHandshake) {
            (SyncHandshake(initiator: true, mode: a, staticKey: .init()), SyncHandshake(initiator: false, mode: b, staticKey: .init()))
        }
        // 不是同一空间的设备，第一条消息就解不开，不需要回复任何东西。
        for wrong in [SyncHandshake.Mode.link(SyncSpaceKey().linkKeys), .pairing] {
            var (stranger, device) = pair(wrong, .link(key.linkKeys))
            let first = try stranger.write()
            expectThrows(.authenticationFailed) { try device.read(first) }
        }
        var (a, b) = pair(.link(key.linkKeys), .link(key.linkKeys))
        try b.read(a.write())
        var second = try b.write()
        second[40] ^= 1
        expectThrows(.authenticationFailed) { try a.read(second) }
        expectThrows(.malformed) { try b.write() }

        var (joiner, host) = pair(.pairing, .pairing)
        try host.read(joiner.write())
        try joiner.read(host.write())
        try host.read(joiner.write())
        expectEqual(try joiner.finish().transcript, try host.finish().transcript)
    }

    private static func envelopeRejectsTamperingAndOversizedContent() throws {
        let key = SyncSpaceKey().envelopeKey
        let header = SyncEnvelopeHeader(k: "0011223344556677", from: "a1b2c3d4e5f60718")
        // 压不动的数据要按原样发送，对方不能收到空内容。
        let noise = Data.syncRandom(100_000)
        let sealed = try SyncEnvelope.seal(header: header, meta: Data("{}".utf8), body: noise, key: key)
        expectEqual(try SyncEnvelope.open(sealed, key: key).body, noise)
        for index in [5, 20, 60, sealed.count - 1] {
            var broken = sealed
            broken[index] ^= 1
            expectTrue((try? SyncEnvelope.open(broken, key: key)) == nil, "改动第 \(index) 字节应当被发现")
        }
        expectTrue((try? SyncEnvelope.open(sealed.prefix(sealed.count - 1), key: key)) == nil)
        expectThrows(.authenticationFailed) { try SyncEnvelope.open(sealed, key: SyncSpaceKey().envelopeKey) }
        expectThrows(.tooLarge) {
            try SyncEnvelope.seal(header: header, meta: Data("{}".utf8), body: Data(count: SyncProtocol.maximumMessage), key: key)
        }
        let future = try SyncEnvelope.seal(header: SyncEnvelopeHeader(v: 2, k: "0011223344556677", from: "x"), meta: Data("{}".utf8), key: key)
        expectThrows(.unsupportedVersion(2)) { try SyncEnvelope.open(future, key: key) }
        // 短文字不暴露长度。
        expectEqual(
            try SyncEnvelope.seal(header: header, meta: Data("{}".utf8), body: Data("a".utf8), key: key).count,
            try SyncEnvelope.seal(header: header, meta: Data("{}".utf8), body: Data("一段稍长的文字".utf8), key: key).count
        )
    }

    private static func blobChunksAreBoundToTheirPlace() throws {
        let content = Data.syncRandom(SyncProtocol.chunkSize * 2 + 5)
        let blob = SyncBlobReference(size: Int64(content.count))
        expectEqual(blob.chunkCount, 3)
        let sealed = try (0..<3).map { index in
            let range = blob.chunkRange(index)
            return try SyncBlobCipher.seal(content[Int(range.lowerBound)..<Int(range.upperBound)], index: index, of: blob)
        }
        expectEqual(try sealed.enumerated().map { try SyncBlobCipher.open($1, index: $0, of: blob) }.reduce(Data(), +), content)
        expectThrows(.authenticationFailed) { try SyncBlobCipher.open(sealed[1], index: 0, of: blob) }
        let other = SyncBlobReference(id: blob.id, size: blob.size + 1, key: blob.key)
        expectThrows(.authenticationFailed) { try SyncBlobCipher.open(sealed[0], index: 0, of: other) }
        expectThrows(.malformed) { try SyncBlobCipher.open(sealed[0], index: 3, of: blob) }
        // 文件在传输途中变短了，不能把残缺的内容当成完整的发出去。
        expectThrows(.sourceUnavailable) { try SyncBlobCipher.seal(Data("短".utf8), index: 0, of: blob) }
    }

    private static func imageFingerprintSurvivesReencoding() throws {
        let image = testImage(width: 320, height: 200)
        let (png, tiff) = (encode(image, .png), encode(image, .tiff))
        expectFalse(png == tiff)
        expectEqual(SyncFingerprint.image(png), SyncFingerprint.image(tiff))
        expectFalse(SyncFingerprint.image(png) == SyncFingerprint.image(encode(testImage(width: 320, height: 201), .png)))
        expectNil(SyncFingerprint.image(Data("不是图片".utf8)))
    }

    private static func filesFingerprintIgnoresLocation() {
        let original = [SyncFileItem(path: "a.txt", size: 3, modifiedMillis: 1000_500), SyncFileItem(path: "dir", isDirectory: true)]
        let copy = [SyncFileItem(path: "dir", isDirectory: true), SyncFileItem(path: "a.txt", size: 3, modifiedMillis: 1000_999, isQuarantined: true)]
        expectEqual(SyncFingerprint.files(original), SyncFingerprint.files(copy))
        expectFalse(SyncFingerprint.files(original) == SyncFingerprint.files([SyncFileItem(path: "a.txt", size: 4, modifiedMillis: 1000_500)]))
    }

    private static func symbolicLinksCannotEscape() {
        func inside(_ links: [String: String]) -> Bool { SyncFileNameResolver.linksStayInside(links) }
        expectTrue(inside(["X.framework/Versions/Current": "A", "X.framework/X": "Versions/Current/X"]))
        expectTrue(inside(["d/a/b": "../c"]))
        for target in ["/etc/passwd", "../../x", "", "a/../../.."] { expectFalse(inside(["d/link": target]), target) }
        expectFalse(inside(["link": "file"]), "最外层的链接没有可以依附的文件夹")
        // 单看每一条都没有越界，串起来就绕到外面了。
        expectTrue(inside(["d/a/b/up": "../.."]))
        expectFalse(inside(["d/a/b/up": "../..", "d/a/b/out": "up/.."]))
        expectFalse(inside(["d/x": "y", "d/y": "x"]), "互相指向的链接")
    }

    private static func inboundFilterAcceptsOnlyNearbyNetworks() {
        let home = [
            SyncAddress.Interface(host: "192.168.1.5", mask: [255, 255, 255, 0]),
            SyncAddress.Interface(host: "2408:8000:1:2::5", mask: Array(repeating: 255, count: 8) + Array(repeating: 0, count: 8)),
        ]
        func accepts(_ host: String) -> Bool { SyncAddress.acceptsInbound(from: host, interfaces: home) }
        for host in ["192.168.1.9", "100.101.102.103", "fd7a:115c:a1e0::9", "fe80::1%en0", "2408:8000:1:2:abcd::1"] { expectTrue(accepts(host), host) }
        for host in ["8.8.8.8", "198.18.0.5", "127.0.0.1", "2408:8000:1:3::1", "2001:db8::1", "example.com"] { expectFalse(accepts(host), host) }
        expectTrue(SyncAddress.acceptsInbound(from: "127.0.0.1", interfaces: [], allowsLoopback: true))
        expectFalse(SyncAddress.localInterfaces().isEmpty)
        expectFalse(SyncAddress.localAddresses().contains { SyncAddress.kind(of: $0) == .loopback })
    }

    private static func relayPolicyFollowsTheRules() {
        var policy = SyncRelayPolicy(device: "aa")
        func id(_ millis: Int64) -> SyncTimestamp { SyncTimestamp(millis: millis, counter: 0, device: "bb") }
        func sends(_ decision: SyncRelayPolicy.LocalDecision) -> Bool { if case .send = decision { true } else { false } }

        // 收到的内容写入一次；同一事件从另一条通道再来一次，不再处理。
        expectEqual(policy.decideRemote(id: id(1000), fingerprint: "x", now: 0), .write)
        expectEqual(policy.decideRemote(id: id(1000), fingerprint: "x", now: 0.1), .duplicate)
        // 比当前旧的只进历史。
        expectEqual(policy.decideRemote(id: id(900), fingerprint: "old", now: 0.2), .historyOnly)
        // 规则 2：同样的内容又回来了。
        expectEqual(policy.decideLocal(fingerprint: "x", attended: true, now: 1, wallMillis: 2000), .skip(.unchanged))
        // 规则 2 的例外：过了 10 秒，用户在这台电脑上又复制了一次。
        expectTrue(sends(policy.decideLocal(fingerprint: "x", attended: true, now: 12, wallMillis: 3000)))
        expectEqual(policy.decideLocal(fingerprint: "x", attended: false, now: 30, wallMillis: 4000), .skip(.unchanged))
        // 规则 3：没人操作，而共享剪贴板刚动过。
        expectTrue(sends(policy.decideLocal(fingerprint: "y", attended: true, now: 31, wallMillis: 5000)))
        expectEqual(policy.decideLocal(fingerprint: "z", attended: false, now: 40.9, wallMillis: 6000), .skip(.carriedByAnotherTool))
        expectTrue(sends(policy.decideLocal(fingerprint: "z", attended: false, now: 41.1, wallMillis: 7000)))
        // 规则 4：对方的时钟快了 1 小时，本机之后的复制仍然更新。
        let fast = id(7000 + 3_600_000)
        expectEqual(policy.decideRemote(id: fast, fingerprint: "future", now: 60), .write)
        guard case let .send(next) = policy.decideLocal(fingerprint: "mine", attended: true, now: 61, wallMillis: 8000) else { fatalError("应当发送") }
        expectTrue(next > fast)
        expectTrue(policy.isCurrent(next))
        expectFalse(policy.isNews(fast))
        // 规则 5：一分钟内超过 40 次就暂停一分钟。
        var results: [SyncRelayPolicy.LocalDecision] = []
        for index in 0..<45 { results.append(policy.decideLocal(fingerprint: "b\(index)", attended: true, now: 200 + Double(index), wallMillis: 9_000_000)) }
        expectEqual(results.prefix(40).filter(sends).count, 40)
        expectEqual(results[40], .skip(.startedPause))
        expectEqual(results[41], .skip(.paused))
        expectTrue(sends(policy.decideLocal(fingerprint: "after", attended: true, now: 301, wallMillis: 9_100_000)))
    }

    private static func relayPolicyRemembersAcrossRestarts() {
        var policy = SyncRelayPolicy(device: "aa")
        let old = SyncTimestamp(millis: 9_000_000, counter: 3, device: "bb")
        _ = policy.decideRemote(id: old, fingerprint: "x", now: 0)
        var restarted = SyncRelayPolicy(device: "aa", latest: policy.latest, seen: policy.remembered)
        expectEqual(restarted.decideRemote(id: old, fingerprint: "x", now: 0), .duplicate)
        guard case let .send(id) = restarted.decideLocal(fingerprint: "y", attended: true, now: 50, wallMillis: 1) else { fatalError("应当发送") }
        expectTrue(id > old)
        for text in ["", "1766500000123-0000-", "176650000012-0000-aa", "1766500000123-000x-aa", "+766500000123-0000-aa"] { expectNil(SyncTimestamp(text), text) }
        expectTrue(SyncTimestamp("1766500000123-0000-aa")! < SyncTimestamp("1766500000123-0001-aa")!)
    }

    /// 用产品里的规则重跑设计阶段的模拟：停手 10 秒以后，任何场景都不能再有自动发送。
    private static func relayPolicyNeverLoops() async {
        let scenarios: [(name: String, minimumCorrect: Double, make: @Sendable (UInt64) -> RelaySimulation)] = [
            ("2 台，只有 PastePlus", 1, { RelaySimulation(seed: $0, devices: 2, carriers: []) }),
            ("5 台，只有 PastePlus", 1, { RelaySimulation(seed: $0, devices: 5, carriers: []) }),
            ("2 台 + 通用剪贴板", 0.9, { RelaySimulation(seed: $0, devices: 2, carriers: [.init(0, 1, 0.3...2, marked: true)]) }),
            ("2 台 + 远程桌面类工具", 0.7, { RelaySimulation(seed: $0, devices: 2, carriers: [.init(0, 1, 0.3...2.5, rewrite: .newlines)]) }),
            ("4 台 + 两个第三方工具", 0.65, { RelaySimulation(seed: $0, devices: 4, carriers: [.init(0, 1, 0.3...2.5, rewrite: .newlines), .init(1, 2, 0.2...1.5)]) }),
            ("2 台 + 每次都改写内容的工具", 0.5, { RelaySimulation(seed: $0, devices: 2, carriers: [.init(0, 1, 0.3...2.5, rewrite: .growing)]) }),
        ]
        let runs: UInt64 = 120
        await withTaskGroup(of: (Int, Int, Int).self) { group in
            for (index, scenario) in scenarios.enumerated() {
                group.addTask {
                    var (late, correct) = (0, 0)
                    for seed in 0..<runs {
                        var simulation = scenario.make(seed)
                        let result = simulation.run()
                        late = max(late, result.sendsAfterSettling)
                        correct += result.everyoneHasLastCopy ? 1 : 0
                    }
                    return (index, late, correct)
                }
            }
            for await (index, late, correct) in group {
                expectEqual(late, 0, "\(scenarios[index].name)：停手 10 秒后仍在自动发送")
                let rate = Double(correct) / Double(runs)
                expectTrue(rate >= scenarios[index].minimumCorrect, "\(scenarios[index].name)：正确率只有 \(rate)")
            }
        }
    }

    // MARK: - 小工具

    static func expectThrows<T>(_ expected: SyncError, _ body: () throws -> T, line: Int = #line) {
        do {
            _ = try body()
            fatalError("第 \(line) 行：应当报错 \(expected)")
        } catch let error as SyncError {
            guard error == expected else { fatalError("第 \(line) 行：应当报错 \(expected)，实际是 \(error)") }
        } catch {
            fatalError("第 \(line) 行：意外的错误 \(error)")
        }
    }

    static func testImage(width: Int, height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                pixels[offset] = UInt8(x & 255)
                pixels[offset + 1] = UInt8(y & 255)
                pixels[offset + 2] = UInt8((x ^ y) & 255)
            }
        }
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        return context.makeImage()!
    }

    static func encode(_ image: CGImage, _ type: UTType) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

/// 几台电脑加上若干个「别的剪贴板工具」的离散事件模拟。消息会延迟、重复、乱序到达。
struct RelaySimulation {
    struct Carrier {
        enum Rewrite { case none, newlines, growing }
        let a, b: Int
        let latency: ClosedRange<Double>
        let marked: Bool
        let rewrite: Rewrite
        var nextDelivery: [Int: Double] = [:]

        init(_ a: Int, _ b: Int, _ latency: ClosedRange<Double>, marked: Bool = false, rewrite: Rewrite = .none) {
            (self.a, self.b, self.latency, self.marked, self.rewrite) = (a, b, latency, marked, rewrite)
        }
    }

    private enum Writer: Equatable { case user, pastePlus, carrier(Int) }
    private enum Action {
        case poll(Int)
        case copy(Int, String)
        case receive(Int, SyncTimestamp, String)
        case carry(to: Int, String, by: Int)
    }
    private struct Device {
        var policy: SyncRelayPolicy
        var content = ""
        var marked = false
        var changeCount = 0
        var seenCount = 0
        var ownCount = -1
    }

    private var random: SeededGenerator
    private var devices: [Device]
    private var carriers: [Carrier]
    private var queue: [(time: Double, order: Int, action: Action)] = []
    private var order = 0
    private var now = 0.0
    private var places: [(time: Double, device: Int)] = []
    private var lastCopyAt = 0.0
    private var lastCopy = ""
    private var sendTimes: [Double] = []
    private let quietSeed: UInt64

    init(seed: UInt64, devices count: Int, carriers: [Carrier]) {
        random = SeededGenerator(seed)
        quietSeed = seed
        devices = (0..<count).map { Device(policy: SyncRelayPolicy(device: "d\($0)")) }
        self.carriers = carriers
    }

    private static func canonical(_ text: String) -> String { SyncFingerprint.canonicalText(text) }

    private mutating func schedule(_ time: Double, _ action: Action) {
        order += 1
        let entry = (time: time, order: order, action: action)
        let index = queue.firstIndex { (entry.time, entry.order) > ($0.time, $0.order) } ?? queue.endIndex
        queue.insert(entry, at: index)
    }

    /// 用户在复制前 0.4 秒坐到那台电脑前；之后大部分时间仍在动键盘鼠标，停手 8 秒后彻底离开。
    private func isAttended(_ device: Int) -> Bool {
        guard let place = places.last(where: { $0.time <= now }), place.device == device else { return false }
        if now - place.time < 2 { return true }
        if now > lastCopyAt + 8 { return false }
        var generator = SeededGenerator(UInt64(now / 2) &* 1009 &+ quietSeed)
        return Double.random(in: 0..<1, using: &generator) < 0.75
    }

    private mutating func write(_ content: String, to index: Int, by writer: Writer, marked: Bool = false) {
        devices[index].content = content
        devices[index].marked = marked
        devices[index].changeCount += 1
        for carrier in carriers.indices {
            let side = carriers[carrier]
            guard writer != .carrier(carrier), index == side.a || index == side.b else { continue }
            // 写入时声明了「只限本机」，通用剪贴板不会带走。
            if side.marked, writer == .pastePlus { continue }
            let target = index == side.a ? side.b : side.a
            let output = switch side.rewrite {
            case .none: content
            case .newlines: Self.canonical(content).replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
            case .growing: content + "·"
            }
            let time = max(now + Double.random(in: side.latency, using: &random), (side.nextDelivery[target] ?? 0) + 0.001)
            carriers[carrier].nextDelivery[target] = time
            schedule(time, .carry(to: target, output, by: carrier))
        }
    }

    mutating func run() -> (sendsAfterSettling: Int, everyoneHasLastCopy: Bool) {
        for index in devices.indices { schedule(Double.random(in: 0..<0.3, using: &random), .poll(index)) }
        var (time, history, user) = (1.0, [String](), Int.random(in: 0..<devices.count, using: &random))
        for copy in 0..<12 {
            time += Double.random(in: 0.6...5, using: &random)
            if Double.random(in: 0..<1, using: &random) < 0.4 { user = Int.random(in: 0..<devices.count, using: &random) }
            let repeats = !history.isEmpty && Double.random(in: 0..<1, using: &random) < 0.15
            let text = repeats ? history.suffix(3).randomElement(using: &random)! : "text-\(copy)\nline"
            history.append(text)
            places.append((time - 0.4, user))
            schedule(time, .copy(user, text))
        }
        (lastCopyAt, lastCopy) = (time, history.last!)
        while let next = queue.popLast(), next.time < lastCopyAt + 120, sendTimes.count < 5000 {
            now = next.time
            perform(next.action)
        }
        func plain(_ text: String) -> String { Self.canonical(text).replacingOccurrences(of: "·", with: "") }
        return (sendTimes.count { $0 > lastCopyAt + 10 }, devices.allSatisfy { plain($0.content) == lastCopy })
    }

    private mutating func perform(_ action: Action) {
        switch action {
        case let .copy(device, text): write(text, to: device, by: .user)
        case let .carry(target, text, carrier): write(text, to: target, by: .carrier(carrier), marked: carriers[carrier].marked)
        case let .poll(index):
            schedule(now + 0.3, .poll(index))
            let device = devices[index]
            guard device.changeCount != device.seenCount else { return }
            devices[index].seenCount = device.changeCount
            guard device.changeCount != device.ownCount else { return }
            let fingerprint = SyncFingerprint.text(device.content)
            guard case let .send(id) = devices[index].policy.decideLocal(
                fingerprint: fingerprint, attended: isAttended(index) && !device.marked, now: now, wallMillis: Int64(now * 1000)
            ) else { return }
            sendTimes.append(now)
            for target in devices.indices where target != index {
                schedule(now + Double.random(in: 0.005...0.08, using: &random), .receive(target, id, device.content))
                if Bool.random(using: &random) { schedule(now + Double.random(in: 0.05...0.6, using: &random), .receive(target, id, device.content)) }
            }
        case let .receive(index, id, text):
            let fingerprint = SyncFingerprint.text(text)
            guard devices[index].policy.decideRemote(id: id, fingerprint: fingerprint, now: now) == .write,
                  SyncFingerprint.text(devices[index].content) != fingerprint
            else { return }
            write(text, to: index, by: .pastePlus)
            devices[index].ownCount = devices[index].changeCount
        }
    }
}
