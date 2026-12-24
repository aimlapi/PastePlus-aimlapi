import Foundation

/// 剪贴板变化的那一刻，这台电脑上的人在做什么。
public enum SyncPresence: Int, Sendable, Codable {
    /// 没有动静，或者内容带有「来自其他设备」的标记。
    case away
    /// 有人在用，但看不出是在复制，例如一直在打字。
    case present
    /// 刚点过鼠标或用过快捷键，多半就是在复制。
    case acting
}

/// 决定「这次剪贴板变化要不要发出去」「收到的内容要不要写进剪贴板」，不让内容在几台电脑之间来回弹。
///
/// 难点是通用剪贴板、远程桌面、虚拟机之类的工具也在搬运剪贴板，而系统不告诉我们内容是谁写的。
/// 规则（编号与设计文档一致）：
/// 0. 只有最初复制的那台设备发送，收到的内容永不转发。由 `SyncEngine` 保证：它只发送本机的复制。
/// 1. 自己写进剪贴板的内容不当成新复制。由剪贴板监听按变更计数判断，不会走到这里。
/// 2. 和当前共享内容一致就不发。例外：共享剪贴板已 10 秒没动，又有人在操作，按重新复制处理。
/// 3. 看不出有人在复制时，刚见过的内容不发：那些工具搬来的，都是在别的电脑上见过的内容。
/// 4. 看不出有人在复制时，没见过的内容限量发送。有的工具每搬一次都会改写内容，靠这一条断掉循环。
/// 5. 编号去重，先后按混合时钟比较。
/// 6. 一分钟内发送超过 40 次，暂停 60 秒。
/// 7. 几台设备先后宣布了同一份内容，算最早的那台复制的。那些工具搬得比我们快时，内容会先被当成本机的复制。
///
/// 所有时间参数都用同一个单调时钟的秒数，睡眠期间也要继续走。
package struct SyncRelayPolicy: Sendable {
    package enum LocalDecision: Equatable, Sendable {
        case send(SyncTimestamp)
        case skip(SkipReason)
    }

    package enum SkipReason: Equatable, Sendable {
        case unchanged
        /// 看样子是别的工具搬来的。
        case carriedByAnotherTool
        /// 刚触发了第 6 条。
        case startedPause
        case paused
    }

    package enum RemoteDecision: Equatable, Sendable {
        /// 写入剪贴板。写入方要先看一眼现在的内容：已经是同一份就不要重写，免得被别的工具再搬一圈。
        case write
        /// 和当前内容是同一份，那台设备宣布得更晚：多半是别的工具搬过去的，也可能是用户又复制了一次。
        case again
        /// 和当前内容是同一份，那台设备宣布得更早：其实是它复制的。
        case original
        /// 比当前内容旧，只记进历史。
        case historyOnly
        case duplicate
    }

    private static let settle: TimeInterval = 10
    private static let echoWindow: TimeInterval = 15
    /// 同一批文件反复出现、只是修改时间不同，几乎只会是工具搬的，可以记久一点。
    private static let fileEchoWindow: TimeInterval = 600
    /// 规则 4 的额度。
    private static let uncertainLimits: [(count: Int, window: TimeInterval)] = [(5, 30), (10, 600)]
    private static let awayLimit = 8
    private static let burstWindow: TimeInterval = 60
    private static let burstLimit = 40
    private static let pauseDuration: TimeInterval = 60
    private static let rememberedEvents = 512

    package let device: String
    /// 见过的最大时刻，存盘后重启仍然有效。
    package private(set) var latest: SyncTimestamp?
    /// 当前内容的编号，从早到晚。几台设备先后宣布了同一份内容时有好几个。
    private var currentIDs: [SyncTimestamp] = []
    private var currentFingerprint: String?
    private var lastShared: TimeInterval?
    private var lastSeen: [String: TimeInterval] = [:]
    private var recentSends: [TimeInterval] = []
    private var uncertainSends: [TimeInterval] = []
    private var awayStreak = 0
    private var pausedUntil: TimeInterval?
    private var seenEvents: Set<SyncTimestamp> = []
    private var seenOrder: [SyncTimestamp] = []

    package init(device: String, latest: SyncTimestamp? = nil, seen: [SyncTimestamp] = []) {
        self.device = device
        self.latest = latest
        for event in seen { remember(event) }
    }

    /// 需要存盘的去重记录。
    package var remembered: [SyncTimestamp] { seenOrder }

    /// 本机剪贴板出现了不是 PastePlus 写入的新内容。
    package mutating func decideLocal(
        fingerprint: String, presence: SyncPresence, now: TimeInterval, wallMillis: Int64
    ) -> LocalDecision {
        let isSame = fingerprint == currentFingerprint
        if isSame || currentFingerprint.map({ Self.areSameFiles(fingerprint, $0) }) == true {
            // 文件改过内容、大小却没变，也会走到这里，所以要有明确的复制动作才放行。
            guard lastShared.map({ now - $0 >= Self.settle }) ?? true,
                  presence == .acting || (presence == .present && isSame)
            else { return .skip(.unchanged) }
        } else if presence != .acting, isKnown(fingerprint, now) {
            return .skip(.carriedByAnotherTool)
        }
        guard spendQuota(presence, now) else { return .skip(.carriedByAnotherTool) }
        if let pausedUntil, now < pausedUntil { return .skip(.paused) }
        recentSends.removeAll { now - $0 > Self.burstWindow }
        recentSends.append(now)
        if recentSends.count > Self.burstLimit {
            recentSends.removeAll()
            pausedUntil = now + Self.pauseDuration
            return .skip(.startedPause)
        }

        let id = SyncTimestamp.next(after: latest, nowMillis: wallMillis, device: device)
        latest = id
        remember(id)
        share(id, fingerprint, now)
        return .send(id)
    }

    package mutating func decideRemote(id: SyncTimestamp, fingerprint: String, now: TimeInterval) -> RemoteDecision {
        guard !seenEvents.contains(id) else { return .duplicate }
        remember(id)
        observe(id)
        note(fingerprint, now)
        if fingerprint == currentFingerprint {
            let isOriginal = currentIDs.first.map { id < $0 } ?? false
            share(id, fingerprint, now)
            return isOriginal ? .original : .again
        }
        if let last = currentIDs.last, id < last { return .historyOnly }
        share(id, fingerprint, now)
        return .write
    }

    /// 当前内容刚刚真的到了某台设备的剪贴板上。大内容要传很久，别的工具从这时起才会把它再搬回来，规则 2 重新计时。
    package mutating func didArrive(_ fingerprint: String, now: TimeInterval) {
        guard fingerprint == currentFingerprint else { return }
        lastShared = now
        note(fingerprint, now)
    }

    /// 指定发给一台设备。不算本机的新复制，但要记着见过：别的工具把它从那台设备搬回来时，不能再发给所有设备。
    package mutating func startDelivery(_ fingerprint: String, now: TimeInterval, wallMillis: Int64) -> SyncTimestamp {
        let id = SyncTimestamp.next(after: latest, nowMillis: wallMillis, device: device)
        latest = id
        remember(id)
        note(fingerprint, now)
        return id
    }

    /// 对方收全了，搬运工具从这时起才看得到它。
    package mutating func didDeliver(_ fingerprint: String, now: TimeInterval) { note(fingerprint, now) }

    /// 另一台设备指定发来的：不比较先后，一律算最新的。
    package mutating func acceptDelivery(_ id: SyncTimestamp, _ fingerprint: String, now: TimeInterval) {
        remember(id)
        observe(id)
        share(id, fingerprint, now)
    }

    /// 得知其他设备见过的时刻。即使不接收它的内容也要跟上，否则时钟较慢的一方后复制的会被当成旧的。
    package mutating func observe(_ id: SyncTimestamp) { latest = max(latest ?? id, id) }

    /// 这个事件现在还是最新的吗？取大内容要花时间，取完后可能已经有了新的复制。
    package func isCurrent(_ id: SyncTimestamp) -> Bool { currentIDs.contains(id) }

    /// 连接刚建立时用：对方的内容是否比见过的都新。
    package func isNews(_ id: SyncTimestamp) -> Bool {
        !seenEvents.contains(id) && (currentIDs.last.map { id > $0 } ?? true)
    }

    private static func areSameFiles(_ a: String, _ b: String) -> Bool {
        a.hasPrefix("f") && SyncFingerprint.family(of: a) != nil && SyncFingerprint.family(of: a) == SyncFingerprint.family(of: b)
    }

    /// 刚见过这份内容。搬运图片的工具可能重新编码，尺寸一样就算同一张。
    private func isKnown(_ fingerprint: String, _ now: TimeInterval) -> Bool {
        let family = SyncFingerprint.family(of: fingerprint)
        return lastSeen.contains { seen, time in
            let isSameFamily = family != nil && SyncFingerprint.family(of: seen) == family
            return now - time < Self.echoWindow && (seen == fingerprint || isSameFamily)
                || now - time < Self.fileEchoWindow && Self.areSameFiles(seen, fingerprint)
        }
    }

    /// 规则 4。
    private mutating func spendQuota(_ presence: SyncPresence, _ now: TimeInterval) -> Bool {
        if presence != .away { awayStreak = 0 }
        guard presence != .acting else { return true }
        uncertainSends.removeAll { now - $0 >= Self.fileEchoWindow }
        for limit in Self.uncertainLimits where uncertainSends.count(where: { now - $0 < limit.window }) >= limit.count { return false }
        if presence == .away {
            // 没人操作时，每连续发几次就停一次：真是循环的话，停这一次就断了。
            guard awayStreak < Self.awayLimit else {
                awayStreak = 0
                return false
            }
            awayStreak += 1
        }
        uncertainSends.append(now)
        return true
    }

    private mutating func share(_ id: SyncTimestamp, _ fingerprint: String, _ now: TimeInterval) {
        // 同一份内容可能被宣布很多次，记最近几次就够了，但最早的那次要一直留着。
        currentIDs = fingerprint == currentFingerprint ? (currentIDs + [id]).sorted() : [id]
        if currentIDs.count > 16 { currentIDs.remove(at: 1) }
        currentFingerprint = fingerprint
        lastShared = now
        note(fingerprint, now)
    }

    private mutating func note(_ fingerprint: String, _ now: TimeInterval) {
        lastSeen = lastSeen.filter { now - $0.value < Self.fileEchoWindow }
        lastSeen[fingerprint] = now
    }

    private mutating func remember(_ id: SyncTimestamp) {
        guard seenEvents.insert(id).inserted else { return }
        seenOrder.append(id)
        if seenOrder.count > Self.rememberedEvents { seenEvents.remove(seenOrder.removeFirst()) }
    }
}
