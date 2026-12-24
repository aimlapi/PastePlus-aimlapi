import Foundation

/// 快速操作的执行方式。
public enum QuickAction: String, Codable, CaseIterable, Sendable {
    case paste
    case pin
    case download
    case sendToPreferredAgent
    /// 发到一台同步的设备。
    case sendToDevice

    public var title: String {
        switch self {
        case .paste: L("粘贴", "Paste")
        case .pin: L("钉图", "Pin")
        case .download: L("下载", "Save")
        case .sendToPreferredAgent: L("发送到 AI", "Send to AI")
        case .sendToDevice: L("发送到设备", "Send to Device")
        }
    }
}

/// 快速操作从完整历史中取记录的范围。
public enum QuickActionSource: String, Codable, CaseIterable, Sendable {
    case all
    case text
    case image
    case favorites

    public var title: String {
        switch self {
        case .all: L("全部", "All")
        case .text: L("文本", "Text")
        case .image: L("图片", "Images")
        case .favorites: L("收藏", "Starred")
        }
    }

    public var historyKind: HistoryQuery.Kind {
        switch self {
        case .all, .favorites: .all
        case .text: .textAndLink
        case .image: .image
        }
    }
}

/// 一条全局快捷规则，序号从 1 开始。
public struct QuickActionBinding: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var action: QuickAction
    public var source: QuickActionSource
    public var position: Int
    public var hotKey: HotKey
    /// 「发送到设备」发给哪一台。
    public var deviceID: String?

    public init(
        id: UUID = UUID(),
        action: QuickAction = .paste,
        source: QuickActionSource = .all,
        position: Int = 1,
        hotKey: HotKey = .unset,
        deviceID: String? = nil
    ) {
        self.id = id
        self.action = action
        self.source = source
        self.position = position
        self.hotKey = hotKey
        self.deviceID = deviceID
    }

    private enum CodingKeys: String, CodingKey {
        case id, action, source, position, hotKey, deviceID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        action = try container.decode(QuickAction.self, forKey: .action)
        source = try container.decode(QuickActionSource.self, forKey: .source)
        position = try container.decode(Int.self, forKey: .position)
        hotKey = try container.decode(HotKey.self, forKey: .hotKey)
        deviceID = try container.decodeIfPresent(String.self, forKey: .deviceID)
        guard (1...5).contains(position) else {
            throw DecodingError.dataCorruptedError(
                forKey: .position, in: container, debugDescription: L("快速操作序号必须在 1–5 之间", "Quick action position must be between 1 and 5")
            )
        }
    }

    public var title: String { L("\(action.title) · \(source.title) · 第 \(position) 项", "\(action.title) · \(source.title) · #\(position)") }

    public var historyQuery: HistoryQuery {
        HistoryQuery(
            kind: source.historyKind,
            favoritesOnly: source == .favorites,
            offset: position - 1,
            limit: 1
        )
    }

    /// 预设使用固定 ID，恢复默认及设置比较不会产生无关变化。
    public static let defaults = migrating(
        history: HotKey.historyItemDefaults, favorites: HotKey.favoriteItemDefaults
    )

    /// 迁移旧直贴槽位，并补入五条未绑定的钉图规则。
    public static func migrating(history: [HotKey], favorites: [HotKey]) -> [QuickActionBinding] {
        let groups: [(QuickAction, QuickActionSource, [HotKey])] = [
            (.paste, .all, HotKey.normalizedHistoryItemHotKeys(history)),
            (.paste, .favorites, HotKey.normalizedFavoriteItemHotKeys(favorites)),
            (.pin, .all, Array(repeating: .unset, count: 5))
        ]
        return groups.enumerated().flatMap { groupIndex, group in
            group.2.enumerated().map { index, hotKey in
                QuickActionBinding(
                    id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", groupIndex * 5 + index + 1))!,
                    action: group.0, source: group.1, position: index + 1, hotKey: hotKey
                )
            }
        }
    }

    /// 卡片提示和旧版回退字段仅取第一条已绑定的匹配规则。
    public static func pasteHotKey(source: QuickActionSource, position: Int, in bindings: [QuickActionBinding]) -> HotKey {
        bindings.first {
            $0.action == .paste && $0.source == source && $0.position == position && $0.hotKey.isAssigned
        }?.hotKey ?? .unset
    }
}
