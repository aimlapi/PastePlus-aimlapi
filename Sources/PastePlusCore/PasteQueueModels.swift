import Foundation

public enum PasteQueueOrder: String, Codable, CaseIterable, Sendable {
    case fifo
    case lifo

    public var title: String {
        switch self {
        case .fifo: L("正序（先选先贴）", "FIFO (First In, First Out)")
        case .lifo: L("倒序（后选先贴）", "LIFO (Last In, First Out)")
        }
    }

    public var shortLabel: String {
        switch self {
        case .fifo: L("正序", "FIFO")
        case .lifo: L("倒序", "LIFO")
        }
    }
}

/// Ordered sequential paste queue operating over user-selected clipboard records.
public struct PasteQueueState: Equatable, Sendable {
    public private(set) var items: [ClipboardRecord] = []
    public private(set) var order: PasteQueueOrder = .fifo
    public private(set) var cursor: Int = 0

    public init(
        items: [ClipboardRecord] = [],
        order: PasteQueueOrder = .fifo,
        cursor: Int = 0
    ) {
        self.items = items
        self.order = order
        self.cursor = max(0, min(cursor, items.count))
    }

    public var isActive: Bool {
        !items.isEmpty && cursor < items.count
    }

    public var totalCount: Int {
        items.count
    }

    public var remainingCount: Int {
        max(0, items.count - cursor)
    }

    public var currentPositionOneBased: Int {
        isActive ? cursor + 1 : 0
    }

    public var currentRecord: ClipboardRecord? {
        guard isActive else { return nil }
        return items[cursor]
    }

    public mutating func enqueue(_ records: [ClipboardRecord], order: PasteQueueOrder) {
        guard !records.isEmpty else {
            clear()
            return
        }
        self.order = order
        self.items = order == .lifo ? Array(records.reversed()) : records
        self.cursor = 0
    }

    /// 只反转还没贴的部分；已贴的留在前面，进度保持「3 / 5」而不是重新从「1 / 3」数起。
    public mutating func toggleOrder() {
        guard isActive else { return }
        order = order == .fifo ? .lifo : .fifo
        items = Array(items[..<cursor]) + Array(items[cursor...].reversed())
    }

    @discardableResult
    public mutating func advance() -> ClipboardRecord? {
        guard let current = currentRecord else { return nil }
        cursor += 1
        if cursor >= items.count {
            clear()
        }
        return current
    }

    public mutating func skip() {
        _ = advance()
    }

    public mutating func clear() {
        items.removeAll()
        cursor = 0
    }
}
