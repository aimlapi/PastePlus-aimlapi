import Foundation

/// 正在从另一台设备接收、还没传完的内容。先在历史里占住位置，不能粘贴；传完后原地换成真正的记录。
public struct IncomingHistoryItem: Identifiable, Equatable, Sendable {
    /// 传完后的记录沿用这个编号，除非历史里已经有同样的内容。
    public let id: UUID
    public let kind: ClipboardKind
    /// 文件名。文字和图片传完之前看不到内容，写成「一张图片」这样。
    public let title: String
    public let source: ClipboardSource
    public let startedAt: Date
    /// 传完后存进历史的那条记录。
    public var recordID: UUID?

    public init(id: UUID = UUID(), kind: ClipboardKind, title: String, source: ClipboardSource, startedAt: Date = Date(), recordID: UUID? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.source = source
        self.startedAt = startedAt
        self.recordID = recordID
    }

    fileprivate func isListed(in filter: HistoryFilter, query: String) -> Bool {
        let matchesFilter = switch filter {
        case .all: true
        case .text: kind == .text
        case .link: kind == .link
        case .image: kind == .image
        case .favorites, .todos, .qrCodes: false
        }
        return matchesFilter && (query.isEmpty || FuzzySearch.matches(query, in: FuzzySearch.normalize("\(title) \(source.label)")))
    }
}

extension HistoryPanelItems {
    /// 没传完的内容按开始接收的时间插进复制记录里；搜索结果按匹配程度排，它们放在最前面。
    static func timeline(_ input: Input, query: String) -> [HistoryPanelItem] {
        var items = input.records.map(HistoryPanelItem.record)
        let recordIDs = input.incoming.isEmpty ? [] : Set(input.records.map(\.id))
        for item in input.incoming.sorted(by: { $0.startedAt < $1.startedAt }) where item.isListed(in: input.filter, query: query) {
            // 记录已经列出来了，占位的卡片让开。
            if let recordID = item.recordID, recordIDs.contains(recordID) { continue }
            let index = query.isEmpty ? items.firstIndex { ($0.date ?? .distantPast) <= item.startedAt } ?? items.endIndex : 0
            items.insert(.incoming(item), at: index)
        }
        return items
    }
}

private extension HistoryPanelItem {
    var date: Date? {
        if case let .incoming(item) = self { return item.startedAt }
        return record?.createdAt
    }
}
