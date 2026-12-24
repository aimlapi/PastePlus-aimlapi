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
        relayPolicyRecognizesRewrittenContent()
        relayPolicyRemembersAcrossRestarts()
        fetchingAdaptsToTheLine()
        unfinishedContentIsKept()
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
        let touched = original.map { SyncFileItem(path: $0.path, size: $0.size, modifiedMillis: $0.modifiedMillis + 60_000, isDirectory: $0.isDirectory) }
        let resized = original.map { SyncFileItem(path: $0.path, size: $0.isDirectory ? 0 : 4, modifiedMillis: $0.modifiedMillis, isDirectory: $0.isDirectory) }
        expectFalse(SyncFingerprint.files(original) == SyncFingerprint.files(touched))
        expectEqual(SyncFingerprint.family(of: SyncFingerprint.files(original)), SyncFingerprint.family(of: SyncFingerprint.files(touched)))
        expectFalse(SyncFingerprint.family(of: SyncFingerprint.files(original)) == SyncFingerprint.family(of: SyncFingerprint.files(resized)))
        expectNil(SyncFingerprint.family(of: SyncFingerprint.text("a.b")))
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
        // 说得准才写明是局域网还是 Tailscale。
        let tailscale = home + [
            SyncAddress.Interface(host: "100.101.1.2", mask: [255, 255, 255, 255]), SyncAddress.Interface(host: "fd7a:115c:a1e0::2", mask: []),
        ]
        for host in ["192.168.1.9", "fe80::1%en0", "2408:8000:1:2:abcd::1"] { expectEqual(SyncAddress.route(to: host, interfaces: home), .lan, host) }
        for host in ["192.168.7.9", "10.8.0.2", "100.101.102.103", ""] { expectEqual(SyncAddress.route(to: host, interfaces: home), .other, host) }
        for host in ["100.101.102.103", "fd7a:115c:a1e0::9"] { expectEqual(SyncAddress.route(to: host, interfaces: tailscale), .tailscale, host) }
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
        expectEqual(policy.decideLocal(fingerprint: "x", presence: .acting, now: 1, wallMillis: 2000), .skip(.unchanged))
        // 大内容要传很久，从真正到了剪贴板上才开始计时。
        policy.didArrive("x", now: 11)
        policy.didArrive("别的内容", now: 11)
        expectEqual(policy.decideLocal(fingerprint: "x", presence: .acting, now: 20, wallMillis: 2500), .skip(.unchanged))
        // 规则 2 的例外：过了 10 秒，用户在这台电脑上又复制了一次。
        expectTrue(sends(policy.decideLocal(fingerprint: "x", presence: .present, now: 22, wallMillis: 3000)))
        expectEqual(policy.decideLocal(fingerprint: "x", presence: .away, now: 30, wallMillis: 4000), .skip(.unchanged))
        // 规则 3：刚见过的旧内容被别的工具搬了回来。用户明确又复制一次的，照发。
        expectTrue(sends(policy.decideLocal(fingerprint: "y", presence: .acting, now: 31, wallMillis: 5000)))
        expectTrue(sends(policy.decideLocal(fingerprint: "z", presence: .acting, now: 33, wallMillis: 5100)))
        for presence in [SyncPresence.away, .present] {
            expectEqual(policy.decideLocal(fingerprint: "y", presence: presence, now: 34, wallMillis: 5200), .skip(.carriedByAnotherTool))
        }
        expectTrue(sends(policy.decideLocal(fingerprint: "y", presence: .acting, now: 35, wallMillis: 5300)))
        // 没见过的内容，哪怕过了几秒才出现在剪贴板上，也是用户复制的。
        expectTrue(sends(policy.decideLocal(fingerprint: "slow", presence: .away, now: 38, wallMillis: 5400)))
        // 规则 5：对方的时钟快了 1 小时，本机之后的复制仍然更新。
        let fast = id(7000 + 3_600_000)
        expectEqual(policy.decideRemote(id: fast, fingerprint: "future", now: 60), .write)
        guard case let .send(next) = policy.decideLocal(fingerprint: "mine", presence: .acting, now: 61, wallMillis: 8000) else { fatalError("应当发送") }
        expectTrue(next > fast)
        expectTrue(policy.isCurrent(next))
        expectFalse(policy.isNews(fast))
        // 规则 7：几台设备先后宣布同一份内容，算最早的那台复制的，几个编号都是当前内容。
        guard case let .send(own) = policy.decideLocal(fingerprint: "same", presence: .acting, now: 62, wallMillis: 9000) else { fatalError("应当发送") }
        let (earlier, later) = (id(own.millis - 1), id(own.millis + 1))
        expectEqual(policy.decideRemote(id: later, fingerprint: "same", now: 63), .again)
        expectEqual(policy.decideRemote(id: earlier, fingerprint: "same", now: 64), .original)
        for event in [earlier, own, later] { expectTrue(policy.isCurrent(event)) }
        expectEqual(policy.decideRemote(id: id(own.millis - 2), fingerprint: "更早的另一份", now: 65), .historyOnly)
        expectEqual(policy.decideRemote(id: id(own.millis + 2), fingerprint: "更新的另一份", now: 66), .write)
        for event in [earlier, own, later] { expectFalse(policy.isCurrent(event)) }
        // 规则 6：一分钟内超过 40 次就暂停一分钟。
        var results: [SyncRelayPolicy.LocalDecision] = []
        for index in 0..<45 { results.append(policy.decideLocal(fingerprint: "b\(index)", presence: .acting, now: 200 + Double(index), wallMillis: 9_000_000)) }
        expectEqual(results.prefix(40).filter(sends).count, 40)
        expectEqual(results[40], .skip(.startedPause))
        expectEqual(results[41], .skip(.paused))
        expectTrue(sends(policy.decideLocal(fingerprint: "after", presence: .acting, now: 301, wallMillis: 9_100_000)))
    }

    private static func relayPolicyRecognizesRewrittenContent() {
        func sends(_ decision: SyncRelayPolicy.LocalDecision) -> Bool { if case .send = decision { true } else { false } }
        func file(_ name: String, _ size: Int64, _ time: Int64) -> String {
            SyncFingerprint.files([SyncFileItem(path: name, size: size, modifiedMillis: time * 1000)])
        }
        // 虚拟机把同一批文件搬了回来，修改时间变了。
        var policy = SyncRelayPolicy(device: "aa")
        expectTrue(sends(policy.decideLocal(fingerprint: file("a.zip", 9, 1), presence: .acting, now: 0, wallMillis: 0)))
        expectEqual(policy.decideLocal(fingerprint: file("a.zip", 9, 2), presence: .acting, now: 2, wallMillis: 0), .skip(.unchanged))
        expectEqual(policy.decideLocal(fingerprint: file("a.zip", 9, 3), presence: .present, now: 60, wallMillis: 0), .skip(.unchanged))
        expectTrue(sends(policy.decideLocal(fingerprint: file("b.zip", 9, 1), presence: .acting, now: 70, wallMillis: 0)))
        expectEqual(policy.decideLocal(fingerprint: file("a.zip", 9, 4), presence: .away, now: 300, wallMillis: 0), .skip(.carriedByAnotherTool))
        // 改过内容、大小没变的文件，用户又复制了一次。
        expectTrue(sends(policy.decideLocal(fingerprint: file("b.zip", 9, 5), presence: .acting, now: 90, wallMillis: 0)))
        // 图片重新编码后像素有出入，尺寸不变。
        expectTrue(sends(policy.decideLocal(fingerprint: "i8x8.aa", presence: .acting, now: 400, wallMillis: 0)))
        expectEqual(policy.decideLocal(fingerprint: "i8x8.bb", presence: .away, now: 402, wallMillis: 0), .skip(.carriedByAnotherTool))
        expectTrue(sends(policy.decideLocal(fingerprint: "i8x8.bb", presence: .acting, now: 403, wallMillis: 0)))
        expectTrue(sends(policy.decideLocal(fingerprint: "i8x9.bb", presence: .away, now: 404, wallMillis: 0)))

        // 规则 4：看不出有人在复制时，30 秒最多 5 次，10 分钟最多 10 次。
        policy = SyncRelayPolicy(device: "aa")
        let quick = (0..<7).map { sends(policy.decideLocal(fingerprint: "q\($0)", presence: .present, now: Double($0), wallMillis: 0)) }
        expectEqual(quick, [true, true, true, true, true, false, false])
        let steady = (0..<8).map { sends(policy.decideLocal(fingerprint: "s\($0)", presence: .present, now: 100 + 40 * Double($0), wallMillis: 0)) }
        expectEqual(steady, [true, true, true, true, true, false, false, false])
        expectTrue(sends(policy.decideLocal(fingerprint: "acting", presence: .acting, now: 381, wallMillis: 0)))
        // 没人操作时每连续 8 次停一次，再慢的循环也会断。
        policy = SyncRelayPolicy(device: "aa")
        let nobody = (0..<18).map { sends(policy.decideLocal(fingerprint: "n\($0)", presence: .away, now: 100 * Double($0), wallMillis: 0)) }
        expectEqual(nobody.indices.filter { !nobody[$0] }, [8, 17])
    }

    private static func relayPolicyRemembersAcrossRestarts() {
        var policy = SyncRelayPolicy(device: "aa")
        let old = SyncTimestamp(millis: 9_000_000, counter: 3, device: "bb")
        _ = policy.decideRemote(id: old, fingerprint: "x", now: 0)
        var restarted = SyncRelayPolicy(device: "aa", latest: policy.latest, seen: policy.remembered)
        expectEqual(restarted.decideRemote(id: old, fingerprint: "x", now: 0), .duplicate)
        guard case let .send(id) = restarted.decideLocal(fingerprint: "y", presence: .acting, now: 50, wallMillis: 1) else { fatalError("应当发送") }
        expectTrue(id > old)
        for text in ["", "1766500000123-0000-", "176650000012-0000-aa", "1766500000123-000x-aa", "+766500000123-0000-aa"] { expectNil(SyncTimestamp(text), text) }
        expectTrue(SyncTimestamp("1766500000123-0000-aa")! < SyncTimestamp("1766500000123-0001-aa")!)
    }

    private static func fetchingAdaptsToTheLine() {
        var queue = SyncFetchQueue()
        func fetch(_ count: Int, taking seconds: TimeInterval) {
            for index in 0..<count {
                queue.ask("a", index, at: 0)
                queue.arrived("a", index, at: seconds)
            }
        }
        expectEqual(queue.window, 1)
        fetch(20, taking: 0.1)
        expectEqual(queue.window, 16)
        // 不快不慢，保持原样。
        fetch(5, taking: 3)
        expectEqual(queue.window, 16)
        fetch(20, taking: 100)
        expectEqual(queue.window, 1)

        // 一秒 10 KB，共 1 MB。
        var pace = SyncTransferPace()
        func note(_ seconds: Range<Int>, from bytes: Int64 = 0) {
            for second in seconds { pace.note(bytes + Int64(second - seconds.lowerBound) * 10_000, at: TimeInterval(second)) }
        }
        note(0..<3)
        expectNil(pace.bytesPerSecond(at: 2), "刚开始，说不准")
        note(3..<51, from: 30_000)
        expectEqual(pace.bytesPerSecond(at: 50), 10_000)
        // 一直没有数据进来，速度要跟着降。
        expectEqual(pace.bytesPerSecond(at: 100), 5000)
        // 断开很久以后接着传，不能把中间等的时间也算进去。
        note(3000..<3011, from: 500_000)
        expectEqual(pace.bytesPerSecond(at: 3010), 10_000)
    }

    /// 来源那边要留着还没被取走的内容，又不能一直占着内存。
    private static func unfinishedContentIsKept() {
        var store = SyncOutgoingStore()
        var number: Int64 = 0
        /// `megabytes` 是 nil 时是一段随消息发出去的文字；`isFile` 时只记路径。
        func add(_ name: String, _ megabytes: Int64?, isFile: Bool = false, at now: TimeInterval = 0) -> SyncBlobReference? {
            number += 1
            let blob = megabytes.map { SyncBlobReference(size: $0 << 20) }
            let source = isFile ? SyncBlobSource.files(try! SyncFileManifest(urls: [])) : .data(Data())
            store.add(.init(
                event: SyncClipEvent(id: SyncTimestamp(millis: number, counter: 0, device: "aa"), fingerprint: name, representations: [], source: .init(app: nil)),
                body: Data(), sentAt: now, blobs: blob.map { [($0, source)] } ?? [], takers: ["bb", "cc"]
            ))
            return blob
        }
        var names: [String] { store.entries.map(\.event.fingerprint) }

        // 视频还没传完，用户又复制了很多小内容和几张截图。
        let movie = add("视频", 900, isFile: true)!
        let picture = add("截图", 30)!
        for index in 0..<20 { _ = add("文字 \(index)", nil) }
        expectEqual(names, ["视频", "截图"] + (12..<20).map { "文字 \($0)" })
        // 大图占内存，一共只留 64 MB，但最后一份总是留着。
        _ = add("第二张", 30)
        _ = add("第三张", 30)
        expectEqual(names.filter { !$0.hasPrefix("文字") }, ["视频", "第二张", "第三张"])
        _ = add("很大的图", 200)
        expectEqual(names.filter { !$0.hasPrefix("文字") }, ["视频", "很大的图"])
        expectNil(store.served(picture, 0, to: "bb", now: 1), "已经放掉的")
        for index in 0..<40 { _ = add("文件 \(index)", 1, isFile: true) }
        expectEqual(names.count { $0.hasPrefix("文件") }, 32)
        expectFalse(names.contains("视频"))
        expectNil(store.served(movie, 0, to: "bb", now: 1))

        // 都取完的一分钟后放掉，还有设备没取完的继续留着。
        store = SyncOutgoingStore()
        let (first, second) = (add("取完了", 1)!, add("还在取", 1)!)
        _ = add("最后一份", nil)
        for device in ["bb", "cc"] {
            for index in 0..<first.chunkCount {
                expectEqual(store.served(first, index, to: device, now: 100), index + 1 == first.chunkCount ? "取完了" : nil)
            }
        }
        store.expire(now: 159)
        expectEqual(names, ["取完了", "还在取", "最后一份"])
        store.expire(now: 161)
        expectEqual(names, ["还在取", "最后一份"])
        // 慢慢地取，每一块都隔了很久，也不能中途放掉。
        for index in 0..<second.chunkCount {
            expectEqual(names.first, "还在取")
            _ = store.served(second, index, to: "bb", now: 500 * Double(index + 1))
            store.expire(now: 500 * Double(index + 1) + 499)
        }
        store.expire(now: 5000)
        expectEqual(names, ["最后一份"])
    }

    /// 用产品里的规则重跑设计阶段的模拟：几台电脑、几种别的剪贴板工具，人复制完之后离开、继续打字或继续点鼠标。
    private static func relayPolicyNeverLoops() async {
        typealias Carrier = RelaySimulation.Carrier
        struct Scenario: Sendable {
            let name: String
            var devices = 2
            var copiesFiles = false
            let carriers: [Carrier]
            /// 所有电脑最后都停在用户最后复制的内容上。样本少，及格线比大样本的结果低一截。
            let minimumCorrect: Double
            /// 停手 10 秒以后还会自动发几次，分别对应离开、打字、点鼠标。
            var late = [0, 0, 0]
            /// 用户复制的内容没有发给其他设备。
            var maximumMissed = 0.03
        }
        let scenarios = [
            Scenario(name: "只有 PastePlus", carriers: [], minimumCorrect: 0.95),
            Scenario(name: "5 台，只有 PastePlus", devices: 5, carriers: [], minimumCorrect: 0.95),
            Scenario(name: "通用剪贴板", carriers: [Carrier(0, 1, 0.3...2, marked: true)], minimumCorrect: 0.9),
            Scenario(name: "远程桌面类工具", carriers: [Carrier(0, 1, 0.3...2.5, rewrite: .newlines)], minimumCorrect: 0.8),
            Scenario(
                name: "4 台 + 两个工具", devices: 4,
                carriers: [Carrier(0, 1, 0.3...2.5, rewrite: .newlines), Carrier(1, 2, 0.2...1.5)], minimumCorrect: 0.7, late: [0, 8, 8]
            ),
            Scenario(name: "虚拟机搬文件", copiesFiles: true, carriers: [Carrier(0, 1, 0.3...2.5, rewrite: .touched)], minimumCorrect: 0.8),
            Scenario(name: "慢吞吞地搬文件", copiesFiles: true, carriers: [Carrier(0, 1, 12...25, rewrite: .touched)], minimumCorrect: 0.1, late: [4, 12, 40]),
            Scenario(name: "每次都改写", carriers: [Carrier(0, 1, 0.3...2.5, rewrite: .growing)], minimumCorrect: 0.65, late: [6, 12, 60], maximumMissed: 0.15),
            Scenario(name: "很慢，每次都改写", carriers: [Carrier(0, 1, 70...120, rewrite: .growing)], minimumCorrect: 0, late: [40, 100, 120]),
        ]
        let runs: UInt64 = 60
        await withTaskGroup(of: String?.self) { group in
            for scenario in scenarios {
                for (index, after) in RelaySimulation.Afterwards.allCases.enumerated() {
                    group.addTask {
                        var (late, lastHalf, correct, missed, copies) = (0, 0, 0, 0, 0)
                        for seed in 0..<runs {
                            var simulation = RelaySimulation(
                                seed: seed, devices: scenario.devices, carriers: scenario.carriers, copiesFiles: scenario.copiesFiles, afterwards: after
                            )
                            let result = simulation.run()
                            late = max(late, result.sendsAfterSettling)
                            lastHalf += result.sendsInLastHalfHour
                            correct += result.everyoneHasLastCopy ? 1 : 0
                            missed += result.missed
                            copies += result.copies
                        }
                        let (rate, missedRate) = (Double(correct) / Double(runs), Double(missed) / Double(copies))
                        // 不管什么工具，没人操作时最终都要停下来。
                        let isFine = late <= scenario.late[index] && (after != .leaves || lastHalf == 0)
                            && rate >= scenario.minimumCorrect && missedRate <= scenario.maximumMissed
                        return isFine ? nil : "\(scenario.name)·\(after)：10 秒后又发 \(late) 次，后半小时 \(lastHalf) 次，正确 \(rate)，漏发 \(missedRate)"
                    }
                }
            }
            for await problem in group { expectNil(problem, problem ?? "") }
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
        image(width: width, height: height) { x, y in [UInt8(x & 255), UInt8(y & 255), UInt8((x ^ y) & 255)] }
    }

    /// 每次都不同，也压不动：编码以后的大小差不多就是像素数的三倍。
    static func noiseImage(width: Int, height: Int) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        arc4random_buf(&pixels, pixels.count)
        return image(width: width, height: height, pixels: &pixels)
    }

    private static func image(width: Int, height: Int, color: (Int, Int) -> [UInt8]) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width { pixels.replaceSubrange((y * width + x) * 4..<(y * width + x) * 4 + 3, with: color(x, y)) }
        }
        return image(width: width, height: height, pixels: &pixels)
    }

    private static func image(width: Int, height: Int, pixels: inout [UInt8]) -> CGImage {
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

/// 几台电脑加上若干个「别的剪贴板工具」的离散事件模拟，一次模拟一小时。消息会延迟、重复、乱序到达。
struct RelaySimulation {
    /// 最后一次复制之后，用户在那台电脑上做什么。
    enum Afterwards: CaseIterable { case leaves, keepsTyping, keepsClicking }

    struct Carrier {
        /// `touched`：文件只换了修改时间。`growing`：每次都改得认不出来。
        enum Rewrite { case none, newlines, touched, growing }
        let a, b: Int
        let latency: ClosedRange<Double>
        let marked: Bool
        let rewrite: Rewrite
        var nextDelivery: [Int: Double] = [:]

        init(_ a: Int, _ b: Int, _ latency: ClosedRange<Double>, marked: Bool = false, rewrite: Rewrite = .none) {
            (self.a, self.b, self.latency, self.marked, self.rewrite) = (a, b, latency, marked, rewrite)
        }
    }

    struct Result {
        let sendsAfterSettling, sendsInLastHalfHour, missed, copies: Int
        let everyoneHasLastCopy: Bool
    }

    /// 文字用 `text`；文件用 `text` 当名字，`touched` 是修改时间。
    private struct Content: Equatable {
        var text: String
        var touched: Int64?

        var fingerprint: String {
            touched.map { SyncFingerprint.files([SyncFileItem(path: text, size: 3, modifiedMillis: $0 * 1000)]) } ?? SyncFingerprint.text(text)
        }

        /// 去掉工具改写的痕迹，看它最初是哪一次复制。
        var origin: String { SyncFingerprint.canonicalText(text).replacingOccurrences(of: "·", with: "") }
    }

    private enum Writer: Equatable { case user, pastePlus, carrier(Int) }
    private enum Action {
        case poll(Int)
        case copy(Int, Content)
        case receive(Int, SyncTimestamp, Content)
        case carry(to: Int, Content, by: Int)
    }
    private struct Device {
        var policy: SyncRelayPolicy
        var content = Content(text: "")
        var marked = false
        var changeCount = 0
        var seenCount = 0
        var ownCount = -1
    }

    private var random: SeededGenerator
    private var devices: [Device]
    private var carriers: [Carrier]
    private let copiesFiles: Bool
    private let afterwards: Afterwards
    private let seed: UInt64
    private var queue: [(time: Double, order: Int, action: Action)] = []
    private var order = 0
    private var now = 0.0
    /// 用户每次动手复制的时刻、在哪台电脑、是不是只按了普通键（Vim 之类）。
    private var gestures: [(time: Double, device: Int, isPlainKey: Bool)] = []
    private var lastCopyAt = 0.0
    private var sendTimes: [Double] = []
    private var sent: [String: Double] = [:]

    init(seed: UInt64, devices count: Int, carriers: [Carrier], copiesFiles: Bool = false, afterwards: Afterwards = .leaves) {
        random = SeededGenerator(seed)
        devices = (0..<count).map { Device(policy: SyncRelayPolicy(device: "d\($0)")) }
        (self.seed, self.carriers, self.copiesFiles, self.afterwards) = (seed, carriers, copiesFiles, afterwards)
    }

    private mutating func chance(_ probability: Double) -> Bool { Double.random(in: 0..<1, using: &random) < probability }

    private mutating func schedule(after delay: Double, _ action: Action) {
        order += 1
        let entry = (time: now + delay, order: order, action: action)
        let index = queue.firstIndex { (entry.time, entry.order) > ($0.time, $0.order) } ?? queue.endIndex
        queue.insert(entry, at: index)
    }

    private func presence(on device: Int) -> SyncPresence {
        guard let gesture = gestures.last(where: { $0.time <= now }), gesture.device == device else { return .away }
        let elapsed = now - gesture.time
        if elapsed < (gesture.isPlainKey ? 0.7 : 2) { return gesture.isPlainKey ? .present : .acting }
        // 复制还没出结果，人在等着。
        if now < lastCopyAt, elapsed < 5 { return .away }
        if afterwards == .leaves, now > lastCopyAt + 8 { return .away }
        var generator = SeededGenerator(UInt64(now / 2) &* 1009 &+ seed)
        let dice = Double.random(in: 0..<1, using: &generator)
        let (acting, present) = afterwards == .keepsClicking ? (0.6, 0.75) : (0.15, 0.85)
        return dice < acting ? .acting : dice < present ? .present : .away
    }

    private mutating func write(_ content: Content, to index: Int, by writer: Writer, marked: Bool = false) {
        (devices[index].content, devices[index].marked) = (content, marked)
        devices[index].changeCount += 1
        schedule(after: Double.random(in: 0..<0.3, using: &random), .poll(index))
        for carrier in carriers.indices {
            let side = carriers[carrier]
            guard writer != .carrier(carrier), index == side.a || index == side.b else { continue }
            // 写入时声明了「只限本机」，通用剪贴板不会带走。
            if side.marked, writer == .pastePlus { continue }
            let target = index == side.a ? side.b : side.a
            let time = max(now + Double.random(in: side.latency, using: &random), (side.nextDelivery[target] ?? 0) + 0.001)
            var output = content
            switch side.rewrite {
            case .none: break
            case .newlines: output.text = SyncFingerprint.canonicalText(content.text).replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
            case .touched: output.touched = Int64(time)
            case .growing: output.text += "·"
            }
            carriers[carrier].nextDelivery[target] = time
            schedule(after: time - now, .carry(to: target, output, by: carrier))
        }
    }

    mutating func run() -> Result {
        var (time, copies, user) = (1.0, [(time: Double, content: Content)](), Int.random(in: 0..<devices.count, using: &random))
        for index in 0..<12 {
            time += Double.random(in: 0.6...5, using: &random)
            if chance(0.4) { user = Int.random(in: 0..<devices.count, using: &random) }
            let repeats = !copies.isEmpty && chance(0.15)
            let content = repeats ? copies.suffix(3).randomElement(using: &random)!.content
                : copiesFiles ? Content(text: "file-\(index)", touched: 1) : Content(text: "text-\(index)\nline")
            let isPlainKey = chance(0.12)
            gestures.append((time - (isPlainKey ? 0.1 : 0.3), user, isPlainKey))
            // 复制大图、大表格要过几秒才出现在剪贴板上。
            if chance(0.12) { time += Double.random(in: 1.8...4, using: &random) }
            copies.append((time, content))
            schedule(after: time, .copy(user, content))
        }
        lastCopyAt = time
        while let next = queue.popLast(), next.time < lastCopyAt + 3600, sendTimes.count < 5000 {
            now = next.time
            perform(next.action)
        }
        let settled = copies.indices.filter { ($0 + 1 < copies.count ? copies[$0 + 1].time : .infinity) - copies[$0].time > 1.5 }
        return Result(
            sendsAfterSettling: sendTimes.count { $0 > lastCopyAt + 10 },
            sendsInLastHalfHour: sendTimes.count { $0 > lastCopyAt + 1800 },
            missed: settled.count { index in (sent[copies[index].content.origin] ?? -1) < copies[index].time - 10 },
            copies: settled.count,
            everyoneHasLastCopy: devices.allSatisfy { $0.content.origin == copies.last!.content.origin }
        )
    }

    private mutating func perform(_ action: Action) {
        switch action {
        case let .copy(device, content): write(content, to: device, by: .user)
        case let .carry(target, content, carrier): write(content, to: target, by: .carrier(carrier), marked: carriers[carrier].marked)
        case let .poll(index):
            let device = devices[index]
            guard device.changeCount != device.seenCount else { return }
            devices[index].seenCount = device.changeCount
            guard device.changeCount != device.ownCount else { return }
            guard case let .send(id) = devices[index].policy.decideLocal(
                fingerprint: device.content.fingerprint, presence: device.marked ? .away : presence(on: index),
                now: now, wallMillis: Int64(now * 1000)
            ) else { return }
            sendTimes.append(now)
            sent[device.content.origin] = now
            for target in devices.indices where target != index {
                schedule(after: Double.random(in: 0.005...0.08, using: &random), .receive(target, id, device.content))
                if chance(0.5) { schedule(after: Double.random(in: 0.05...0.6, using: &random), .receive(target, id, device.content)) }
            }
        case let .receive(index, id, content):
            guard devices[index].policy.decideRemote(id: id, fingerprint: content.fingerprint, now: now) == .write,
                  devices[index].content.fingerprint != content.fingerprint
            else { return }
            write(content, to: index, by: .pastePlus)
            devices[index].ownCount = devices[index].changeCount
        }
    }
}
