import CryptoKit
import Foundation
import Network
import os
import PastePlusSync

/// 几台「设备」真实对连：配对、互传、断线、换钥匙。
enum SyncEngineTests {
    /// 只跑其中一组：`--sync "large content"`。
    static func runAll() async throws {
        let wanted = CommandLine.arguments.firstIndex(of: "--sync").map { CommandLine.arguments[($0 + 1)...] } ?? []
        // 每一组都用自己的设备和端口，互不影响，所以可以同时跑。
        try await withThrowingTaskGroup(of: (String, TimeInterval).self) { group in
            for (name, test) in tests where wanted.isEmpty || wanted.contains(name) {
                group.addTask {
                    let start = SyncClock.now
                    try await SyncTestLog.$current.withValue(SyncTestLog()) { try await test() }
                    return (name, SyncClock.now - start)
                }
            }
            var slowest = ("", 0.0)
            for try await result in group where result.1 > slowest.1 { slowest = result }
            print("Sync engine checks passed (slowest: \(slowest.0), \(String(format: "%.1f", slowest.1)) s)")
        }
    }

    private static let tests: [(String, @Sendable () async throws -> Void)] = [
        ("pairing", pairingShowsTheSameDigitsAndConnects),
        ("rejected pairing", rejectedPairingSharesNothing),
        ("cheating joiner", cheatingJoinerIsCutOff),
        ("strangers", strangersGetNothing),
        ("recovery code", recoveryCodeJoinsEveryDevice),
        ("indirect devices", changesReachIndirectDevices),
        ("colors", devicesAgreeOnColors),
        ("states", connectionStatesAreAccurate),
        ("forged copies", forgedCopiesAreIgnored),
        ("broken messages", brokenMessagesAreHarmless),
        ("content", everyKindOfContentArrivesIntact),
        ("files", foldersArriveIntact),
        ("received files", oldReceivedFilesAreCleaned),
        ("large content", largeContentWaitsForTheUser),
        ("interrupted transfer", interruptedTransferContinues),
        ("lost connection", transferSurvivesLosingItsConnection),
        ("changed source", changedSourceIsReported),
        ("newer copy", newerCopyDoesNotStopTheTransfer),
        ("newest first", newestContentIsFetchedFirst),
        ("abandoned transfer", abandonedTransferIsReported),
        ("progress", progressMovesWithinOneBlock),
        ("copied back", copiesDoNotComeBack),
        ("other tools", otherToolsDoNotChangeTheOrigin),
        ("catch up", missedCopyArrivesAfterReconnecting),
        ("late joiner", newDeviceGetsOnlyNewCopies),
        ("half-open connection", silentConnectionIsReplaced),
        ("quiet connection", quietConnectionIsReplacedBeforeGivingUp),
        ("slow line", slowLineIsNotMistakenForALostOne),
        ("busy line", busyLineIsNotMistakenForALostOne),
        ("simultaneous dialing", simultaneousDialingKeepsOneConnection),
        ("occupied port", occupiedPortIsReplaced),
        ("removal", removedDeviceLosesAccess),
        ("removal while offline", offlineDevicesLearnAboutRemoval),
        ("concurrent removal", concurrentRemovalsConverge),
        ("retired keys", retiredKeysAreLimited),
        ("leaving", leavingForgetsEverything),
        ("cloned identity", clonedIdentityIsReplaced),
        ("unsaved keys", keysThatCannotBeSavedAreRetried),
        ("switches", sendingAndReceivingCanBeTurnedOff),
        ("busy", busyDevicesConverge),
        ("delivery", deliveryReachesOnlyTheChosenDevice),
        ("large delivery", largeDeliveryReportsProgress),
        ("interrupted delivery", interruptedDeliveryContinues),
        ("cancelled delivery", deliveryCanBeCancelledOnBothSides),
        ("refused delivery", deliveryNeedsAWillingDevice),
        ("merged delivery", deliveryJoinsTheRunningTransfer),
    ]

    // MARK: - 指定发给一台设备

    private static func phases(_ device: SyncTestDevice, _ token: UUID) -> [SyncDeliveryStatus.Phase] {
        device.now.deliveries.filter { $0.id == token }.map(\.phase)
    }

    private static func expectDelivered(_ token: UUID, from device: SyncTestDevice, line: Int = #line) async {
        await device.expect("对方收全", line: line) { $0.deliveries.last { $0.id == token }?.phase == .delivered }
    }

    /// 只有选中的那台收到，并且放进它的剪贴板；自己和别的设备都不受影响。
    private static func deliveryReachesOnlyTheChosenDevice() async throws {
        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b, c) = (devices[0], devices[1], devices[2])
        let shared = try await a.copy("大家都有的")
        for other in [b, c] { await other.expect("先同步一份") { $0.clipboard == shared } }
        // 就算关着「发送」，用户自己指定的照样发。
        a.engine.update(preferences: .init(sends: false))
        let old = SyncClipContent(kind: .text, text: "以前复制的一段话")
        let token = try a.deliver(old, to: b)
        await expectDelivered(token, from: a)
        await b.expect("收到") { text($0.received.last) == old.text && $0.received.last?.isDirect == true }
        await b.expect("放进剪贴板") { $0.clipboard == SyncFingerprint.text(old.text!) }
        expectEqual(b.now.received.last?.origin.application, "测试应用")
        expectEqual(a.now.clipboard, shared, "自己的剪贴板不变")
        a.engine.update(preferences: .init())

        // 别的工具把它从乙搬回甲：不能当成新的复制再发给所有人。
        let carried = try await a.capture(old, presence: .away, after: 5)
        expectEqual(carried.publication.isSent, false)
        // 之后不管谁复制，三台又都一样。
        let next = try await c.copy("新的一份")
        for other in [a, b] { await other.expect("跟上新的复制") { $0.clipboard == next } }
        expectEqual(c.now.received.map { text($0) }, ["大家都有的"], "没有选中的设备什么也收不到")

        // 一次发好几份，按顺序到。
        let several = (1...5).map { "第 \($0) 份" }
        let tokens = try several.map { try a.deliver(SyncClipContent(kind: .text, text: $0), to: b) }
        for token in tokens { await expectDelivered(token, from: a) }
        await b.expect("五份都到") { $0.received.suffix(5).map { text($0) } == several }
        await b.expect("剪贴板上是最后一份") { $0.clipboard == SyncFingerprint.text(several.last!) }
    }

    /// 超过自动接收上限也直接传，不再问；之前正在问的收起来。两边的进度一致。
    private static func largeDeliveryReportsProgress() async throws {
        let devices = try await space("甲", "乙") { $0.preferences.automaticLimit = 1 << 20 }
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        let file = source.appendingPathComponent("大文件.bin")
        let content = try write(40 << 20, to: file)
        let clip = SyncClipContent(kind: .files, files: [file])
        try await a.copy(clip)
        await b.expect("先问要不要接收") { $0.offers.count == 1 }
        let token = try a.deliver(clip, to: b)
        await expectDelivered(token, from: a)
        await b.expect("不用再问了") { $0.withdrawn == [$0.offers[0].id] }
        await b.expect("收到文件") { $0.received.last?.content.files.count == 1 }
        expectEqual(try Data(contentsOf: b.now.received.last!.content.files[0]), content)
        let reports = a.now.deliveries.filter { $0.id == token }
        expectEqual(reports.map(\.completed), reports.map(\.completed).sorted(), "进度不能往回走")
        expectEqual(reports.last?.completed, Int64(content.count))
        expectTrue(b.now.transfers.allSatisfy(\.isDirect))
    }

    /// 传到一半断线：两边都说在等，连回来以后接着传，不从头来。
    private static func interruptedDeliveryContinues() async throws {
        let (a, b) = (try SyncTestDevice("甲") { $0.sharesAddresses = false }, try SyncTestDevice("乙") { $0.sharesAddresses = false })
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        cable.slowDown(to: 4 << 20)
        let file = source.appendingPathComponent("影片.bin")
        let content = try write(12 << 20, to: file)
        let token = try a.deliver(SyncClipContent(kind: .files, files: [file]), to: b)
        await a.expect("看到进度") { $0.deliveries.last.map { $0.completed > 1 << 20 } ?? false }
        cable.cut()
        await a.expect("等对方回来") { $0.deliveries.last?.phase == .waiting }
        let before = a.now.deliveries.last!.completed
        cable.restore()
        await a.expect("接着传") { $0.deliveries.last.map { $0.phase == .running && $0.completed >= before } ?? false }
        await expectDelivered(token, from: a)
        await b.expect("收到文件") { $0.received.count == 1 }
        expectEqual(try Data(contentsOf: b.now.received[0].content.files[0]), content)
        expectTrue(cable.carried < content.count * 3 / 2, "不能从头再传一遍")
    }

    /// 哪一边取消，另一边都马上知道；断线时取消的，连上以后也不会再传。
    private static func deliveryCanBeCancelledOnBothSides() async throws {
        let (a, b) = (try SyncTestDevice("甲") { $0.sharesAddresses = false }, try SyncTestDevice("乙") { $0.sharesAddresses = false })
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        cable.slowDown(to: 2 << 20)
        func start(_ name: String) async throws -> UUID {
            let file = source.appendingPathComponent(name)
            _ = try write(30 << 20, to: file)
            let before = b.now.transfers.count
            let token = try a.deliver(SyncClipContent(kind: .files, files: [file]), to: b)
            await b.expect("开始收") { $0.transfers.count > before && $0.transfers.last.map { $0.phase == .running && $0.completed > 0 } ?? false }
            return token
        }
        var token = try await start("发的人取消.bin")
        a.engine.cancelDelivery(token)
        await a.expect("取消了") { $0.deliveries.last?.phase == .cancelled }
        await b.expect("对方也停下") { $0.transfers.last?.phase == .cancelled }

        token = try await start("收的人取消.bin")
        b.engine.cancelTransfer(b.now.transfers.last!.id)
        await a.expect("得知对方不要") { $0.deliveries.last.map { $0.id == token && $0.phase == .cancelledByPeer } ?? false }

        token = try await start("断线时取消.bin")
        cable.cut()
        await a.expect("断开了") { $0.deliveries.last?.phase == .waiting }
        await b.expect("断开了") { $0.transfers.last?.phase == .waiting }
        a.engine.cancelDelivery(token)
        await a.expect("取消了") { $0.deliveries.last?.phase == .cancelled }
        cable.restore()
        await b.expect("连上后得知取消") { $0.transfers.last?.phase == .cancelled }
        expectTrue(b.now.received.isEmpty)
    }

    /// 关了接收的设备一眼看得出来，硬发也会被婉拒；不在线的马上报告。
    private static func deliveryNeedsAWillingDevice() async throws {
        let devices = try await space("甲", "乙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b) = (devices[0], devices[1])
        let note = SyncClipContent(kind: .text, text: "请收下")
        await a.expect("可以发") { $0.status.devices.first?.takesDeliveries == true }
        b.engine.update(preferences: .init(receives: false))
        await a.expect("看得出它关了接收") { $0.status.devices.first?.direct == .off }
        var token = try a.deliver(note, to: b)
        await a.expect("被婉拒") { $0.deliveries.last?.phase == .declined }
        expectEqual(phases(a, token), [.running, .declined])
        b.engine.update(preferences: .init())
        await a.expect("又可以发了") { $0.status.devices.first?.takesDeliveries == true }

        // 原文件已经不在：对方收不到内容，发送的人要知道原因。
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("会消失.bin")
        _ = try write(2 << 20, to: file)
        let clip = try SyncLocalClip.prepare(SyncClipContent(kind: .files, files: [file]), presence: .acting, capturedAt: SyncClock.now, application: nil)!
        try FileManager.default.removeItem(at: folder)
        a.engine.deliver(clip, to: b.status.deviceID, as: UUID())
        await a.expect("说明原因") { $0.deliveries.last?.phase == .failed(.sourceUnavailable) }

        let id = b.status.deviceID
        b.engine.stop()
        await a.expect("离线") { $0.status.devices.first?.takesDeliveries == false }
        token = UUID()
        a.engine.deliver(try SyncLocalClip.prepare(note, presence: .acting, capturedAt: SyncClock.now, application: nil)!, to: id, as: token)
        await a.expect("马上报告") { $0.deliveries.last?.phase == .failed(.closed) }
        expectEqual(phases(a, token), [.failed(.closed)])
        expectTrue(b.now.received.isEmpty)
    }

    /// 同一份文件正在自动同步：不传两遍，也照样报告结果。之后对方又复制了别的，传完只进历史。
    private static func deliveryJoinsTheRunningTransfer() async throws {
        let (a, b) = (try SyncTestDevice("甲") { $0.sharesAddresses = false }, try SyncTestDevice("乙") { $0.sharesAddresses = false })
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        cable.slowDown(to: 4 << 20)
        let file = source.appendingPathComponent("正在同步.bin")
        let content = try write(8 << 20, to: file)
        let clip = SyncClipContent(kind: .files, files: [file])
        try await a.copy(clip)
        await b.expect("自动同步已经开始") { $0.transfers.last.map { $0.completed > 0 } ?? false }
        let token = try a.deliver(clip, to: b)
        await b.expect("算作指定发来的") { $0.transfers.last?.isDirect == true }
        let newer = try await b.copy("乙自己又复制了一段")
        await expectDelivered(token, from: a)
        await b.expect("收到一份") { $0.received.count == 1 }
        expectEqual(b.now.received[0].isDirect, true)
        expectEqual(b.now.clipboard, newer, "不盖掉更新的复制")
        expectTrue(cable.carried < content.count * 3 / 2, "同一份内容不传两遍")
    }

    /// 走真实的网卡和 Bonjour，只靠自动发现找到彼此。需要「本地网络」权限，所以不在日常测试里：`--sync-discovery`。
    static func devicesFindEachOtherOnTheLocalNetwork() async throws {
        func device(_ name: String) throws -> SyncTestDevice {
            try SyncTestDevice(name) {
                $0.isLoopbackOnly = false
                $0.sharesAddresses = false
            }
        }
        func measure(_ what: String, _ action: () async throws -> Void) async rethrows {
            let start = SyncClock.now
            try await action()
            print("\(what): \(String(format: "%.1f", SyncClock.now - start)) s")
        }
        let (a, b, c) = (try device("甲"), try device("乙"), try device("丙"))
        defer { for device in [a, b, c] { device.shutDown() } }
        await a.createSpace()
        try await measure("recovery code") {
            try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
            await expectConnected([a, b])
        }
        // 重启后换了端口，旧地址不能用了。
        try await measure("restart") {
            try await a.restart()
            await expectConnected([a, b])
        }
        await c.start()
        c.engine.browseForNearbyDevices(true)
        await measure("pairing window opened") {
            a.engine.openPairingWindow()
            await c.expect("看到等待配对的设备") { $0.nearby.map(\.name) == ["甲"] }
        }
        await measure("pairing window closed") {
            a.engine.cancelPairing()
            await c.expect("关掉窗口就看不到了") { $0.nearby.isEmpty }
        }
        a.engine.openPairingWindow()
        await c.expect("看到等待配对的设备") { $0.nearby.map(\.name) == ["甲"] }
        await measure("pairing") {
            c.engine.pair(withNearby: c.now.nearby[0].id)
            await waitUntil("两边都显示数字") { verification(a) != nil && verification(c) != nil }
            c.engine.confirmPairing(matches: true)
            a.engine.confirmPairing(matches: true)
            await expectConnected([a, b, c])
        }
        await c.expect("配对完就看不到了") { $0.nearby.isEmpty }
        print("Sync discovery checks passed")
    }

    // MARK: - 辅助

    /// 用恢复码把几台设备连成一个空间。
    private static func space(_ names: String..., configure: (inout SyncEngine.Configuration) -> Void = { _ in }) async throws -> [SyncTestDevice] {
        let devices = try names.map { try SyncTestDevice($0, configure: configure) }
        await devices[0].createSpace()
        let code = devices[0].engine.recoveryCode!
        for device in devices.dropFirst() {
            try device.engine.joinSpace(recoveryCode: code)
            device.engine.connect(to: devices[0].endpoint)
        }
        await expectConnected(devices)
        return devices
    }

    private static func expectConnected(_ devices: [SyncTestDevice], line: Int = #line) async {
        await waitUntil("\(devices.map(\.name)) 互相连上", line: line) {
            devices.allSatisfy { a in devices.allSatisfy { b in a === b || a.isConnected(to: b) } }
        }
    }

    /// 刚连上时可能同时拨通了两条，等到每两台之间只剩一条，并且不再变化。
    private static func expectSettled(_ devices: [SyncTestDevice], line: Int = #line) async {
        var since = SyncClock.now
        await waitUntil("每两台之间只留一条连接", line: line) {
            if devices.contains(where: { $0.engine.openLinkCount != devices.count - 1 }) { since = SyncClock.now }
            return SyncClock.now - since > 0.3
        }
    }

    private static func text(_ clip: SyncIncomingClip?) -> String? { clip?.content.text }

    private static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pasteplus-sync-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func write(_ size: Int, to url: URL) throws -> Data {
        var data = Data(count: size)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, size) }
        try data.write(to: url)
        return data
    }

    private static func verification(_ device: SyncTestDevice) -> (digits: String, peer: String)? {
        if case let .verifying(digits, name, _, _) = device.now.pairing { (digits, name) } else { nil }
    }

    // MARK: - 配对

    private static func pairingShowsTheSameDigitsAndConnects() async throws {
        let (a, b) = (try SyncTestDevice("书房 Mac"), try SyncTestDevice("MacBook"))
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        await b.start()
        a.engine.openPairingWindow()
        await a.expect("等待配对") { if case .hosting = $0.pairing { true } else { false } }
        b.engine.pair(at: a.endpoint)
        await waitUntil("两边都显示数字") { verification(a) != nil && verification(b) != nil }
        let (shownOnA, shownOnB) = (verification(a)!, verification(b)!)
        expectEqual(shownOnA.digits, shownOnB.digits)
        expectEqual(shownOnA.digits.count, 6)
        expectEqual(shownOnA.peer, "MacBook")
        expectEqual(shownOnB.peer, "书房 Mac")

        // 只有一边确认时，还不能交出任何东西。
        b.engine.confirmPairing(matches: true)
        try await Task.sleep(for: .milliseconds(100))
        expectFalse(b.status.isConfigured, "主人还没确认")
        a.engine.confirmPairing(matches: true)
        await expectConnected([a, b])
        await waitUntil("两边都提示完成") {
            a.now.pairing == .finished(deviceName: "MacBook") && b.now.pairing == .finished(deviceName: "书房 Mac")
        }
        expectEqual(a.engine.recoveryCode, b.engine.recoveryCode)

        // 窗口用一次就关。
        let c = try SyncTestDevice("第三台")
        defer { c.shutDown() }
        await c.start()
        c.engine.pair(at: a.endpoint)
        await c.expect("连不上") { $0.pairing == .failed(.cannotConnect) }

        // 重启之后不用再配对。
        try await b.restart()
        await expectConnected([a, b])
    }

    private static func rejectedPairingSharesNothing() async throws {
        let a = try SyncTestDevice("主人")
        let b = try SyncTestDevice("加入方")
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        await b.start()
        for attempt in 1...5 {
            a.engine.openPairingWindow()
            await a.expect("等待配对") { if case .hosting = $0.pairing { true } else { false } }
            b.engine.pair(at: a.endpoint)
            await waitUntil("两边都显示数字") { verification(a) != nil && verification(b) != nil }
            // 主人和加入方轮流说「不一致」。
            let (refuser, other) = attempt % 2 == 0 ? (a, b) : (b, a)
            refuser.engine.confirmPairing(matches: false)
            await other.expect("得知已取消") { $0.pairing == .failed(.cancelledByPeer) }
            expectFalse(b.status.isConfigured)
        }
        expectTrue(a.status.devices.isEmpty)
        a.engine.openPairingWindow()
        await a.expect("失败太多次") { $0.pairing == .failed(.tooManyAttempts) }

        let c = try SyncTestDevice("另一位主人") { $0.timing.pairingWindow = 0.1 }
        defer { c.shutDown() }
        await c.createSpace()
        c.engine.openPairingWindow()
        await c.expect("没人来就关闭") { $0.pairing == .failed(.expired) }

        // 中间人分别和两边握手，两边看到的数字不会一样。
        func handshake() throws -> (SyncHandshake.Session, SyncHandshake.Session) {
            var (joiner, host) = (SyncHandshake(initiator: true, mode: .pairing, staticKey: .init()), SyncHandshake(initiator: false, mode: .pairing, staticKey: .init()))
            try host.read(joiner.write())
            try joiner.read(host.write())
            try host.read(joiner.write())
            return (try joiner.finish(), try host.finish())
        }
        let nonces = (Data.syncRandom(32), Data.syncRandom(32))
        let same = (0..<200).filter { _ in
            let (left, right) = (try! handshake().0, try! handshake().1)
            return SyncPairingCode.digits(transcript: left.transcript, joinerNonce: nonces.0, hostNonce: nonces.1)
                == SyncPairingCode.digits(transcript: right.transcript, joinerNonce: nonces.0, hostNonce: nonces.1)
        }
        expectTrue(same.count <= 1, "数字没有和握手绑定")
    }

    private static func cheatingJoinerIsCutOff() async throws {
        let host = try SyncTestDevice("主人")
        defer { host.shutDown() }
        await host.createSpace()
        func joiner() async throws -> SyncRawPeer {
            host.engine.openPairingWindow()
            await host.expect("等待配对") { if case .hosting = $0.pairing { true } else { false } }
            return try await SyncRawPeer(to: host.endpoint)
        }

        // 先承诺一个随机数，看到对方的之后换成另一个，想凑出想要的数字。
        let nonce = Data.syncRandom(32)
        var cheat = try await joiner()
        try await cheat.send(.init(step: .offer, name: "骗子", platform: .mac, value: SyncPairingCode.commitment(for: nonce)))
        expectEqual(try await cheat.receive()?.step, .nonce)
        try await cheat.send(.init(step: .reveal, value: Data.syncRandom(32)))
        expectNil(try await cheat.receive())
        await host.expect("没有显示数字") { $0.pairing == .failed(.connectionLost) }

        // 数字对上了，却报出一把不是自己的长期密钥。
        cheat = try await joiner()
        try await cheat.send(.init(step: .offer, name: "骗子", platform: .mac, value: SyncPairingCode.commitment(for: nonce)))
        let theirs = try await cheat.receive()!.value!
        try await cheat.send(.init(step: .reveal, value: nonce))
        await host.expect("数字与加入方算出的一致") { _ in
            verification(host)?.digits == SyncPairingCode.digits(transcript: cheat.session.transcript, joinerNonce: nonce, hostNonce: theirs)
        }
        host.engine.confirmPairing(matches: true)
        let forged = SyncDeviceRecord(id: "0011223344556677", name: "骗子", renamedAt: 1, platform: .mac, publicKey: Data.syncRandom(32), addedAt: 1)
        try await cheat.send(.init(step: .confirm, device: forged))
        expectNil(try await cheat.receive())

        // 跳过核对，直接要钥匙。
        for step in [SyncPairingMessage.Step.confirm, .done, .reveal, .welcome] {
            cheat = try await joiner()
            try await cheat.send(.init(step: step, value: nonce, device: forged))
            expectNil(try await cheat.receive())
            await host.expect("断开") { $0.pairing == .failed(.connectionLost) }
        }
        expectTrue(host.status.devices.isEmpty)
    }

    private static func strangersGetNothing() async throws {
        let (a, stranger) = (try SyncTestDevice("主人"), try SyncTestDevice("陌生人"))
        defer { [a, stranger].forEach { $0.shutDown() } }
        await a.createSpace()
        await stranger.createSpace()
        stranger.engine.connect(to: a.endpoint)
        // 随便发些东西，对方不回复任何字节就断开。
        for junk in [Data("GET / HTTP/1.1\r\n\r\n".utf8), Data([0, 0, 0, 36]) + Data("PPL1".utf8) + Data.syncRandom(32), Data([0, 0, 0, 0]), Data([255, 255, 255, 255])] {
            let reply = await send(junk, to: a.endpoint)
            expectEqual(reply.count, 0, "陌生连接收到了回复")
        }
        try await Task.sleep(for: .milliseconds(300))
        expectTrue(a.status.devices.isEmpty && stranger.status.devices.isEmpty)
        expectEqual(a.engine.openLinkCount, 0)
    }

    /// 发送一段数据，返回对方断开之前回复的全部内容。
    private static func send(_ data: Data, to endpoint: SyncEndpoint) async -> Data {
        let connection = NWConnection(host: NWEndpoint.Host(endpoint.host), port: NWEndpoint.Port(rawValue: endpoint.port)!, using: .tcp)
        return await withCheckedContinuation { continuation in
            connection.start(queue: .global())
            connection.send(content: data, completion: .contentProcessed { _ in })
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                connection.cancel()
                continuation.resume(returning: data ?? Data())
            }
        }
    }

    private static func recoveryCodeJoinsEveryDevice() async throws {
        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        // 乙和丙都只连过甲，靠甲的名单找到了彼此。
        for device in devices {
            expectEqual(Set(device.status.devices.map(\.name)), Set(["甲", "乙", "丙"]).subtracting([device.name]))
        }
        devices[1].engine.rename(device: devices[2].status.deviceID, to: "客厅 Mac")
        for device in devices.dropLast() {
            await device.expect("看到新名字") { $0.status.devices.contains { $0.name == "客厅 Mac" } }
        }
        await devices[2].expect("自己的名字也变了") { $0.status.deviceName == "客厅 Mac" }
        expectEqual((try? SyncSpaceKey(recoveryCode: "0000-0000")) == nil, true)
    }

    /// 甲用测试应用复制的内容，在别的设备上看到的来源。
    private static func origin(_ device: SyncTestDevice) -> SyncClipOrigin {
        SyncClipOrigin(
            deviceID: device.status.deviceID, deviceName: device.name, application: "测试应用", applicationID: "com.example.test"
        )
    }

    /// 每台设备上看到的颜色都一样，也都不重复。
    private static func devicesAgreeOnColors() async throws {
        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        let ids = devices.map(\.status.deviceID)
        func colors(_ status: SyncStatus) -> [Int?] {
            ids.map { id in id == status.deviceID ? status.deviceColor : status.devices.first { $0.id == id }?.color }
        }
        func expectColors(_ wanted: [Int], _ what: String, line: Int = #line) async {
            for device in devices where device.status.isConfigured {
                await device.expect(what, line: line) { colors($0.status) == wanted }
            }
        }
        // 乙和丙同时加入，各自挑颜色，不能挑到同一种。
        await waitUntil("各分到一种颜色，大家看到的一样") {
            let seen = Set(devices.map { colors($0.status) })
            return seen.count == 1 && Set(seen.first!).count == 3
        }
        let first = devices[0].status.deviceColor
        // 在甲上给丙换，丙自己也跟着换；编号不像话的，也落在可选的范围里。
        devices[0].engine.setColor(5, of: ids[2])
        for device in devices { await device.expect("看到丙的新颜色") { colors($0.status)[2] == 5 } }
        devices[1].engine.setColor(-1, of: ids[1])
        await expectColors([first, 6, 5], "看到新颜色")

        // 移除甲以后，剩下的不会跟着换颜色。
        devices[1].engine.remove(device: ids[0])
        for device in devices.dropFirst() {
            await device.expect("甲不在名单里") { $0.status.devices.count == 1 }
            expectEqual(Array(colors(device.status).dropFirst()), [6, 5])
        }
        try await devices[2].restart()
        expectEqual(devices[2].status.deviceColor, 5)
    }

    private static func connectionStatesAreAccurate() async throws {
        let a = try SyncTestDevice("甲") { $0.sharesAddresses = false }
        let b = try SyncTestDevice("乙") {
            $0.sharesAddresses = false
            $0.timing.reconnecting = 1
        }
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        let lost = SyncClock.now
        cable.cut()
        await b.expect("先说正在连接") { $0.status.devices.first?.connection == .connecting }
        await b.expect("连不回来才说离线") { $0.status.devices.first?.connection == .offline }
        expectTrue(SyncClock.now - lost >= 1)
        cable.restore()
        await expectConnected([a, b])

        // 主动退出的会告诉对方，不用等。
        a.engine.stop()
        await b.expect("知道甲退出了") { $0.status.devices.first?.connection == .stopped }
        expectEqual(a.status.devices.first?.connection, .offline)
    }

    /// 乙和丙连不到彼此，只能靠甲转告。
    private static func changesReachIndirectDevices() async throws {
        let devices = try ["甲", "乙", "丙"].map { try SyncTestDevice($0) { $0.sharesAddresses = false } }
        defer { devices.forEach { $0.shutDown() } }
        let (a, b, c) = (devices[0], devices[1], devices[2])
        await a.createSpace()
        expectFalse(a.status.isLookingForDevices)
        for device in [b, c] {
            device.engine.start()
            try device.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
            await device.expect("还没找到其他设备") { $0.status.isLookingForDevices }
            device.engine.connect(to: a.endpoint)
            await expectConnected([a, device])
            await device.expect("已经找到了") { !$0.status.isLookingForDevices }
        }
        await b.expect("知道有丙") { $0.status.devices.contains { $0.name == "丙" && !$0.connection.isConnected } }
        c.engine.rename(device: c.status.deviceID, to: "客厅 Mac")
        await b.expect("看到丙的新名字") { $0.status.devices.contains { $0.name == "客厅 Mac" } }
        b.engine.remove(device: c.status.deviceID)
        await c.expect("得知自己被移除") { !$0.status.isConfigured && $0.status.issues == [.removed] }
        await waitUntil("甲、乙换成同一把新钥匙") { a.engine.recoveryCode == b.engine.recoveryCode }
        expectEqual(a.status.devices.map(\.name), ["乙"])
    }

    /// 每台设备只能发自己的复制，不能替别人发，否则转发就可能绕成圈。
    private static func forgedCopiesAreIgnored() async throws {
        let devices = try await space("甲", "乙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b) = (devices[0], devices[1])
        let key = try SyncSpaceKey(recoveryCode: a.engine.recoveryCode!)
        var c = try await SyncRawPeer(to: a.endpoint, key: key)
        try c.send(.hello(SyncHello(device: c.identity.id, epoch: 1, keyID: key.keyID, purpose: .main, instance: "raw")), key: key)
        let record = SyncDeviceRecord(id: c.identity.id, name: "丙", renamedAt: 1, platform: .mac, publicKey: c.identity.publicKey, addedAt: 1)
        try c.send(.info(SyncInfo(devices: [record], removed: [], clock: nil, latest: nil)), key: key)
        await a.expect("丙连上了") { $0.status.devices.contains { $0.name == "丙" && $0.connection.isConnected } }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        // 同一条送来两次，也只算一次。
        for (device, text) in [(b.status.deviceID, "冒充乙发的"), (c.identity.id, "丙自己复制的"), (c.identity.id, "丙自己复制的")] {
            let body = Data(text.utf8)
            try c.send(.clip(SyncClipEvent(
                id: SyncTimestamp(millis: now, counter: 0, device: device), fingerprint: text,
                representations: [SyncRepresentation(type: SyncRepresentation.Format.text, length: body.count)], source: .init(app: nil)
            ), body: body), key: key)
        }
        await a.expect("收到丙自己的") { $0.clipboard == "丙自己复制的" }
        try await Task.sleep(for: .milliseconds(100))
        expectEqual(a.now.received.compactMap(text), ["丙自己复制的"])
    }

    /// 已经配对的设备发来残缺或离谱的消息（版本不同、程序出错），最多断开这条连接，不能让应用闪退，也不能影响之后的复制。
    private static func brokenMessagesAreHarmless() async throws {
        let a = try SyncTestDevice("甲") { $0.preferences.automaticLimit = 1 << 20 }
        defer { a.shutDown() }
        await a.createSpace()
        let identity = SyncDeviceIdentity()
        let id = SyncTimestamp(millis: 1_766_500_000_000, counter: 0, device: identity.id)
        let record = SyncDeviceRecord(
            id: identity.id, name: "丙", renamedAt: 1, platform: .windows, publicKey: identity.publicKey, addedAt: 1,
            addresses: [SyncEndpoint(host: "127.0.0.1", port: 1)], addressesAt: 1
        )
        let blob = SyncBlobReference(size: 9)
        let clip = SyncClipEvent(id: id, fingerprint: "坏", representations: [
            SyncRepresentation(type: SyncRepresentation.Format.text, length: 1), SyncRepresentation(type: "image/png", blob: blob),
            SyncRepresentation(type: SyncRepresentation.Format.files, blob: SyncBlobReference(size: 3), files: [
                SyncFileItem(path: "a", isDirectory: true), SyncFileItem(path: "a/b", size: 3, modifiedMillis: 7),
            ]),
        ], source: .init(app: "应用"))
        func hello(_ key: SyncSpaceKey) -> SyncMessage {
            .hello(SyncHello(device: identity.id, epoch: 1, keyID: key.keyID, purpose: .main, instance: "raw"))
        }
        let info = SyncMessage.info(SyncInfo(devices: [record], removed: ["ffffffffffffffff"], clock: id, latest: .init(id: id, age: 5)))
        let samples: [(SyncMessage, Data)] = [
            (info, Data()), (.clip(clip, body: Data()), Data("x".utf8)), (.want(id), Data()), (.fetch(SyncFetch(blob: blob.id, index: 0)), Data()),
            (.rekey(SyncRekey(epoch: 2, seed: SyncSpaceKey().seed, devices: [record], removed: [])), Data()),
            (hello(SyncSpaceKey()), Data()), (.ack(id), Data()), (.bye(.stopped), Data()),
        ]

        var peer: SyncRawPeer?
        let isClosed = OSAllocatedUnfairLock(initialState: true)
        var (sent, copies) = (0, 0)
        for (sample, body) in samples {
            for broken in damaged(try JSONSerialization.jsonObject(with: sample.encoded().meta)) {
                guard var meta = broken as? [String: Any] else { continue }
                // 编号不能重复，否则会被当成同一次复制跳过。
                sent += 1
                if meta["id"] as? String == id.description { meta["id"] = SyncTimestamp(millis: id.millis + Int64(sent), counter: 0, device: identity.id).description }
                if !a.status.isConfigured { await a.createSpace() }
                let key = try SyncSpaceKey(recoveryCode: a.engine.recoveryCode!)
                if peer == nil || isClosed.withLock({ $0 }) {
                    peer = try await SyncRawPeer(to: a.endpoint, key: key, identity: identity)
                    isClosed.withLock { $0 = false }
                    let current = peer!
                    Task {
                        await current.waitUntilClosed()
                        isClosed.withLock { $0 = true }
                    }
                    try peer!.send(hello(key), key: key)
                    try peer!.send(info, key: key)
                }
                try peer!.send(meta: JSONSerialization.data(withJSONObject: meta), body: body, key: key)
                let text = "完好的第 \(sent) 条"
                try peer!.send(.clip(SyncClipEvent(
                    id: SyncTimestamp(millis: id.millis + 100_000 + Int64(sent), counter: 0, device: identity.id), fingerprint: text,
                    representations: [SyncRepresentation(type: SyncRepresentation.Format.text, length: text.utf8.count)], source: .init(app: nil)
                ), body: Data(text.utf8)), key: key)
                await waitUntil("处理完第 \(sent) 条：\(meta)") { isClosed.withLock { $0 } || a.now.received.contains { $0.fingerprint == text } }
                if a.now.received.last?.fingerprint == text { copies += 1 }
                for offer in a.now.offers.suffix(1) { a.engine.acceptOffer(offer.id) }
                if a.status.isConfigured, sent % 50 == 0 { a.engine.remove(device: "0011223344556677") }
            }
        }
        expectTrue(sent > 300 && copies > 100, "共 \(sent) 条，其中 \(copies) 条之后照常收到复制")

        let b = try SyncTestDevice("乙")
        defer { b.shutDown() }
        if !a.status.isConfigured { await a.createSpace() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: a.endpoint)
        await expectConnected([a, b])
        let fingerprint = try await a.copy("一切正常")
        await b.expect("照常收到") { $0.clipboard == fingerprint }
    }

    /// 把一段 JSON 里的每一处都改坏：去掉、置空、换类型、换成离谱的数。
    private static func damaged(_ value: Any) -> [Any] {
        var results: [Any] = [NSNull(), "x", "", -1, Int64.max, Int64.min, 1.5, true, [Any](), [NSNull()], [String: Any]()]
        if let object = value as? [String: Any] {
            for (key, inner) in object.sorted(by: { $0.key < $1.key }) {
                var copy = object
                copy[key] = nil
                results.append(copy)
                for other in damaged(inner) {
                    copy[key] = other
                    results.append(copy)
                }
            }
        } else if let list = value as? [Any] {
            results.append(list + list)
            for index in list.indices {
                for other in damaged(list[index]) {
                    var copy = list
                    copy[index] = other
                    results.append(copy)
                }
            }
        }
        return results
    }

    // MARK: - 内容

    private static func everyKindOfContentArrivesIntact() async throws {
        let devices = try await space("甲", "乙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b) = (devices[0], devices[1])

        var delays: [TimeInterval] = []
        for index in 0..<30 {
            let (from, to) = index % 2 == 0 ? (a, b) : (b, a)
            let start = SyncClock.now
            let fingerprint = try await from.copy("第 \(index) 次复制")
            await to.expect("收到第 \(index) 次复制") { $0.clipboard == fingerprint }
            delays.append(SyncClock.now - start)
        }
        // 本机回环上应当是几毫秒，留足余量给繁忙的构建机器。
        expectTrue(delays.sorted()[15] < 0.25, "一次复制花了 \(delays.sorted()[15]) 秒")
        expectEqual(a.now.received.count, 15)
        expectEqual(b.now.received.count, 15)
        expectEqual(b.now.received[0].origin, origin(a))

        let html = Data("<b>加粗</b> 和链接".utf8), rtf = Data(#"{\rtf1 hello}"#.utf8)
        try await a.copy(SyncClipContent(kind: .text, text: "加粗 和链接", html: html, rtf: rtf, url: "https://example.com/?q=1", native: Data([1, 2, 3])))
        await b.expect("收到富文本") { $0.received.count == 16 }
        let rich = b.now.received.last!.content
        expectEqual(rich.text, "加粗 和链接")
        expectEqual(rich.html, html)
        expectEqual(rich.rtf, rtf)
        expectEqual(rich.url, "https://example.com/?q=1")
        expectEqual(rich.native, Data([1, 2, 3]))

        // 超出随事件发送的预算，走分块传输：正好一块、多一个字节、几块。
        for size in [SyncProtocol.inlineBudget + 1, SyncProtocol.chunkSize, SyncProtocol.chunkSize + 1, 3 * SyncProtocol.chunkSize + 77] {
            let big = String(repeating: "长", count: size / 3) + String(repeating: "x", count: size % 3)
            let fingerprint = try await a.copy(SyncClipContent(kind: .text, text: big, html: Data(big.utf8)))
            await b.expect("收到 \(size) 字节的文字") { $0.clipboard == fingerprint }
            expectEqual(b.now.received.last?.content.text, big)
            expectEqual(b.now.received.last?.content.html, Data(big.utf8))
        }

        let picture = SyncBehaviorTests.encode(SyncBehaviorTests.testImage(width: 900, height: 700), .png)
        let fingerprint = try await a.copy(SyncClipContent(kind: .image, text: "图片说明", image: .init(type: "image/png", data: picture)))
        await b.expect("收到图片") { $0.clipboard == fingerprint }
        expectEqual(b.now.received.last?.content.kind, .image)
        expectEqual(b.now.received.last?.content.image, .init(type: "image/png", data: picture))
        expectEqual(b.now.received.last?.content.text, "图片说明")
        // 收到的内容从不转发。
        expectEqual(a.now.received.count, 15)
    }

    private static func foldersArriveIntact() async throws {
        let devices = try await space("甲", "乙")
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        let manager = FileManager.default
        let project = source.appendingPathComponent("项目 é")
        try manager.createDirectory(at: project.appendingPathComponent("里面/更里面"), withIntermediateDirectories: true)
        try manager.createDirectory(at: project.appendingPathComponent("空文件夹"), withIntermediateDirectories: true)
        let big = try write(2 * SyncProtocol.chunkSize + 123, to: project.appendingPathComponent("里面/更里面/数据.bin"))
        try Data().write(to: project.appendingPathComponent("空文件.txt"))
        let script = project.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try manager.setAttributes([.posixPermissions: 0o755, .modificationDate: Date(timeIntervalSince1970: 1_600_000_000.5)], ofItemAtPath: script.path)
        try manager.createSymbolicLink(atPath: project.appendingPathComponent("链接").path, withDestinationPath: "里面/更里面/数据.bin")
        try manager.createSymbolicLink(atPath: project.appendingPathComponent("外面").path, withDestinationPath: "/etc/hosts")
        // 从不同文件夹里选中的同名文件。
        let other = source.appendingPathComponent("另一处")
        try manager.createDirectory(at: other, withIntermediateDirectories: true)
        let (first, second) = (source.appendingPathComponent("报告.txt"), other.appendingPathComponent("报告.txt"))
        try Data("第一份".utf8).write(to: first)
        try Data("第二份".utf8).write(to: second)
        _ = "0083;00000000;Safari;".withCString { setxattr(first.path, "com.apple.quarantine", $0, strlen($0), 0, 0) }

        let fingerprint = try await a.copy(SyncClipContent(kind: .files, files: [project, first, second]))
        await b.expect("收到文件夹") { $0.clipboard == fingerprint }
        let received = b.now.received.last!.content.files
        expectEqual(received.map(\.lastPathComponent).map(\.precomposedStringWithCanonicalMapping), ["项目 é", "报告.txt", "报告 (2).txt"])
        let copy = received[0]
        expectEqual(try Data(contentsOf: copy.appendingPathComponent("里面/更里面/数据.bin")), big)
        expectEqual(try Data(contentsOf: copy.appendingPathComponent("空文件.txt")), Data())
        expectTrue(try manager.contentsOfDirectory(atPath: copy.appendingPathComponent("空文件夹").path).isEmpty)
        let attributes = try manager.attributesOfItem(atPath: copy.appendingPathComponent("run.sh").path)
        expectEqual(attributes[.posixPermissions] as? Int, 0o755)
        expectEqual((attributes[.modificationDate] as? Date)?.timeIntervalSince1970, 1_600_000_000.5)
        expectEqual(try manager.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("链接").path), "里面/更里面/数据.bin")
        expectFalse(manager.fileExists(atPath: copy.appendingPathComponent("外面").path), "指向文件夹外面的链接不应当带过去")
        expectEqual(try Data(contentsOf: received[1]), Data("第一份".utf8))
        expectEqual(try Data(contentsOf: received[2]), Data("第二份".utf8))
        expectTrue(getxattr(received[1].path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "「来自互联网」的标记要跟着走")
        expectTrue(getxattr(received[2].path, "com.apple.quarantine", nil, 0, 0, 0) < 0)
        expectFalse(manager.fileExists(atPath: b.directory.appendingPathComponent("Incoming").path + "/\(copy.deletingLastPathComponent().lastPathComponent)"))

        // 对收到的副本再算一次指纹，要和原来的一致：别的工具搬运它时才认得出来。
        let again = try SyncLocalClip.prepare(SyncClipContent(kind: .files, files: received), presence: .away, capturedAt: 0, application: nil)
        expectEqual(again?.fingerprint, fingerprint)
    }

    private static func largeContentWaitsForTheUser() async throws {
        let devices = try await space("甲", "乙") { $0.preferences.automaticLimit = 1 << 20 }
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        let movie = source.appendingPathComponent("影片.mov")
        let content = try write(6 << 20, to: movie)
        let clip = SyncClipContent(kind: .files, files: [movie])
        try await a.copy(clip)
        await b.expect("出现卡片") { $0.offers.count == 1 }
        let offer = b.now.offers[0]
        expectEqual(offer.summary, b.now.offers[0].summary)
        expectEqual(offer.summary.size, 6 << 20)
        expectEqual(offer.summary.kind, .files(names: ["影片.mov"], count: 1))
        expectEqual(offer.origin, origin(a))
        try await Task.sleep(for: .milliseconds(100))
        expectTrue(b.now.transfers.isEmpty, "没点之前不能开始传")

        b.engine.acceptOffer(offer.id)
        await b.expect("传完") { $0.received.count == 1 }
        expectEqual(try Data(contentsOf: b.now.received[0].content.files[0]), content)
        expectTrue(b.now.received[0].wasRequested)
        await b.expect("进度走到头") { $0.transfers.last?.phase == .finished && $0.transfers.last?.completed == 6 << 20 }
        let progress = b.now.transfers.map(\.completed)
        expectEqual(progress, progress.sorted())

        // 忽略卡片，以及复制了别的文件后旧卡片自动收起。
        let next = source.appendingPathComponent("第二部.mov")
        _ = try write(2 << 20, to: next)
        try await a.copy(SyncClipContent(kind: .files, files: [next]))
        await b.expect("第二张卡片") { $0.offers.count == 2 }
        b.engine.dismissOffer(b.now.offers[1].id)
        await b.expect("第二张卡片收起") { $0.withdrawn.count == 2 }
        // 乙的剪贴板上还是刚才收到的影片，甲又复制了一遍：不用再问，也不用再传。
        try await a.copy(clip)
        try await a.copy("一段文字")
        await b.expect("文字照常到达") { $0.received.count == 2 }
        expectEqual(b.now.offers.count, 2)
        // 剪贴板已经换成了文字，再复制影片就要问了。
        try await a.copy(clip)
        await b.expect("第三张卡片") { $0.offers.count == 3 }
        try await a.copy("又一段文字")
        await b.expect("文字照常到达") { $0.received.count == 3 }
        expectEqual(b.now.withdrawn.count, 2, "复制文字不影响等待中的文件")
        try await a.copy(SyncClipContent(kind: .files, files: [next]))
        await b.expect("新文件替换旧卡片") { $0.offers.count == 4 && $0.withdrawn.count == 3 }
        expectEqual(b.now.received.count, 3)
    }

    private static func interruptedTransferContinues() async throws {
        let a = try SyncTestDevice("甲") { $0.sharesAddresses = false }
        let b = try SyncTestDevice("乙") { $0.sharesAddresses = false }
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])

        let size = 48 << 20
        // 两个方向都要能续传：乙拨的号，甲、乙都试一次作为接收方。
        for (from, to) in [(a, b), (b, a)] {
            let file = source.appendingPathComponent("\(from.name)的镜像.dmg")
            let content = try write(size, to: file)
            let before = to.now.received.count
            let carriedBefore = cable.bytesCarried
            cable.snap(after: [1, 2, 3].map { size / 5 * $0 })
            let fingerprint = try await from.copy(SyncClipContent(kind: .files, files: [file]))
            await to.expect("断了三次仍然传完", within: 30) { $0.clipboard == fingerprint && $0.received.count == before + 1 }
            expectEqual(cable.snapsLeft, 0)
            expectEqual(try Data(contentsOf: to.now.received.last!.content.files[0]), content)
            // 每次断开最多浪费还在路上的几块，不会从头再来。
            let carried = cable.bytesCarried - carriedBefore
            expectTrue(carried < size + 32 << 20, "传了 \(carried >> 20) MB")
            await expectConnected([a, b])
        }
    }

    /// 传到一半，专门传大内容的那条连接断了就再拨一条；对方整个离线就等它回来接着传。
    private static func transferSurvivesLosingItsConnection() async throws {
        let (a, b) = (try SyncTestDevice("甲") { $0.sharesAddresses = false }, try SyncTestDevice("乙") {
            $0.sharesAddresses = false
            $0.preferences.automaticLimit = 1 << 30
        })
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        let connections = SyncTestLog.current.count(of: "乙  connected #")

        for (index, name) in ["只断传输.bin", "整个离线.bin"].enumerated() {
            try await a.copy(SyncClipContent(kind: .files, files: [try sparse(name, 200 << 20, in: source)]))
            await b.expect("开始传 \(name)") { $0.transfers.last.map { $0.phase == .running && $0.completed > 0 } ?? false }
            if index == 0 {
                cable.snapNewest()
            } else {
                // 对方断网时几条连接不会同时断开。先断传输的这一条，这时还以为对方在线。
                cable.snapNewest(redials: false)
                try await Task.sleep(for: .milliseconds(50))
                cable.cut()
                await b.expect("显示正在等待") { $0.transfers.last?.phase == .waiting }
                cable.restore()
            }
            await b.expect("接着传完 \(name)", within: 30) { $0.received.count == index + 1 }
            if index == 0 { expectEqual(SyncTestLog.current.count(of: "乙  connected #"), connections, "传消息的连接不该断") }
        }
    }

    /// 稀疏文件：不占磁盘，也不会在动手之前就传完。
    private static func sparse(_ name: String, _ size: UInt64, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: size)
        try handle.close()
        return url
    }

    private static func oldReceivedFilesAreCleaned() async throws {
        let wanted = OSAllocatedUnfairLock<[URL]?>(initialState: [])
        let devices = try await space("甲", "乙") {
            $0.timing.receivedFiles = 0
            $0.filesToKeep = { wanted.withLock { $0 } }
        }
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        var received: [URL] = []
        for name in ["收藏了.txt", "没人要.txt"] {
            let file = source.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            let fingerprint = try await a.copy(SyncClipContent(kind: .files, files: [file]))
            await b.expect("收到 \(name)") { $0.clipboard == fingerprint }
            received.append(b.now.received.last!.content.files[0])
        }
        func exists(_ index: Int) -> Bool { FileManager.default.fileExists(atPath: received[index].path) }

        // 说不准哪些要留时一个也不删；之后只留收藏了的。
        wanted.withLock { $0 = nil }
        try await b.restart()
        try await Task.sleep(for: .milliseconds(200))
        expectTrue(exists(0) && exists(1))
        let favorite = received[0]
        wanted.withLock { $0 = [favorite] }
        try await b.restart()
        await waitUntil("没人要的被清掉") { !exists(1) }
        expectTrue(exists(0))
    }

    private static func changedSourceIsReported() async throws {
        let devices = try await space("甲", "乙") { $0.preferences.automaticLimit = 0 }
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        let file = source.appendingPathComponent("草稿.bin")
        _ = try write(2 << 20, to: file)
        try await a.copy(SyncClipContent(kind: .files, files: [file]))
        await b.expect("出现卡片") { $0.offers.count == 1 }
        _ = try write(2 << 20, to: file)
        b.engine.acceptOffer(b.now.offers[0].id)
        await b.expect("提示来源已变化") { $0.transfers.last?.phase == .failed(.sourceUnavailable) }
        expectTrue(b.now.received.isEmpty)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: b.directory.appendingPathComponent("Incoming").path)) ?? []
        await waitUntil("清掉临时文件") { leftovers.isEmpty || !FileManager.default.fileExists(atPath: b.directory.appendingPathComponent("Incoming/\(leftovers[0])").path) }
    }

    /// 传到一半又有了新的复制：新的马上生效，旧的接着传完，只进历史。
    private static func newerCopyDoesNotStopTheTransfer() async throws {
        let devices = try await space("甲", "乙") { $0.preferences.automaticLimit = 8 << 30 }
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        // 甲复制了视频，还没传完就截了一张图；或者乙自己又复制了别的。
        for (index, other) in [a, b].enumerated() {
            let movie = try await a.copy(SyncClipContent(kind: .files, files: [sparse("视频 \(index).mp4", 300 << 20, in: source)]))
            await b.expect("开始传") { $0.transfers.last.map { $0.phase == .running && $0.completed > 0 } ?? false }
            // 传大文件的同时，小内容照样马上能到。
            let start = SyncClock.now
            let newest = try await other.copy("传输途中的新复制 \(index)")
            await (other === a ? b : a).expect("新复制马上生效") { $0.clipboard == newest }
            expectTrue(SyncClock.now - start < 1, "大文件堵住了小消息")
            await b.expect("视频照样传完") { $0.received.contains { $0.fingerprint == movie } }
            expectEqual(b.now.clipboard, newest, "旧内容不能盖掉新复制")
        }

        // 用户点了「接收」的也一样。
        b.engine.update(preferences: SyncPreferences(automaticLimit: 0))
        try await a.copy(SyncClipContent(kind: .files, files: [sparse("用户要的.bin", 300 << 20, in: source)]))
        await b.expect("出现卡片") { $0.offers.count == 1 }
        b.engine.acceptOffer(b.now.offers[0].id)
        await b.expect("开始传") { $0.transfers.last?.isRequested == true && ($0.transfers.last?.completed ?? 0) > 0 }
        let newest = try await a.copy("传输途中的新复制")
        await b.expect("新复制立刻生效") { $0.clipboard == newest }
        await b.expect("文件传完") { $0.received.contains { $0.wasRequested } }
        expectEqual(b.now.clipboard, newest)
        expectFalse(b.now.transfers.contains { $0.phase == .cancelled })
    }

    /// 慢线路上连着复制好几份大内容：后复制的先传，先复制的随后传完，一份也不少。
    private static func newestContentIsFetchedFirst() async throws {
        let (a, b) = (try SyncTestDevice("甲") {
            $0.sharesAddresses = false
            $0.inlineBudget = 1 << 10
        }, try SyncTestDevice("乙") { $0.sharesAddresses = false })
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        // 传一块要一秒多，下面几次复制都赶在第一块传完之前。
        cable.slowDown(to: 200 << 10)

        let movie = source.appendingPathComponent("视频.mp4")
        let content = try write(2 * SyncProtocol.chunkSize, to: movie)
        let pictures = (0..<3).map { _ in noise(160, 180) }
        var expected = [try await a.copy(SyncClipContent(kind: .files, files: [movie]))]
        await b.expect("开始传") { ($0.transfers.last?.completed ?? 0) > 0 }
        for picture in pictures { expected.insert(try await a.copy(picture), at: 0) }
        // 之后又复制了很多小内容，来源那边也不能把没传完的忘了。
        for index in 0..<10 { try await a.copy("第 \(index) 段文字") }
        await b.expect("全部传完", within: 30) { $0.received.count { $0.content.kind != .text } == 4 }
        expectEqual(b.now.received.filter { $0.content.kind != .text }.map(\.fingerprint), expected)
        expectEqual(try Data(contentsOf: b.now.received.last!.content.files[0]), content)
        expectFalse(b.now.transfers.contains { ![.running, .finished].contains($0.phase) })
    }

    /// 走中转线路时一块要传几十秒，整块到了才动的话，看起来就像卡住了。
    private static func progressMovesWithinOneBlock() async throws {
        let (a, b) = (try SyncTestDevice("甲") {
            $0.sharesAddresses = false
            $0.inlineBudget = 1 << 10
        }, try SyncTestDevice("乙") { $0.sharesAddresses = false })
        let source = try temporaryFolder()
        defer {
            [a, b].forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        cable.slowDown(to: 60 << 10)
        for size in [200, 40] {
            let file = source.appendingPathComponent("\(size).bin")
            let content = try write(size << 10, to: file)
            let before = b.now.transfers.count
            try await a.copy(SyncClipContent(kind: .files, files: [file]))
            await b.expect("传完") { $0.transfers.count > before && $0.transfers.last?.phase == .finished }
            let steps = b.now.transfers.dropFirst(before).map(\.completed)
            expectEqual(steps, steps.sorted(), "进度不能往回走")
            expectEqual(steps.last, Int64(content.count))
            // 机器忙的时候会少报几次，但不能只有开头和结尾。
            expectTrue(Set(steps).count > (size == 200 ? 5 : 2), "进度要一直在动：\(steps)")
            await b.expect("交给应用") { $0.received.last?.content.files.first?.lastPathComponent == file.lastPathComponent }
        }
    }

    /// 传不完的要有个说法：对方一直不回来就报告没有收完，对方被移除就不再等。
    private static func abandonedTransferIsReported() async throws {
        let source = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: source) }
        for removesPeer in [false, true] {
            let devices = try ["甲", "乙"].map {
                try SyncTestDevice($0) {
                    $0.sharesAddresses = false
                    $0.preferences.automaticLimit = 1 << 30
                    $0.timing.transferPatience = removesPeer ? 60 : 0.5
                }
            }
            defer { devices.forEach { $0.shutDown() } }
            let (a, b) = (devices[0], devices[1])
            await a.createSpace()
            let cable = try await SyncTestCable(to: a.endpoint)
            defer { cable.close() }
            try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
            b.engine.connect(to: cable.endpoint)
            await expectConnected(devices)
            await expectSettled(devices)
            try await a.copy(SyncClipContent(kind: .files, files: [sparse("半途而废 \(removesPeer).bin", 300 << 20, in: source)]))
            await b.expect("开始传") { $0.transfers.last.map { $0.phase == .running && $0.completed > 0 } ?? false }
            cable.cut()
            await b.expect("等对方回来") { $0.transfers.last?.phase == .waiting }
            if removesPeer { b.engine.remove(device: a.status.deviceID) }
            await b.expect("给出结果") { $0.transfers.last?.phase == (removesPeer ? .cancelled : .failed(.timedOut)) }
            expectTrue(b.now.received.isEmpty)
        }
    }

    private static func noise(_ width: Int, _ height: Int) -> SyncClipContent {
        SyncClipContent(kind: .image, image: .init(type: "image/png", data: SyncBehaviorTests.encode(SyncBehaviorTests.noiseImage(width: width, height: height), .png)))
    }

    /// 远程桌面之类的工具把甲复制的内容搬到了乙，过了很久才搬到，用户又正好在点鼠标：看起来就像在乙上又复制了一次。
    /// 甲的剪贴板上本来就是这份内容，不能提示「收到了」，也不能把它重新传一遍。
    private static func copiesDoNotComeBack() async throws {
        let devices = try await space("甲", "乙") {
            $0.inlineBudget = 1 << 10
            $0.preferences.automaticLimit = 1 << 20
        }
        let source = try temporaryFolder()
        defer {
            devices.forEach { $0.shutDown() }
            try? FileManager.default.removeItem(at: source)
        }
        let (a, b) = (devices[0], devices[1])
        let origin = origin(a)
        func expectIgnored(_ count: Int, line: Int = #line) async {
            await waitUntil("甲认出剪贴板上已经有了", line: line) { SyncTestLog.current.count(of: "already on the clipboard") == count }
        }
        let contents = [
            SyncClipContent(kind: .text, text: "一小段文字"), noise(200, 100),
            SyncClipContent(kind: .files, files: [try sparse("大文件.bin", 2 << 20, in: source)]),
        ]
        for (index, content) in contents.enumerated() {
            let fingerprint = try await a.copy(content)
            if content.kind == .files {
                await b.expect("出现卡片") { $0.offers.count == 1 }
            } else {
                await b.expect("收到") { $0.clipboard == fingerprint && $0.received.count == index * 2 + 1 }
            }
            let carried = try await b.capture(content, after: 3600)
            expectTrue(carried.publication.isSent)
            await expectIgnored(index * 2 + 1)
            // 历史里仍然写最初复制的那台设备。
            expectEqual(carried.publication.origin, origin)
            // 甲自己又从历史里粘贴了一条，没有发给别人，也被搬到了乙。
            let pasted = SyncClipContent(kind: .text, text: "从历史粘贴 \(index)")
            a.clipboard.withLock { $0 = SyncFingerprint.text(pasted.text!) }
            expectNil(try await b.capture(pasted).publication.origin)
            await expectIgnored(index * 2 + 2)
            // 真正的新复制照常能到，并且排在前面那几份后面。
            let next = try await b.copy("乙的新复制 \(index)")
            await a.expect("收到乙的新复制") { $0.clipboard == next }
            expectEqual(a.now.received.compactMap(text), (0...index).map { "乙的新复制 \($0)" })
            expectTrue(a.now.offers.isEmpty)
            expectTrue(a.now.transfers.isEmpty)
            let last = try await a.copy("甲的新复制 \(index)")
            await b.expect("甲的新复制") { $0.clipboard == last }
        }
    }

    /// 别的工具比我们快：内容已经到了乙，来源仍然要写甲，也不用再传一遍。
    private static func otherToolsDoNotChangeTheOrigin() async throws {
        func device(_ name: String) throws -> SyncTestDevice {
            try SyncTestDevice(name) {
                $0.sharesAddresses = false
                // 下面的「丙」不会应答，不能因此把它当成断线。
                $0.timing.probe = 60
            }
        }
        let (a, b) = (try device("甲"), try device("乙"))
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        cable.slowDown(to: 200 << 10)

        // 正在传的时候就搬到了：马上算收完，剩下的不用再传。
        let picture = noise(900, 700)
        let fingerprint = try await a.copy(picture)
        await b.expect("传到一半") { ($0.transfers.last?.completed ?? 0) > 0 }
        let (start, carried) = (SyncClock.now, cable.bytesCarried)
        expectEqual(try await b.capture(picture, after: 60).publication.origin, origin(a))
        await b.expect("算作收完") { $0.received.count == 1 && $0.transfers.last?.phase == .finished }
        expectEqual(b.now.received[0].origin, origin(a))
        expectEqual(b.now.received[0].fingerprint, fingerprint)
        expectTrue(SyncClock.now - start < 1)
        try await Task.sleep(for: .milliseconds(300))
        expectTrue(cable.bytesCarried - carried < picture.image!.data.count / 2, "剩下的不该再传")
        let next = try await b.copy("乙的新复制")
        await a.expect("收到乙的新复制") { $0.clipboard == next }
        expectEqual(a.now.received.count, 1)

        // 连消息都还没到，内容就先搬到了，被当成了乙自己的复制。
        let key = try SyncSpaceKey(recoveryCode: a.engine.recoveryCode!)
        var c = try await SyncRawPeer(to: b.endpoint, key: key)
        try c.send(.hello(SyncHello(device: c.identity.id, epoch: 1, keyID: key.keyID, purpose: .main, instance: "raw")), key: key)
        let record = SyncDeviceRecord(id: c.identity.id, name: "丙", renamedAt: 1, platform: .mac, publicKey: c.identity.publicKey, addedAt: 1)
        try c.send(.info(SyncInfo(devices: [record], removed: [], clock: nil, latest: nil)), key: key)
        await b.expect("丙连上了") { $0.status.devices.contains { $0.name == "丙" && $0.connection.isConnected } }
        let copiedAt = Int64(Date().timeIntervalSince1970 * 1000) - 500
        let early = noise(600, 400)
        let first = try await b.capture(early)
        expectTrue(first.publication.isSent)
        expectNil(first.publication.origin)
        try c.send(.clip(SyncClipEvent(
            id: SyncTimestamp(millis: copiedAt, counter: 0, device: c.identity.id), fingerprint: first.fingerprint,
            representations: [SyncRepresentation(type: "image/png", blob: SyncBlobReference(size: Int64(early.image!.data.count)))],
            source: .init(app: "截图")
        ), body: Data()), key: key)
        await b.expect("来源改成丙") { $0.received.last?.origin.deviceName == "丙" }
        expectEqual(b.now.received.last?.content.image, early.image)
        expectEqual(b.now.clipboard, first.fingerprint)
        // 之后再搬来一次，也知道是丙的。
        expectEqual(try await b.capture(early, after: 60).publication.origin, SyncClipOrigin(deviceID: c.identity.id, deviceName: "丙", application: "截图"))
    }

    // MARK: - 断线

    private static func missedCopyArrivesAfterReconnecting() async throws {
        let a = try SyncTestDevice("甲") { $0.sharesAddresses = false }
        let b = try SyncTestDevice("乙") { $0.sharesAddresses = false }
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])

        cable.cut()
        await a.expect("发现乙离线") { $0.status.devices.first?.connection.isConnected == false }
        try await a.copy("第一条")
        let last = try await a.copy("第二条")
        cable.restore()
        await b.expect("只补最近的一条") { $0.clipboard == last }
        expectEqual(b.now.received.map(text), ["第二条"])

        // 两边在断开期间各复制了一次：后复制的赢，两边一致。
        cable.cut()
        await b.expect("发现甲离线") { $0.status.devices.first?.connection.isConnected == false }
        try await a.copy("甲先复制")
        try await Task.sleep(for: .milliseconds(5))
        let newest = try await b.copy("乙后复制")
        cable.restore()
        await a.expect("换成较新的") { $0.clipboard == newest }
        await expectConnected([a, b])
        try await Task.sleep(for: .milliseconds(100))
        expectEqual(b.now.clipboard, newest)
        expectEqual(b.now.received.count, 1, "较旧的内容不该再送过来")

        // 重新连接很多次，同一条也只送一次。
        for _ in 0..<5 {
            cable.snap()
            await expectConnected([a, b])
        }
        expectEqual(a.now.received.count, 1)
    }

    /// 只同步新内容：加入之前复制的，一条也不传给新设备。
    private static func newDeviceGetsOnlyNewCopies() async throws {
        // 先有两台在用，不然复制了也没有人可发，引擎不会留着内容。
        let devices = try await space("甲", "乙")
        let (a, b, c) = (devices[0], devices[1], try SyncTestDevice("丙"))
        defer { [a, b, c].forEach { $0.shutDown() } }
        let old = try await a.copy("丙加入之前复制的")
        await b.expect("乙收到") { $0.clipboard == old }
        try await Task.sleep(for: .seconds(1))
        c.engine.start()
        try c.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        c.engine.connect(to: a.endpoint)
        await expectConnected([a, b, c])
        // 补发走的是同一条连接，等两次新的复制都到了，要补的早该到了。
        for text in ["加入之后的第一条", "加入之后的第二条"] {
            let copy = try await a.copy(text)
            await c.expect("收到\(text)") { $0.clipboard == copy }
        }
        expectEqual(c.now.received.map(text), ["加入之后的第一条", "加入之后的第二条"])
    }

    private static func silentConnectionIsReplaced() async throws {
        let a = try SyncTestDevice("甲") { $0.sharesAddresses = false }
        let b = try SyncTestDevice("乙") { $0.sharesAddresses = false }
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        // 拔掉网线那种断法：系统不会告诉任何一方。
        cable.freeze()
        await b.expect("靠心跳发现断线") { $0.status.devices.first?.connection.isConnected == false }
        await a.expect("另一边也发现") { $0.status.devices.first?.connection.isConnected == false }
        cable.restore()
        await expectConnected([a, b])
        let fingerprint = try await a.copy("恢复之后")
        await b.expect("照常收到") { $0.clipboard == fingerprint }
    }

    /// 旧的连接不通了，但网络是好的：先另拨一条换上，不用干等到确认断线。
    private static func quietConnectionIsReplacedBeforeGivingUp() async throws {
        func device(_ name: String) throws -> SyncTestDevice {
            try SyncTestDevice(name) {
                $0.sharesAddresses = false
                $0.timing.probe = 60
                $0.timing.doubt = 0.5
            }
        }
        let (a, b) = (try device("甲"), try device("乙"))
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        let cable = try await SyncTestCable(to: a.endpoint)
        defer { cable.close() }
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.connect(to: cable.endpoint)
        await expectConnected([a, b])
        await expectSettled([a, b])
        let before = SyncTestLog.current.count(of: "connected #")
        cable.freeze()
        try await Task.sleep(for: .seconds(1.5))
        cable.restore()
        await waitUntil("两边都换上新的连接") { SyncTestLog.current.count(of: "connected #") >= before + 2 }
        let fingerprint = try await a.copy("换了连接之后")
        await b.expect("照常收到") { $0.clipboard == fingerprint }
    }

    /// 一块内容要传好几秒的慢线路：只要还在传，哪一边都不能当成断线，否则会断开重来，永远传不完。
    private static func slowLineIsNotMistakenForALostOne() async throws {
        let source = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("截图.png")
        let content = try write(2 * SyncProtocol.chunkSize + 5000, to: file)
        // 走单独的连接，或者开不了那条连接、只能和小消息挤在一起；由拨号的一方发，或者由接听的一方发。
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (names, hasOwnLink, callerSends) in [("甲乙", true, true), ("丙丁", true, false), ("戊己", false, true), ("庚辛", false, false)] {
                group.addTask {
                    let devices = try names.map { name in
                        try SyncTestDevice(String(name)) {
                            $0.sharesAddresses = false
                            // 都比传一块要用的时间短一点；再短的话，构建机器一忙就会误判。
                            $0.timing.bulkIdle = 4
                            $0.timing.probe = 4
                            $0.timing.bulkPatience = hasOwnLink ? 15 : 0.1
                        }
                    }
                    defer { devices.forEach { $0.shutDown() } }
                    let (host, caller) = (devices[0], devices[1])
                    await host.createSpace()
                    let cable = try await SyncTestCable(to: host.endpoint)
                    defer { cable.close() }
                    cable.slowDown(to: 56 << 10)
                    try caller.engine.joinSpace(recoveryCode: host.engine.recoveryCode!)
                    caller.engine.connect(to: cable.endpoint)
                    await expectConnected(devices)
                    await expectSettled(devices)
                    if !hasOwnLink { cable.slowDown(to: 56 << 10, redials: false) }
                    func closed() -> Int { names.reduce(0) { $0 + SyncTestLog.current.count(of: "\($1)  closed #") } }
                    let before = closed()
                    let (from, to) = callerSends ? (caller, host) : (host, caller)
                    let fingerprint = try await from.copy(SyncClipContent(kind: .files, files: [file]))
                    await to.expect("在慢线路上传完", within: 30) { $0.clipboard == fingerprint }
                    expectEqual(try Data(contentsOf: to.now.received[0].content.files[0]), content)
                    expectEqual(closed(), before, "\(names)：还在传的连接被断开了")
                }
            }
            try await group.waitForAll()
        }
    }

    /// 线路被大内容占满时，传消息的连接会很久没有回音。内容还在收，就不算离线，也不用另拨一条来抢线路。
    private static func busyLineIsNotMistakenForALostOne() async throws {
        let source = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: source) }
        let file = source.appendingPathComponent("截图.png")
        _ = try write(2 * SyncProtocol.chunkSize + 5000, to: file)
        let devices = try ["甲", "乙"].map {
            try SyncTestDevice($0) {
                $0.sharesAddresses = false
                $0.timing.doubt = 1.5
                $0.timing.probe = 3
                $0.timing.bulkPatience = 15
            }
        }
        defer { devices.forEach { $0.shutDown() } }
        let (host, caller) = (devices[0], devices[1])
        await host.createSpace()
        let cable = try await SyncTestCable(to: host.endpoint)
        defer { cable.close() }
        cable.slowDown(to: 80 << 10)
        try caller.engine.joinSpace(recoveryCode: host.engine.recoveryCode!)
        caller.engine.connect(to: cable.endpoint)
        await expectConnected(devices)
        await expectSettled(devices)
        func changes() -> Int { ["connected #", "closed #"].reduce(0) { $0 + SyncTestLog.current.count(of: $1) } }
        let (before, carried) = (changes(), cable.bytesCarried)
        let fingerprint = try await host.copy(SyncClipContent(kind: .files, files: [file]))
        await waitUntil("开始传内容") { cable.bytesCarried > carried + 60_000 }
        cable.freezeOldest()
        await caller.expect("照常收完", within: 20) { $0.clipboard == fingerprint }
        expectEqual(changes(), before, "内容还在传，却当成断线重新连接了")
    }

    private static func simultaneousDialingKeepsOneConnection() async throws {
        // 两台同时开机，互相拨通。两边要留下同一条，否则各自关掉对方留的那条，又得重来。
        let pair = try await space("早", "晚") { $0.port = SyncTestDevice.freePort() }
        for round in 1...5 {
            pair.forEach { $0.engine.stop() }
            let before = pair.map { SyncTestLog.current.count(of: "\($0.name)  connected #") }
            pair.forEach { $0.engine.start() }
            await waitUntil("第 \(round) 次同时开机后连上") {
                zip(pair, before).allSatisfy { SyncTestLog.current.count(of: "\($0.name)  connected #") > $1 }
            }
            await expectSettled(pair)
            for (device, count) in zip(pair, before) {
                expectTrue(SyncTestLog.current.count(of: "\(device.name)  connected #") - count <= 2, "连接换来换去")
            }
        }
        pair.forEach { $0.shutDown() }

        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        for round in 1...4 {
            // 网络恢复、同时唤醒时，每一台都会立刻拨所有人。
            devices.forEach { $0.engine.refreshConnections() }
            try await Task.sleep(for: .milliseconds(round * 30))
            await expectConnected(devices)
        }
        await expectSettled(devices)
        try await Task.sleep(for: .milliseconds(1000))
        expectTrue(devices.allSatisfy { $0.engine.openLinkCount == 2 }, "连接应当稳定下来")
        await expectConnected(devices)
        let fingerprint = try await devices[2].copy("稳定之后")
        for device in devices { await device.expect("收到") { $0.clipboard == fingerprint } }
    }

    /// 端口一直被别的程序占着时换一个；关掉同步又马上打开时要用回原来的端口。
    private static func occupiedPortIsReplaced() async throws {
        let cable = try await SyncTestCable(to: SyncEndpoint(host: "127.0.0.1", port: 1))
        defer { cable.close() }
        let a = try SyncTestDevice("甲") { $0.port = cable.endpoint.port }
        let b = try SyncTestDevice("乙") { $0.port = SyncTestDevice.freePort() }
        defer { [a, b].forEach { $0.shutDown() } }
        await a.createSpace()
        expectTrue(a.status.port != cable.endpoint.port)
        try b.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        b.engine.start()
        b.engine.connect(to: a.endpoint)
        await expectConnected([a, b])
        for _ in 1...3 {
            b.engine.stop()
            // 状态晚一步才读到，不等的话下面看到的可能还是关掉之前的端口。
            await b.expect("停止监听") { $0.status.port == nil }
            b.engine.start()
            await b.expect("重新监听") { $0.status.port != nil }
            expectEqual(b.status.port, b.configuration.port)
            await expectConnected([a, b])
        }
    }

    // MARK: - 名单和钥匙

    private static func removedDeviceLosesAccess() async throws {
        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b, c) = (devices[0], devices[1], devices[2])
        let oldCode = a.engine.recoveryCode!
        a.engine.remove(device: c.status.deviceID)
        await c.expect("得知自己被移除") { !$0.status.isConfigured && $0.status.issues == [.removed] }
        expectNil(c.engine.recoveryCode)
        await waitUntil("甲、乙换成新钥匙") { a.engine.recoveryCode == b.engine.recoveryCode && a.engine.recoveryCode != oldCode }
        await expectConnected([a, b])
        expectEqual(a.status.devices.map(\.name), ["乙"])
        await b.expect("乙的名单也更新") { $0.status.devices.map(\.name) == ["甲"] }
        let fingerprint = try await b.copy("只有两台能看到")
        await a.expect("收到") { $0.clipboard == fingerprint }
        expectTrue(c.now.received.isEmpty)

        // 旧恢复码作废。
        try c.engine.joinSpace(recoveryCode: oldCode)
        c.engine.connect(to: a.endpoint)
        await c.expect("提示恢复码已更换") { !$0.status.isConfigured && $0.status.issues == [.outdatedCode] }
        // 用新恢复码可以重新加入。
        try c.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
        c.engine.connect(to: a.endpoint)
        await expectConnected(devices)
        await c.expect("提示消失") { $0.status.issues.isEmpty }
    }

    private static func offlineDevicesLearnAboutRemoval() async throws {
        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b, c) = (devices[0], devices[1], devices[2])
        let oldCode = a.engine.recoveryCode!
        // 甲移除丙的时候，乙不在线。
        b.engine.stop()
        await a.expect("乙离线") { $0.status.devices.first { $0.name == "乙" }?.connection.isConnected == false }
        c.engine.stop()
        await a.expect("丙离线") { $0.status.devices.first { $0.name == "丙" }?.connection.isConnected == false }
        a.engine.remove(device: c.status.deviceID)
        await a.expect("名单更新") { $0.status.devices.map(\.name) == ["乙"] }
        a.engine.stop()

        // 丙换了身份，拿旧恢复码找到还不知情的乙。这时乙无从分辨，但甲一回来就要把它请出去。
        try await b.restart()
        let impostor = try SyncTestDevice("丙换了身份")
        defer { impostor.shutDown() }
        try impostor.engine.joinSpace(recoveryCode: oldCode)
        impostor.engine.connect(to: b.endpoint)
        await expectConnected([b, impostor])
        try await a.restart()
        a.engine.connect(to: b.endpoint)
        await expectConnected([a, b])
        await waitUntil("乙拿到新钥匙") { b.engine.recoveryCode == a.engine.recoveryCode }
        await impostor.expect("被请出去") { !$0.status.isConfigured && $0.status.issues == [.removed] }
        for device in [a, b] { expectEqual(device.status.devices.count, 1, "\(device.name) 的名单里多了设备") }

        // 丙一直不知道自己被移除，上线后马上得知。
        try await c.restart()
        c.engine.connect(to: a.endpoint)
        await c.expect("得知自己被移除") { !$0.status.isConfigured && $0.status.issues == [.removed] }
    }

    private static func concurrentRemovalsConverge() async throws {
        let devices = try await space("甲", "乙", "丙", "丁")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b, c, d) = (devices[0], devices[1], devices[2], devices[3])
        // 甲、乙互相看不见的时候，一个移除了丙，一个移除了丁。
        b.engine.stop()
        await a.expect("乙离线") { $0.status.devices.first { $0.name == "乙" }?.connection.isConnected == false }
        a.engine.remove(device: c.status.deviceID)
        await a.expect("甲移除了丙") { $0.status.devices.count == 2 }
        a.engine.stop()
        d.engine.stop()
        try await b.restart()
        b.engine.remove(device: d.status.deviceID)
        await b.expect("乙移除了丁") { $0.status.devices.count == 2 }
        try await a.restart()
        a.engine.connect(to: b.endpoint)
        await waitUntil("名单和钥匙都一致") {
            a.status.devices.map(\.name) == ["乙"] && b.status.devices.map(\.name) == ["甲"] && a.engine.recoveryCode == b.engine.recoveryCode
        }
        await expectConnected([a, b])
        // 第三代钥匙可能已经发给了其中一方还信任着的设备，所以必须再换到第四代。
        expectTrue(SyncTestLog.current.contains("changing key after epoch 3"), "被移除的设备还拿着现在的钥匙")
        let fingerprint = try await a.copy("只剩两台")
        await b.expect("收到") { $0.clipboard == fingerprint }
        try await d.restart()
        d.engine.connect(to: a.endpoint)
        await d.expect("丁也得知自己被移除") { !$0.status.isConfigured }
    }

    /// 换过很多次钥匙以后，旧的只留最近几把：每次握手都要逐把试。
    private static func retiredKeysAreLimited() async throws {
        struct Stored: Codable {
            struct Retired: Codable { var seed: Data; var retiredAt: Int64 }
            var deviceID: String, privateKey: Data, seed: Data?, retired: [Retired]
        }
        let devices = try await space("甲", "乙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b) = (devices[0], devices[1])
        func stored() throws -> Stored { try JSONDecoder().decode(Stored.self, from: a.secrets.read()!) }
        a.engine.stop()
        var secrets = try stored()
        let current = secrets.seed!
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        secrets.retired = (0..<20).map { .init(seed: SyncSpaceKey().seed, retiredAt: now - Int64($0) * 1000) }
        try a.secrets.write(JSONEncoder().encode(secrets))
        try await a.restart()
        a.engine.remove(device: b.status.deviceID)
        await a.expect("名单更新") { $0.status.devices.isEmpty }
        let kept = try stored().retired.map(\.seed)
        expectEqual(kept, [current] + secrets.retired.prefix(15).map(\.seed))
        // 刚换掉的那把还认得，乙才能得知自己被移除。
        b.engine.connect(to: a.endpoint)
        await b.expect("得知自己被移除") { !$0.status.isConfigured && $0.status.issues == [.removed] }
    }

    private static func leavingForgetsEverything() async throws {
        let devices = try await space("甲", "乙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b) = (devices[0], devices[1])
        let (oldID, code) = (b.status.deviceID, a.engine.recoveryCode!)
        b.engine.leaveSpace()
        await b.expect("已退出") { !$0.status.isConfigured && $0.status.devices.isEmpty && $0.status.issues.isEmpty }
        await a.expect("名单里没有它了") { $0.status.devices.isEmpty && $0.notices.contains(.deviceLeft(name: "乙")) }
        expectEqual(a.engine.recoveryCode, code, "主动退出不需要换钥匙")
        expectNil(b.engine.recoveryCode)
        try b.engine.joinSpace(recoveryCode: code)
        b.engine.connect(to: a.endpoint)
        await expectConnected(devices)
        expectTrue(b.status.deviceID != oldID, "重新加入时是一台新设备")
        await a.expect("提示加入") { $0.notices.contains(.deviceJoined(name: "乙")) }
    }

    private static func clonedIdentityIsReplaced() async throws {
        let devices = try await space("甲", "乙")
        let (a, b) = (devices[0], devices[1])
        defer { devices.forEach { $0.shutDown() } }
        await waitUntil("名单已经存盘") { a.hasSaved("乙") }
        // 整个用户目录连同钥匙串被搬到了另一台电脑。
        let moved = try SyncTestDevice("迁移到新电脑", copyOf: a) { $0.host = "另一块主板" }
        // 虚拟机快照之类，连主板编号都一样。
        let clone = try SyncTestDevice("克隆", copyOf: a)
        defer { [moved, clone].forEach { $0.shutDown() } }
        await moved.start()
        await expectConnected([a, b, moved])
        expectEqual(moved.status.deviceName, "迁移到新电脑")
        await clone.start()
        clone.engine.connect(to: a.endpoint)
        await expectConnected([a, b, moved, clone])
        expectEqual(Set([a, b, moved, clone].map(\.status.deviceID)).count, 4)
    }

    /// 系统一时存不了钥匙：照常同步，告诉用户，并一直重试到存好为止。
    private static func keysThatCannotBeSavedAreRetried() async throws {
        let (a, b, c) = (try SyncTestDevice("甲"), try SyncTestDevice("乙"), try SyncTestDevice("丙"))
        defer { [a, b, c].forEach { $0.shutDown() } }
        a.secrets.isReadOnly = true
        await a.createSpace()
        await a.expect("提示没有存好") { $0.status.issues == [.cannotSave] }
        for device in [b, c] {
            try device.engine.joinSpace(recoveryCode: a.engine.recoveryCode!)
            device.engine.connect(to: a.endpoint)
        }
        await expectConnected([a, b, c])
        a.secrets.isReadOnly = false
        await a.expect("存好以后提示消失") { $0.status.issues.isEmpty }
        try await a.restart()
        await expectConnected([a, b, c])

        // 换钥匙时乙存不进去。它重启后手里还是旧钥匙，要能重新领到新的。
        await waitUntil("乙记下了甲的新地址") { b.hasSaved("\(a.status.port!)") }
        b.secrets.isReadOnly = true
        a.engine.remove(device: c.status.deviceID)
        await waitUntil("乙换成新钥匙") { b.status.devices.count == 1 && b.engine.recoveryCode == a.engine.recoveryCode }
        await b.expect("提示没有存好") { $0.status.issues == [.cannotSave] }
        try await b.restart()
        await waitUntil("乙重新领到新钥匙") { b.engine.recoveryCode == a.engine.recoveryCode }
        await expectConnected([a, b])

        // 退出同步也要存进去，否则重启后又回来了。
        b.engine.leaveSpace()
        await b.expect("退出了，但没有存好") { !$0.status.isConfigured && $0.status.issues == [.cannotSave] }
        b.secrets.isReadOnly = false
        await b.expect("存好以后提示消失") { $0.status.issues.isEmpty }
        try await b.restart()
        expectEqual(b.status.isConfigured, false)
    }

    // MARK: - 开关与繁忙

    private static func sendingAndReceivingCanBeTurnedOff() async throws {
        let devices = try await space("甲", "乙")
        defer { devices.forEach { $0.shutDown() } }
        let (a, b) = (devices[0], devices[1])
        a.engine.update(preferences: SyncPreferences(sends: false))
        try await a.copy("不该发出去")
        b.engine.update(preferences: SyncPreferences(receives: false))
        a.engine.update(preferences: SyncPreferences())
        try await a.copy("乙不接收")
        await waitUntil("乙看到了，但是没有接收") { SyncTestLog.current.contains("receiving is off") }
        let fingerprint = try await b.copy("乙仍然可以发送")
        await a.expect("收到") { $0.clipboard == fingerprint }
        b.engine.update(preferences: SyncPreferences())
        try await a.copy("恢复之后")
        await b.expect("收到") { $0.received.count == 1 }
        expectEqual(text(b.now.received[0]), "恢复之后")

        // 关闭以后其他设备立刻知道；再打开自动连回来。
        b.engine.stop()
        await a.expect("乙离线") { $0.status.devices.first?.connection.isConnected == false }
        b.engine.start()
        await expectConnected(devices)
    }

    /// 三台设备同时乱复制一通，停手后剪贴板一致，而且不再有任何自动发送。
    private static func busyDevicesConverge() async throws {
        let devices = try await space("甲", "乙", "丙")
        defer { devices.forEach { $0.shutDown() } }
        await expectSettled(devices)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, device) in devices.enumerated() {
                group.addTask {
                    for step in 0..<35 {
                        try await device.copy("\(index)-\(step)-" + String(repeating: "字", count: Int.random(in: 1...3000)))
                        try await Task.sleep(for: .milliseconds(Int.random(in: 0...12)))
                    }
                }
            }
            try await group.waitForAll()
        }
        await waitUntil("三块剪贴板一致") { Set(devices.map { $0.now.clipboard }).count == 1 }
        // 每条都到了每一台，没有重复也没有遗漏。
        await waitUntil("历史完整") { devices.allSatisfy { $0.now.received.count == 70 } }
        for device in devices { expectEqual(Set(device.now.received.map(\.id)).count, 70) }
        try await Task.sleep(for: .milliseconds(300))
        expectTrue(devices.allSatisfy { $0.now.received.count == 70 }, "停手后还在互相发送")
    }
}
