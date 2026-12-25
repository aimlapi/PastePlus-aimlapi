import Foundation

/// 收藏夹：把同一主题的收藏归到一起，像浏览器书签的文件夹。界面上叫「收藏夹」，代码里沿用 group。
///
/// 放进收藏夹就意味着收藏；一条记录可以同时在多个收藏夹里。
/// 收藏夹只保存成员关系，删除收藏夹不会删除记录，记录仍是收藏。
public struct ClipboardGroup: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// 预设颜色的序号，见 `ClipboardGroupPalette`。
    public var colorIndex: Int
    public var createdAt: Date
    /// 加入成员、改名、改色时更新，决定收藏夹卡片的排序。
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        colorIndex: Int,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

/// 分组卡片需要的全部信息：分组本身、成员数和前几个成员的预览。
public struct ClipboardGroupSummary: Identifiable, Equatable, Sendable {
    public var group: ClipboardGroup
    public var memberCount: Int
    /// 最近加入的几个成员，按加入时间倒序，最多 `previewLimit` 个。
    public var previewRecords: [ClipboardRecord]

    public static let previewLimit = 4

    public var id: UUID { group.id }

    public init(group: ClipboardGroup, memberCount: Int, previewRecords: [ClipboardRecord] = []) {
        self.group = group
        self.memberCount = memberCount
        self.previewRecords = previewRecords
    }
}

/// 分组的预设颜色。界面层按序号取色，这里只管轮换规则。
public enum ClipboardGroupPalette {
    public static let count = 8

    public static func normalized(_ index: Int) -> Int {
        ((index % count) + count) % count
    }

    /// 新建分组的颜色：接着最近新建的那个分组往后顺延，相邻的分组不会撞色。
    public static func nextColorIndex(after groups: [ClipboardGroup]) -> Int {
        guard let latest = groups.max(by: { $0.createdAt < $1.createdAt }) else { return 0 }
        return normalized(latest.colorIndex + 1)
    }

    /// 新建分组的默认名称：取第一条成员内容的开头。
    public static func defaultName(for record: ClipboardRecord?, maximumLength: Int = 16) -> String {
        let source = record.map { $0.preview } ?? ""
        let firstLine = source
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstLine.isEmpty else { return L("新收藏夹", "New Collection") }
        guard firstLine.count > maximumLength else { return firstLine }
        return String(firstLine.prefix(maximumLength))
    }
}

/// 历史面板里一张卡片的身份。
///
/// 同一条复制记录可能同时出现在时间线和展开的分组里，两张卡片的身份必须不同。
public enum HistoryPanelItemID: Hashable, Sendable {
    case record(UUID)
    case todo(UUID)
    case qrCode(UUID)
    case group(UUID)
    case member(group: UUID, record: UUID)
    case incoming(UUID)
}

/// 历史面板里的一张卡片：复制记录、待办、二维码、分组，或展开后挂在分组后面的成员。
public enum HistoryPanelItem: Identifiable, Equatable, Sendable {
    case record(ClipboardRecord)
    case todo(TodoItem)
    case qrCode(QRCodeRecord)
    case group(ClipboardGroupSummary)
    /// 收藏夹网格里的一条记录，右键菜单多一项「移出收藏夹」。
    case member(groupID: UUID, record: ClipboardRecord)
    case incoming(IncomingHistoryItem)

    public var id: HistoryPanelItemID {
        switch self {
        case .record(let record): .record(record.id)
        case .todo(let todo): .todo(todo.id)
        case .qrCode(let qrCode): .qrCode(qrCode.id)
        case .group(let summary): .group(summary.id)
        case .member(let groupID, let record): .member(group: groupID, record: record.id)
        case .incoming(let item): .incoming(item.id)
        }
    }

    /// 还没传完：不能选中、粘贴和拖出。
    public var isLocked: Bool {
        if case .incoming = self { return true }
        return false
    }

    /// 卡片对应的复制记录。只有复制记录和分组成员有，收藏、分组、转待办只作用于它。
    public var record: ClipboardRecord? {
        switch self {
        case .record(let record), .member(_, let record): record
        case .todo, .qrCode, .group, .incoming: nil
        }
    }

    public var groupSummary: ClipboardGroupSummary? {
        if case .group(let summary) = self { return summary }
        return nil
    }

    /// 决定卡片姿态等外观细节的稳定标识。
    public var stableUUID: UUID {
        switch self {
        case .record(let record), .member(_, let record): record.id
        case .todo(let todo): todo.id
        case .qrCode(let qrCode): qrCode.id
        case .group(let summary): summary.id
        case .incoming(let item): item.id
        }
    }

    /// 粘贴、拖出时写进剪贴板的内容。待办和二维码临时构造一条不入库的记录，
    /// 复用复制记录的粘贴与拖放管线；分组卡片本身不能粘贴。
    public var pasteRecord: ClipboardRecord? {
        switch self {
        case .record(let record), .member(_, let record):
            return record
        case .todo(let todo):
            let detail = todo.detail.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = detail.isEmpty ? todo.title : "\(todo.title)\n\(detail)"
            return ClipboardRecord(
                id: todo.id,
                kind: .text,
                preview: todo.title,
                text: text,
                contentHash: "todo:\(todo.id.uuidString)",
                createdAt: todo.createdAt
            )
        case .qrCode(let qrCode):
            return ClipboardRecord(
                id: qrCode.id,
                kind: .image,
                preview: qrCode.content,
                imagePath: qrCode.imagePath,
                contentHash: "qr:\(qrCode.id.uuidString)",
                createdAt: qrCode.createdAt
            )
        case .group, .incoming:
            return nil
        }
    }

    /// 粘贴时是否要把它当作一次「使用」写回历史（移到最前）。
    public var isHistoryRecord: Bool { record != nil }
}

/// 历史面板筛选的种类。
public extension HistoryFilter {
    /// 这个筛选展示的是数据库里的复制记录，还是内存里的待办、二维码。
    var showsHistoryRecords: Bool {
        switch self {
        case .all, .favorites, .text, .link, .image: true
        case .todos, .qrCodes: false
        }
    }

    /// 只有「收藏」列出收藏夹卡片；「全部」保持按时间排的复制记录。
    var showsGroupCards: Bool { self == .favorites }

    /// 能否进入多选、批量操作复制记录。
    var allowsRecordSelection: Bool { showsHistoryRecords }
}

/// 把复制记录、分组、待办、二维码排成面板里的一排卡片。
///
/// 纯函数，不访问数据库：复制记录由数据库分页查询好再传进来，
/// 分组、待办、二维码数量不大，常驻内存。
public enum HistoryPanelItems {
    public struct Input: Sendable {
        public var filter: HistoryFilter
        /// 当前已加载的复制记录窗口，已按筛选和搜索排好序。
        /// 「收藏」不搜索时，数据库已经去掉了放进收藏夹的记录。
        public var records: [ClipboardRecord]
        /// 正在从其他设备接收的内容。
        public var incoming: [IncomingHistoryItem]
        public var groups: [ClipboardGroupSummary]
        public var todos: [TodoItem]
        public var qrCodes: [QRCodeRecord]
        public var query: String

        public init(
            filter: HistoryFilter,
            records: [ClipboardRecord] = [],
            incoming: [IncomingHistoryItem] = [],
            groups: [ClipboardGroupSummary] = [],
            todos: [TodoItem] = [],
            qrCodes: [QRCodeRecord] = [],
            query: String = ""
        ) {
            self.filter = filter
            self.records = records
            self.incoming = incoming
            self.groups = groups
            self.todos = todos
            self.qrCodes = qrCodes
            self.query = query
        }
    }

    public static func items(_ input: Input) -> [HistoryPanelItem] {
        let query = input.query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch input.filter {
        case .todos:
            return todoItems(input.todos, query: query)
        case .qrCodes:
            return qrCodeItems(input.qrCodes, query: query)
        case .favorites:
            return favorites(input, query: query)
        case .all, .text, .link, .image:
            return timeline(input, query: query)
        }
    }

    public static func todoItems(_ todos: [TodoItem], query: String) -> [HistoryPanelItem] {
        let ordered = TodoListPresentation.items(todos, filter: .all)
        guard !query.isEmpty else { return ordered.map(HistoryPanelItem.todo) }
        return ordered
            .filter { FuzzySearch.matches(query, in: FuzzySearch.normalize("\($0.title) \($0.detail)")) }
            .map(HistoryPanelItem.todo)
    }

    public static func qrCodeItems(_ qrCodes: [QRCodeRecord], query: String) -> [HistoryPanelItem] {
        let ordered = qrCodes.stableSorted { $0.createdAt > $1.createdAt }
        guard !query.isEmpty else { return ordered.map(HistoryPanelItem.qrCode) }
        return ordered
            .filter { FuzzySearch.matches(query, in: FuzzySearch.normalize($0.content)) }
            .map(HistoryPanelItem.qrCode)
    }

    /// 「收藏」：收藏夹卡片按最近更新排在前面，后面是没放进收藏夹的收藏。
    /// 搜索时列出名称匹配的收藏夹，后面是全部匹配的收藏。
    private static func favorites(_ input: Input, query: String) -> [HistoryPanelItem] {
        let groups = matchingGroups(input.groups, query: query)
            .stableSorted(by: groupOrder(\.updatedAt))
            .map(HistoryPanelItem.group)
        return groups + input.records.map(HistoryPanelItem.record)
    }

    private static func matchingGroups(_ groups: [ClipboardGroupSummary], query: String) -> [ClipboardGroupSummary] {
        guard !query.isEmpty else { return groups }
        return groups.filter { FuzzySearch.matches(query, in: FuzzySearch.normalize($0.group.name)) }
    }

    private static func groupOrder(
        _ key: KeyPath<ClipboardGroup, Date>
    ) -> (ClipboardGroupSummary, ClipboardGroupSummary) -> Bool {
        { lhs, rhs in
            let left = lhs.group[keyPath: key], right = rhs.group[keyPath: key]
            if left != right { return left > right }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }
}
