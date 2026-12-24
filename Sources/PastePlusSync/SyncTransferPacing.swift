import Foundation

/// 一条连接上要过、还没到的内容块，按要的先后排列。
///
/// 同时要几块看线路快慢：从要到收到不到 2 秒就多要一块，超过 4 秒就少要一块。
/// 一次要得太多，后来的复制就得排在几兆旧内容后面，慢线路上一等就是几分钟。
package struct SyncFetchQueue {
    private(set) var pending: [(blob: String, index: Int, askedAt: TimeInterval)] = []
    package private(set) var window = 1

    package init() {}

    package mutating func ask(_ blob: String, _ index: Int, at now: TimeInterval) { pending.append((blob, index, now)) }

    package mutating func arrived(_ blob: String, _ index: Int, at now: TimeInterval) {
        guard let position = pending.firstIndex(where: { $0.blob == blob && $0.index == index }) else { return }
        let waited = now - pending.remove(at: position).askedAt
        if waited < 2 { window = min(window + 1, 16) } else if waited > 4 { window = max(window - 1, 1) }
    }
}

/// 最近半分钟到一分钟的平均速度。
package struct SyncTransferPace {
    private static let span: TimeInterval = 30
    private var marks: [(time: TimeInterval, bytes: Int64)] = []
    private var latest: (time: TimeInterval, bytes: Int64) = (0, 0)

    package init() {}

    /// 收到的总字节数变了就记一次。中间停过半分钟以上的，从头算起。
    package mutating func note(_ bytes: Int64, at now: TimeInterval) {
        if now - latest.time > Self.span { marks = [] }
        latest = (now, bytes)
        if marks.last.map({ now - $0.time >= Self.span }) ?? true { marks = marks.suffix(1) + [latest] }
    }

    /// 每秒多少字节。刚开始几秒说不准，返回 nil。
    package func bytesPerSecond(at now: TimeInterval) -> Int64? {
        guard let first = marks.first, now - first.time >= 3 else { return nil }
        return Int64(Double(latest.bytes - first.bytes) / (now - first.time))
    }
}
