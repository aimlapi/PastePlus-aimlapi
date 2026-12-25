import Foundation
import PastePlusSync

/// Windows 版的同步核心，跑在单独的进程里，用逐行的 JSON 操控。见 windows/tools/PastePlus.SyncPeer。
final class SyncWindowsPeer: @unchecked Sendable {
    struct Device: Decodable { let id, name, platform, direct: String; let color: Int; let isConnected: Bool }

    /// 各种事件共用一个类型，没有的字段就是空的。
    struct Event: Decodable {
        let event: String
        var id, name, text, state, digits, phase, fingerprint, kind, url, imageType, application, applicationID, reason: String?
        var html, rtf, native, image: Data?
        var isConfigured, isCurrent, isSent, isDirect: Bool?
        var port: UInt16?
        var color: Int?
        var issues, files: [String]?
        var devices: [Device]?
        var size, completed, memory: Int64?
        var links, collections: Int?
    }

    struct Snapshot {
        var status: Event?
        var pairing: Event?
        var clips: [Event] = []
        var clipboard: String?
        var offers: [Event] = []
        var transfers: [Event] = []
        var deliveries: [Event] = []
        /// 对命令的答复，按收到的顺序。
        var replies: [Event] = []

        func isConnected(to id: String) -> Bool { status?.devices?.contains { $0.id == id && $0.isConnected } ?? false }
    }

    let name: String
    let directory: URL
    private let process = Process()
    private let input = Pipe()
    private let lock = NSLock()
    private var snapshot = Snapshot()

    /// - Parameter program: 编译好的 `PastePlus.SyncPeer.dll`。
    init(_ name: String, program: String, sharesAddresses: Bool = true, automaticLimit: Int64 = 1 << 30) throws {
        self.name = name
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("pasteplus-sync-peer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["dotnet", program]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let log = SyncTestLog.current
        let reader = Thread { [weak self] in
            var buffer = Data()
            while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
                buffer.append(data)
                while let end = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<end]
                    buffer.removeSubrange(...end)
                    guard let event = try? JSONDecoder().decode(Event.self, from: line) else {
                        log.add("\(name)  \(String(decoding: line, as: UTF8.self))")
                        continue
                    }
                    if event.event == "log" { log.add("\(name)  \(event.text ?? "")") } else { self?.handle(event) }
                }
            }
        }
        reader.start()
        run("open", ["directory": directory.path, "name": name, "sharesAddresses": sharesAddresses, "limit": automaticLimit])
    }

    private func handle(_ event: Event) {
        lock.withLock {
            switch event.event {
            case "status": snapshot.status = event
            case "pairing": snapshot.pairing = event
            case "offer": snapshot.offers.append(event)
            case "transfer": snapshot.transfers.append(event)
            case "delivery": snapshot.deliveries.append(event)
            case "clip":
                snapshot.clips.append(event)
                if event.isCurrent == true { snapshot.clipboard = event.fingerprint }
            case "copied":
                snapshot.clipboard = event.fingerprint
                snapshot.replies.append(event)
            default: snapshot.replies.append(event)
            }
        }
    }

    func run(_ command: String, _ arguments: [String: Any] = [:]) {
        var line = arguments
        line["do"] = command
        input.fileHandleForWriting.write(try! JSONSerialization.data(withJSONObject: line) + Data("\n".utf8))
    }

    /// 执行一条有答复的命令。
    func ask(_ command: String, _ arguments: [String: Any] = [:], line: Int = #line) async -> Event {
        let count = now.replies.count
        run(command, arguments)
        await expect("答复 \(command)", line: line) { $0.replies.count > count }
        let reply = now.replies[count]
        if reply.event == "failed" { SyncTestLog.current.fail("\(name)：\(command) 失败：\(reply.reason ?? "")") }
        return reply
    }

    var now: Snapshot { lock.withLock { snapshot } }
    var id: String { now.status?.id ?? "" }
    var endpoint: SyncEndpoint { SyncEndpoint(host: "127.0.0.1", port: now.status?.port ?? 0) }

    func expect(_ what: String, within limit: TimeInterval = 15, line: Int = #line, _ condition: (Snapshot) -> Bool) async {
        await waitUntil("\(name)：\(what)", within: limit, line: line) { condition(self.now) }
    }

    @discardableResult
    func copy(_ content: [String: Any]) async -> String { await ask("copy", content).fingerprint! }

    @discardableResult
    func copy(_ text: String) async -> String { await copy(["kind": "text", "text": text]) }

    func shutDown() {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        try? FileManager.default.removeItem(at: directory)
    }
}

/// macOS 版与 Windows 版的同步核心真实对连。需要 .NET，由 Scripts/test-sync-interop.sh 运行，不在日常测试里。
enum SyncInteropTests {
    static func runAll(program: String) async throws {
        let wanted = CommandLine.arguments.firstIndex(of: "--sync-interop").map { CommandLine.arguments[($0 + 2)...] } ?? []
        try await withThrowingTaskGroup(of: String.self) { group in
            for (name, test) in tests where wanted.isEmpty || wanted.contains(name) {
                group.addTask {
                    let start = SyncClock.now
                    let result = try await SyncTestLog.$current.withValue(SyncTestLog()) { try await test(program) }
                    return "\(name): \(result) (\(String(format: "%.1f", SyncClock.now - start)) s)"
                }
            }
            for try await line in group { print(line) }
        }
        if wanted.isEmpty || wanted.contains("speed") {
            for toPC in [true, false] {
                print(try await SyncTestLog.$current.withValue(SyncTestLog()) { try await speed(program, toPC: toPC) })
            }
        }
        print("Sync interop checks passed")
    }

    private static let tests: [(String, @Sendable (String) async throws -> String)] = [
        ("pairing", pairingWorksBothWays),
        ("content", contentArrivesIntact),
        ("files", filesArriveIntact),
        ("interrupted transfer", transfersContinueAfterDisconnecting),
        ("dialing", simultaneousDialingSettles),
        ("busy", busyDevicesConverge),
        ("removal", removalChangesTheKeyEverywhere),
        ("large content", largeContentWaitsForTheUser),
        ("delivery", deliveriesWorkBothWays),
    ]

    private static func space(_ program: String, sharesAddresses: Bool = true, limit: Int64 = 1 << 30) async throws -> (SyncTestDevice, SyncWindowsPeer) {
        let mac = try SyncTestDevice("Mac") {
            $0.sharesAddresses = sharesAddresses
            $0.preferences.automaticLimit = limit
        }
        let pc = try SyncWindowsPeer("PC", program: program, sharesAddresses: sharesAddresses, automaticLimit: limit)
        await mac.createSpace()
        await pc.expect("启动") { $0.status?.id != nil }
        pc.run("join", ["code": mac.engine.recoveryCode!])
        return (mac, pc)
    }

    private static func expectConnected(_ mac: SyncTestDevice, _ pc: SyncWindowsPeer, line: Int = #line) async {
        await waitUntil("\(mac.name) 与 \(pc.name) 互相连上", line: line) {
            pc.now.isConnected(to: mac.status.deviceID) && mac.status.devices.contains { $0.id == pc.id && $0.connection.isConnected }
        }
    }

    private static func connected(_ program: String, limit: Int64 = 1 << 30) async throws -> (SyncTestDevice, SyncWindowsPeer) {
        let (mac, pc) = try await space(program, limit: limit)
        pc.run("connect", ["port": Int(mac.endpoint.port)])
        await expectConnected(mac, pc)
        return (mac, pc)
    }

    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pasteplus-sync-interop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func write(_ size: Int, to url: URL) throws {
        var data = Data(count: size)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, size) }
        try data.write(to: url)
    }

    private static func isSame(_ a: String, _ b: String) -> Bool { FileManager.default.contentsEqual(atPath: a, andPath: b) }

    // MARK: - 指定发给一台设备

    private static func deliveriesWorkBothWays(_ program: String) async throws -> String {
        let (mac, pc) = try await connected(program, limit: 1 << 20)
        let source = try folder()
        defer {
            mac.shutDown()
            pc.shutDown()
            try? FileManager.default.removeItem(at: source)
        }
        let onMac = try await mac.copy("Mac 上的")
        await pc.expect("先同步一份") { $0.clipboard == onMac }
        await mac.expect("PC 可以接收") { $0.status.devices.first?.takesDeliveries == true }
        await pc.expect("Mac 可以接收") { $0.status?.devices?.first?.direct == "Ready" }

        // 文字，以及超过自动接收上限的文件：直接收下，不再问。
        let file = source.appendingPathComponent("影片 é.bin")
        try write(30 << 20, to: file)
        let texts = ["从 Mac 发来的 🍎", "从 PC 发来的 🪟"]
        try mac.deliver(SyncClipContent(kind: .text, text: texts[0]), to: pc.id)
        await pc.expect("收到文字") { $0.clips.last?.text == texts[0] && $0.clips.last?.isDirect == true && $0.clips.last?.isCurrent == true }
        await mac.expect("得知送到") { $0.deliveries.last?.phase == .delivered }
        try mac.deliver(SyncClipContent(kind: .files, files: [file]), to: pc.id)
        await pc.expect("收到文件") { $0.clips.last?.files?.count == 1 }
        expectTrue(isSame(file.path, pc.now.clips.last!.files![0]))
        await mac.expect("得知送到") { $0.deliveries.last?.phase == .delivered && $0.deliveries.last?.completed == 30 << 20 }

        func deliver(_ content: [String: Any]) -> String {
            let token = UUID().uuidString.lowercased()
            pc.run("deliver", content.merging(["to": mac.status.deviceID, "token": token]) { $1 })
            return token
        }
        var token = deliver(["kind": "text", "text": texts[1]])
        await mac.expect("收到文字") { $0.received.last?.content.text == texts[1] && $0.received.last?.isDirect == true }
        await pc.expect("得知送到") { $0.deliveries.last?.id == token && $0.deliveries.last?.phase == "Delivered" }
        token = deliver(["kind": "files", "files": [file.path]])
        await mac.expect("收到文件") { $0.received.last?.content.files.count == 1 }
        expectTrue(isSame(file.path, mac.now.received.last!.content.files[0].path))
        await pc.expect("得知送到") { $0.deliveries.last?.id == token && $0.deliveries.last?.phase == "Delivered" && $0.deliveries.last?.completed == 30 << 20 }
        expectTrue(mac.now.offers.isEmpty && pc.now.offers.isEmpty)

        // 关了接收，对方看得出来，也会婉拒。
        pc.run("receives", ["on": false])
        await mac.expect("看得出它关了接收") { $0.status.devices.first?.direct == .off }
        try mac.deliver(SyncClipContent(kind: .text, text: "请收下"), to: pc.id)
        await mac.expect("被婉拒") { $0.deliveries.last?.phase == .declined }
        mac.engine.update(preferences: .init(receives: false))
        await pc.expect("看得出它关了接收") { $0.status?.devices?.first?.direct == "Off" }
        _ = deliver(["kind": "text", "text": "请收下"])
        await pc.expect("被婉拒") { $0.deliveries.last?.phase == "Declined" }
        pc.run("receives", ["on": true])
        mac.engine.update(preferences: .init())
        await mac.expect("又可以发了") { $0.status.devices.first?.takesDeliveries == true }
        await pc.expect("又可以发了") { $0.status?.devices?.first?.direct == "Ready" }

        // 两边的发送方和接收方各取消一次；原文件没了要说明原因。
        let big = source.appendingPathComponent("很大.bin")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        try FileHandle(forWritingTo: big).truncate(atOffset: 3 << 30)
        var sent = try mac.deliver(SyncClipContent(kind: .files, files: [big]), to: pc.id)
        await pc.expect("开始收") { $0.transfers.last?.phase == "Running" && $0.transfers.last?.completed ?? 0 > 0 }
        mac.engine.cancelDelivery(sent)
        await pc.expect("停下") { $0.transfers.last?.phase == "Cancelled" }
        sent = try mac.deliver(SyncClipContent(kind: .files, files: [big]), to: pc.id)
        await pc.expect("又开始收") { $0.transfers.last?.phase == "Running" && $0.transfers.last?.completed ?? 0 > 0 }
        pc.run("cancel", ["id": pc.now.transfers.last!.id!])
        await mac.expect("得知对方不要") { $0.deliveries.last?.phase == .cancelledByPeer }
        token = deliver(["kind": "files", "files": [big.path]])
        await mac.expect("开始收") { $0.transfers.last.map { $0.phase == .running && $0.completed > 0 } ?? false }
        pc.run("cancelDelivery", ["token": token])
        await mac.expect("停下") { $0.transfers.last?.phase == .cancelled }
        _ = deliver(["kind": "files", "files": [big.path]])
        await mac.expect("又开始收") { $0.transfers.last.map { $0.phase == .running && $0.completed > 0 } ?? false }
        try FileManager.default.removeItem(at: big)
        await pc.expect("说明原因") { $0.deliveries.last?.phase == "Failed" && $0.deliveries.last?.reason == "SourceUnavailable" }
        return "ok"
    }

    // MARK: - 配对

    private static func pairingWorksBothWays(_ program: String) async throws -> String {
        for hostIsMac in [true, false] {
            let mac = try SyncTestDevice("Mac")
            let pc = try SyncWindowsPeer("PC", program: program)
            defer {
                mac.shutDown()
                pc.shutDown()
            }
            await mac.start()
            await pc.expect("启动") { $0.status?.id != nil }
            if hostIsMac {
                await mac.createSpace()
                mac.engine.openPairingWindow()
                await mac.expect("等待配对") { if case .hosting = $0.pairing { true } else { false } }
                pc.run("pair", ["port": Int(mac.endpoint.port)])
            } else {
                pc.run("create")
                await pc.expect("建好空间") { $0.status?.isConfigured == true && $0.status?.port != nil }
                pc.run("openWindow")
                await pc.expect("等待配对") { $0.pairing?.state == "Hosting" }
                mac.engine.pair(at: pc.endpoint)
            }
            await pc.expect("显示数字") { $0.pairing?.digits != nil }
            await mac.expect("显示同样的数字") {
                if case let .verifying(digits, name, platform, _) = $0.pairing {
                    digits == pc.now.pairing?.digits && name == "PC" && platform == .windows
                } else { false }
            }
            expectEqual(pc.now.pairing?.name, "Mac")
            mac.engine.confirmPairing(matches: true)
            pc.run("confirm")
            await expectConnected(mac, pc)
            await mac.expect("提示完成") { $0.pairing == .finished(deviceName: "PC") }
            await pc.expect("提示完成") { $0.pairing?.state == "Finished" && $0.pairing?.name == "Mac" }
            expectEqual(await pc.ask("code").text, mac.engine.recoveryCode)
            expectEqual(mac.status.devices.first?.platform, .windows)
            expectEqual(pc.now.status?.devices?.first?.platform.lowercased(), "mac")

            // 两边各重启一次，不用再配对。
            pc.run("restart")
            await mac.expect("PC 离线") { $0.status.devices.first?.connection.isConnected == false }
            await expectConnected(mac, pc)
            // 测试里每次重启都换端口。两边手里都只剩旧端口的话，谁也找不到谁。
            await waitUntil("Mac 记下了 PC 的新端口") { mac.hasSaved("\(pc.endpoint.port)") }
            try await mac.restart()
            await expectConnected(mac, pc)
        }
        return "ok"
    }

    // MARK: - 内容

    private static func contentArrivesIntact(_ program: String) async throws -> String {
        let (mac, pc) = try await connected(program)
        defer {
            mac.shutDown()
            pc.shutDown()
        }
        var delays: [[TimeInterval]] = [[], []]
        for index in 0..<40 {
            let start = SyncClock.now
            if index % 2 == 0 {
                let fingerprint = try await mac.copy("第 \(index) 次复制 🍎")
                await pc.expect("收到第 \(index) 次") { $0.clipboard == fingerprint && $0.clips.last?.text == "第 \(index) 次复制 🍎" }
            } else {
                let fingerprint = await pc.copy("第 \(index) 次复制 🪟")
                await mac.expect("收到第 \(index) 次") { $0.clipboard == fingerprint && $0.received.last?.content.text == "第 \(index) 次复制 🪟" }
            }
            delays[index % 2].append(SyncClock.now - start)
        }
        expectEqual(pc.now.clips.last?.name, "Mac")
        expectEqual(pc.now.clips.last?.application, "测试应用")
        expectEqual(pc.now.clips.last?.applicationID, "com.example.test")
        expectNil(mac.now.received.last?.origin.applicationID)
        expectEqual(mac.now.received.last?.origin.application, "测试应用")

        // 富文本各种格式都要在；私有格式只在相同系统之间发送。
        let html = Data("<b>加粗</b> 和链接".utf8), rtf = Data(#"{\rtf1 hello}"#.utf8)
        var fingerprint = try await mac.copy(SyncClipContent(kind: .text, text: "加粗 和链接", html: html, rtf: rtf, url: "https://example.com/?q=1", native: Data([1, 2])))
        await pc.expect("收到富文本") { $0.clipboard == fingerprint }
        let onPC = pc.now.clips.last!
        expectEqual([onPC.html, onPC.rtf, onPC.native], [html, rtf, nil])
        expectEqual([onPC.text, onPC.url], ["加粗 和链接", "https://example.com/?q=1"])
        fingerprint = await pc.copy([
            "kind": "text", "text": "Windows 的富文本", "html": html.base64EncodedString(), "rtf": rtf.base64EncodedString(),
            "url": "https://example.com/", "native": Data([3]).base64EncodedString(),
        ])
        await mac.expect("收到富文本") { $0.clipboard == fingerprint }
        let onMac = mac.now.received.last!.content
        expectEqual([onMac.html, onMac.rtf, onMac.native], [html, rtf, nil])
        expectEqual([onMac.text, onMac.url], ["Windows 的富文本", "https://example.com/"])

        // 刚好随事件发送、刚好要分块，以及几块。
        for size in [SyncProtocol.inlineBudget - 100, SyncProtocol.inlineBudget + 1, SyncProtocol.chunkSize, 2 * SyncProtocol.chunkSize + 77] {
            let big = String(repeating: "长", count: size / 3) + String(repeating: "x", count: size % 3)
            fingerprint = try await mac.copy("甲" + big)
            await pc.expect("收到 \(size) 字节") { $0.clipboard == fingerprint && $0.clips.last?.text == "甲" + big }
            fingerprint = await pc.copy("乙" + big)
            await mac.expect("收到 \(size) 字节") { $0.clipboard == fingerprint && $0.received.last?.content.text == "乙" + big }
        }

        for (index, size) in [(40, 30), (900, 700)].enumerated() {
            let picture = SyncBehaviorTests.encode(SyncBehaviorTests.testImage(width: size.0, height: size.1), .png)
            let image = SyncClipContent.Image(type: "image/png", data: picture)
            fingerprint = try await mac.copy(SyncClipContent(kind: .image, text: "说明", image: image))
            await pc.expect("收到图片") { $0.clipboard == fingerprint }
            expectEqual(pc.now.clips.last?.image, picture)
            expectEqual([pc.now.clips.last?.imageType, pc.now.clips.last?.text], ["image/png", "说明"])
            fingerprint = await pc.copy([
                "kind": "image", "image": picture.base64EncodedString(), "imageType": "image/png", "fingerprint": SyncFingerprint.image(picture)! + "\(index)",
            ])
            await mac.expect("收到图片") { $0.clipboard == fingerprint }
            expectEqual(mac.now.received.last?.content.image, image)
        }
        let middle = delays.map { String(format: "%.1f ms", $0.sorted()[$0.count / 2] * 1000) }
        return "text Mac→PC \(middle[0]), PC→Mac \(middle[1])"
    }

    private static func filesArriveIntact(_ program: String) async throws -> String {
        let (mac, pc) = try await connected(program)
        let source = try folder()
        defer {
            mac.shutDown()
            pc.shutDown()
            try? FileManager.default.removeItem(at: source)
        }
        let manager = FileManager.default
        let project = source.appendingPathComponent("项目 é")
        try manager.createDirectory(at: project.appendingPathComponent("里面/空的"), withIntermediateDirectories: true)
        try write(3 * SyncProtocol.chunkSize + 5, to: project.appendingPathComponent("里面/数据.bin"))
        try Data().write(to: project.appendingPathComponent("空文件.txt"))
        let script = project.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try manager.setAttributes([.posixPermissions: 0o755, .modificationDate: Date(timeIntervalSince1970: 1_600_000_000.5)], ofItemAtPath: script.path)
        let single = source.appendingPathComponent("报告.txt")
        try Data("一份报告".utf8).write(to: single)

        func check(_ received: [String], _ line: Int = #line) {
            expectEqual(received.map { ($0 as NSString).lastPathComponent.precomposedStringWithCanonicalMapping }, ["项目 é", "报告.txt"], "第 \(line) 行")
            expectTrue(isSame(received[0], project.path) && isSame(received[1], single.path), "第 \(line) 行：内容不一样")
            let date = (try? manager.attributesOfItem(atPath: received[0] + "/run.sh"))?[.modificationDate] as? Date
            expectEqual(date?.timeIntervalSince1970, 1_600_000_000.5, "第 \(line) 行")
        }
        let files = [project, single]
        var fingerprint = try await mac.copy(SyncClipContent(kind: .files, files: files))
        await pc.expect("收到文件夹") { $0.clipboard == fingerprint }
        check(pc.now.clips.last!.files!)
        // 对收到的副本再算一次，指纹要一致：别的工具搬运它时才认得出来。
        expectEqual(await pc.copy(["kind": "files", "files": pc.now.clips.last!.files!]), fingerprint)
        expectEqual(await pc.copy(["kind": "files", "files": files.map(\.path)]), fingerprint)

        try Data("改过的报告".utf8).write(to: single)
        fingerprint = await pc.copy(["kind": "files", "files": files.map(\.path)])
        await mac.expect("收到文件夹") { $0.clipboard == fingerprint && $0.received.count > 0 }
        check(mac.now.received.last!.content.files.map(\.path))
        expectEqual(try SyncLocalClip.prepare(mac.now.received.last!.content, presence: .away, capturedAt: 0, application: nil)?.fingerprint, fingerprint)

        // Windows 不允许的文件名要换掉，不能让整次复制失败。
        let awkward = source.appendingPathComponent("奇怪的名字")
        try manager.createDirectory(at: awkward, withIntermediateDirectories: true)
        for name in ["a:b.txt", "CON", "结尾有点."] { try Data(name.utf8).write(to: awkward.appendingPathComponent(name)) }
        fingerprint = try await mac.copy(SyncClipContent(kind: .files, files: [awkward]))
        await pc.expect("收到奇怪的名字") { $0.clipboard == fingerprint }
        let names = try manager.contentsOfDirectory(atPath: pc.now.clips.last!.files![0])
        expectEqual(names.count, 3)
        expectTrue(names.allSatisfy { !$0.contains(":") && !$0.hasSuffix(".") && $0 != "CON" }, "\(names)")
        return "ok"
    }

    // MARK: - 连接

    private static func transfersContinueAfterDisconnecting(_ program: String) async throws -> String {
        for macDials in [true, false] {
            let (mac, pc) = try await space(program, sharesAddresses: false)
            let source = try folder()
            await pc.expect("开始监听") { $0.status?.port != nil }
            let cable = try await SyncTestCable(to: macDials ? pc.endpoint : mac.endpoint)
            defer {
                mac.shutDown()
                pc.shutDown()
                cable.close()
                try? FileManager.default.removeItem(at: source)
            }
            if macDials { mac.engine.connect(to: cable.endpoint) } else { pc.run("connect", ["port": Int(cable.endpoint.port)]) }
            await expectConnected(mac, pc)

            let size = 48 << 20
            for toPC in [true, false] {
                let file = source.appendingPathComponent(toPC ? "给 PC 的.bin" : "给 Mac 的.bin")
                try write(size, to: file)
                let before = cable.bytesCarried
                cable.snap(after: [1, 2, 3].map { size / 5 * $0 })
                let received: String
                if toPC {
                    let fingerprint = try await mac.copy(SyncClipContent(kind: .files, files: [file]))
                    await pc.expect("断了三次仍然传完", within: 30) { $0.clipboard == fingerprint && $0.clips.last?.fingerprint == fingerprint }
                    received = pc.now.clips.last!.files![0]
                } else {
                    let fingerprint = await pc.copy(["kind": "files", "files": [file.path]])
                    await mac.expect("断了三次仍然传完", within: 30) { $0.clipboard == fingerprint && $0.received.last?.fingerprint == fingerprint }
                    received = mac.now.received.last!.content.files[0].path
                }
                expectEqual(cable.snapsLeft, 0)
                expectTrue(isSame(file.path, received), "内容不一样")
                expectTrue(cable.bytesCarried - before < size + 32 << 20, "传了 \((cable.bytesCarried - before) >> 20) MB")
                await expectConnected(mac, pc)
            }

            // 拔掉网线那种断法：系统不会告诉任何一方，靠心跳发现。
            cable.freeze()
            await mac.expect("发现断线") { $0.status.devices.first?.connection.isConnected == false }
            await pc.expect("发现断线") { !$0.isConnected(to: mac.status.deviceID) }
            // 断开期间两边各复制了一次，后复制的赢。
            try await mac.copy("较早")
            let newest = await pc.copy("较晚")
            cable.restore()
            await mac.expect("换成较新的") { $0.clipboard == newest }
            await expectConnected(mac, pc)
            expectEqual(pc.now.clipboard, newest)
        }
        return "ok"
    }

    /// 最后单独跑，不和其他测试抢处理器。
    private static func speed(_ program: String, toPC: Bool) async throws -> String {
        let (mac, pc) = try await connected(program)
        let source = try folder()
        defer {
            mac.shutDown()
            pc.shutDown()
            try? FileManager.default.removeItem(at: source)
        }
        let file = source.appendingPathComponent("大文件.bin")
        try write(300 << 20, to: file)
        let idle = await pc.ask("usage").memory!
        var peak = idle
        let start = SyncClock.now
        let fingerprint = toPC ? try await mac.copy(SyncClipContent(kind: .files, files: [file])) : await pc.copy(["kind": "files", "files": [file.path]])
        while SyncClock.now - start < 60, toPC ? pc.now.clips.isEmpty : mac.now.received.isEmpty {
            peak = max(peak, await pc.ask("usage").memory!)
            try await Task.sleep(for: .milliseconds(10))
        }
        let elapsed = SyncClock.now - start
        expectEqual(toPC ? pc.now.clipboard : mac.now.clipboard, fingerprint)
        expectTrue(isSame(file.path, toPC ? pc.now.clips[0].files![0] : mac.now.received[0].content.files[0].path), "内容不一样")
        let usage = await pc.ask("usage")
        return "300 MB \(toPC ? "Mac→PC" : "PC→Mac") \(String(format: "%.2f", elapsed)) s, PC memory \(idle >> 20)→\(peak >> 20) MB, \(usage.collections!) full collections"
    }

    private static func simultaneousDialingSettles(_ program: String) async throws -> String {
        let port = SyncTestDevice.freePort()
        let mac = try SyncTestDevice("Mac") { $0.port = port }
        let pc = try SyncWindowsPeer("PC", program: program)
        defer {
            mac.shutDown()
            pc.shutDown()
        }
        await mac.createSpace()
        await pc.expect("启动") { $0.status?.id != nil }
        pc.run("join", ["code": mac.engine.recoveryCode!])
        pc.run("connect", ["port": Int(mac.endpoint.port)])
        await expectConnected(mac, pc)
        func connections(_ name: String) -> Int { SyncTestLog.current.count(of: "\(name)  connected #") }
        var both = 0
        for round in 1...30 {
            // 网络恢复、同时唤醒时，两边都会立刻拨对方。必须留下同一条，否则各自关掉对方留的那条。
            let before = (connections("Mac"), connections("PC"))
            mac.engine.refreshConnections()
            pc.run("refresh")
            try await Task.sleep(for: .milliseconds(round % 5))
            await expectConnected(mac, pc)
            var since = SyncClock.now
            while SyncClock.now - since < 0.12 {
                if mac.engine.openLinkCount != 1 { since = SyncClock.now }
                try await Task.sleep(for: .milliseconds(5))
            }
            let made = (connections("Mac") - before.0, connections("PC") - before.1)
            if made.0 > 1 || made.1 > 1 { both += 1 }
            expectTrue(made.0 <= 3 && made.1 <= 3, "第 \(round) 轮：连接换来换去 \(made)")
            // 多出来的那条，PC 可能比 Mac 晚一点才关。
            since = SyncClock.now
            while await pc.ask("usage").links != 1 {
                expectTrue(SyncClock.now - since < 5, "第 \(round) 轮：PC 一直留着多余的连接")
                try await Task.sleep(for: .milliseconds(10))
            }
            let fingerprint = round % 2 == 0 ? try await mac.copy("第 \(round) 轮") : await pc.copy("第 \(round) 轮")
            await waitUntil("第 \(round) 轮照常收到") { mac.now.clipboard == fingerprint && pc.now.clipboard == fingerprint }
        }
        return "\(both) of 30 rounds connected twice"
    }

    /// 两台 Mac 和一台 PC 同时乱复制，停手后剪贴板一致，每条都到了每一台，而且不再有任何自动发送。
    private static func busyDevicesConverge(_ program: String) async throws -> String {
        let (mac, pc) = try await connected(program)
        let second = try SyncTestDevice("第二台 Mac")
        defer {
            [mac, second].forEach { $0.shutDown() }
            pc.shutDown()
        }
        try second.engine.joinSpace(recoveryCode: mac.engine.recoveryCode!)
        second.engine.connect(to: pc.endpoint)
        await expectConnected(second, pc)
        await waitUntil("两台 Mac 互相连上") { mac.isConnected(to: second) && second.isConnected(to: mac) }
        try await Task.sleep(for: .milliseconds(500))
        let count = 40
        try await withThrowingTaskGroup(of: Void.self) { group in
            for device in [mac, second] {
                group.addTask {
                    for step in 0..<count {
                        try await device.copy("\(device.name)-\(step)-" + String(repeating: "字", count: Int.random(in: 1...3000)))
                        try await Task.sleep(for: .milliseconds(Int.random(in: 0...12)))
                    }
                }
            }
            group.addTask {
                for step in 0..<count {
                    await pc.copy("PC-\(step)-" + String(repeating: "字", count: Int.random(in: 1...3000)))
                    try await Task.sleep(for: .milliseconds(Int.random(in: 0...12)))
                }
            }
            try await group.waitForAll()
        }
        await waitUntil("三块剪贴板一致") { mac.now.clipboard == pc.now.clipboard && mac.now.clipboard == second.now.clipboard }
        await waitUntil("历史完整") { mac.now.received.count == 2 * count && second.now.received.count == 2 * count && pc.now.clips.count == 2 * count }
        try await Task.sleep(for: .milliseconds(500))
        expectEqual([mac.now.received.count, second.now.received.count, pc.now.clips.count], [2 * count, 2 * count, 2 * count], "停手后还在互相发送")
        expectEqual(Set(pc.now.clips.map(\.id)).count, 2 * count)
        return "\(3 * count) copies on 3 devices"
    }

    // MARK: - 名单

    private static func removalChangesTheKeyEverywhere(_ program: String) async throws -> String {
        for removerIsMac in [true, false] {
            let (mac, pc) = try await connected(program)
            let second = try SyncTestDevice("第二台 Mac")
            defer {
                [mac, second].forEach { $0.shutDown() }
                pc.shutDown()
            }
            let old = mac.engine.recoveryCode!
            try second.engine.joinSpace(recoveryCode: old)
            second.engine.connect(to: pc.endpoint)
            await expectConnected(second, pc)
            await waitUntil("名单齐了") { mac.status.devices.count == 2 && pc.now.status?.devices?.count == 2 }

            pc.run("rename", ["id": second.status.deviceID, "name": "客厅的 Mac 📺"])
            await waitUntil("都看到新名字") {
                second.status.deviceName == "客厅的 Mac 📺" && mac.status.devices.contains { $0.name == "客厅的 Mac 📺" }
            }
            // 颜色两边看到的一样，各自在对方那里改也生效。
            func color(_ id: String) -> [Int?] { [mac.status.devices.first { $0.id == id }?.color, pc.now.status?.devices?.first { $0.id == id }?.color] }
            await waitUntil("颜色一样，各不相同") {
                let known = color(second.status.deviceID)
                return known == [second.status.deviceColor, second.status.deviceColor]
                    && mac.status.devices.first { $0.id == pc.id }?.color == pc.now.status?.color
                    && Set([mac.status.deviceColor, second.status.deviceColor, pc.now.status?.color]).count == 3
            }
            pc.run("color", ["id": second.status.deviceID, "color": 6])
            await waitUntil("Mac 换成新颜色") { second.status.deviceColor == 6 && color(second.status.deviceID) == [6, 6] }
            mac.engine.setColor(5, of: pc.id)
            await waitUntil("PC 换成新颜色") { pc.now.status?.color == 5 }

            if removerIsMac { mac.engine.remove(device: second.status.deviceID) } else { pc.run("remove", ["id": second.status.deviceID]) }
            await second.expect("得知被移除") { !$0.status.isConfigured && $0.status.issues == [.removed] }
            var code: String?
            for _ in 0..<200 where code == nil || code == old || code != mac.engine.recoveryCode {
                try await Task.sleep(for: .milliseconds(20))
                code = await pc.ask("code").text
            }
            expectEqual(code, mac.engine.recoveryCode)
            expectTrue(code != old, "移除设备后要换钥匙")
            await expectConnected(mac, pc)
            expectEqual([mac.status.devices.count, pc.now.status!.devices!.count], [1, 1])

            // 用旧恢复码进不来。
            try second.engine.joinSpace(recoveryCode: old)
            second.engine.connect(to: removerIsMac ? pc.endpoint : mac.endpoint)
            await second.expect("恢复码已经更换") { $0.status.issues == [.outdatedCode] || $0.status.issues == [.removed] }
            let fingerprint = try await mac.copy("只有还在名单里的能收到")
            await pc.expect("照常收到") { $0.clipboard == fingerprint }
            expectTrue(second.now.received.isEmpty)
        }
        return "ok"
    }

    private static func largeContentWaitsForTheUser(_ program: String) async throws -> String {
        let (mac, pc) = try await connected(program, limit: 1 << 20)
        let source = try folder()
        defer {
            mac.shutDown()
            pc.shutDown()
            try? FileManager.default.removeItem(at: source)
        }
        let file = source.appendingPathComponent("影片.mov")
        try write(6 << 20, to: file)
        try await mac.copy(SyncClipContent(kind: .files, files: [file]))
        await pc.expect("出现卡片") { $0.offers.count == 1 }
        expectEqual(pc.now.offers[0].size, 6 << 20)
        try await Task.sleep(for: .milliseconds(100))
        expectTrue(pc.now.transfers.isEmpty, "没点之前不能开始传")
        pc.run("accept", ["id": pc.now.offers[0].id!])
        await pc.expect("传完") { $0.clips.count == 1 && $0.transfers.last?.phase == "Finished" }
        expectTrue(isSame(file.path, pc.now.clips[0].files![0]))

        let other = source.appendingPathComponent("第二部.mov")
        try write(7 << 20, to: other)
        await pc.copy(["kind": "files", "files": [other.path]])
        await mac.expect("出现卡片") { $0.offers.count == 1 }
        mac.engine.acceptOffer(mac.now.offers[0].id)
        await mac.expect("传完") { $0.received.count == 1 && $0.transfers.last?.phase == .finished }
        expectTrue(isSame(other.path, mac.now.received[0].content.files[0].path))
        return "ok"
    }
}
