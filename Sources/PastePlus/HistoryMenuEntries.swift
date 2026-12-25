import AppKit
import PastePlusCore
import SwiftUI

/// 卡片右键菜单的一项。两种形态共用同一份菜单定义：
/// 晾衣架转成 AppKit 菜单弹出，标准卡片栏转成 SwiftUI 的 `.contextMenu`。
struct HistoryMenuEntry: Identifiable {
    enum Kind {
        case action(() -> Void)
        case submenu([HistoryMenuEntry])
        case separator
    }

    let id = UUID()
    var title: String
    var symbol: String?
    var isChecked = false
    var isDestructive = false
    var isEnabled = true
    var showsShiftReturnShortcut = false
    var kind: Kind

    static func action(
        _ title: String,
        symbol: String? = nil,
        isChecked: Bool = false,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        showsShiftReturnShortcut: Bool = false,
        perform: @escaping () -> Void
    ) -> HistoryMenuEntry {
        HistoryMenuEntry(
            title: title,
            symbol: symbol,
            isChecked: isChecked,
            isDestructive: isDestructive,
            isEnabled: isEnabled,
            showsShiftReturnShortcut: showsShiftReturnShortcut,
            kind: .action(perform)
        )
    }

    static func submenu(_ title: String, symbol: String? = nil, _ entries: [HistoryMenuEntry]) -> HistoryMenuEntry {
        HistoryMenuEntry(title: title, symbol: symbol, kind: .submenu(entries))
    }

    static var separator: HistoryMenuEntry {
        HistoryMenuEntry(title: "", kind: .separator)
    }
}

extension HistoryPanelViewModel {
    /// 一张卡片的右键菜单。
    func menuEntries(for item: HistoryPanelItem) -> [HistoryMenuEntry] {
        switch item {
        case .record(let record):
            return recordMenuEntries(record, item: item, memberOf: nil)
        case .member(let groupID, let record):
            return recordMenuEntries(record, item: item, memberOf: groupID)
        case .todo(let todo):
            return [
                .action(L("粘贴", "Paste"), symbol: "doc.on.clipboard") { [weak self] in self?.activate(item) },
                .action(todo.isCompleted ? L("标记为未完成", "Mark Incomplete") : L("标记为完成", "Mark Complete"), symbol: todo.isCompleted ? "circle" : "checkmark.circle") { [weak self] in
                    self?.toggleTodo(todo)
                },
                .action(L("在待办面板中查看", "View in Todo Panel"), symbol: "checklist") { [weak self] in self?.onViewTodos() },
                .separator,
                .action(L("删除", "Delete"), symbol: "trash", isDestructive: true) { [weak self] in self?.deleteTodo(todo) }
            ]
        case .qrCode(let qrCode):
            return [
                .action(L("粘贴", "Paste"), symbol: "doc.on.clipboard") { [weak self] in self?.activate(item) },
                .action(L("复制图片", "Copy Image"), symbol: "photo.on.rectangle") { [weak self] in self?.copyQRCode(qrCode) },
                .separator,
                .action(L("删除", "Delete"), symbol: "trash", isDestructive: true) { [weak self] in self?.deleteQRCode(qrCode) }
            ]
        case .group(let summary):
            return groupMenuEntries(summary)
        case .incoming(let item):
            return [
                .action(L("取消接收", "Stop Receiving"), symbol: "xmark.circle") { SyncController.shared.cancelTransfer(of: item) }
            ]
        }
    }

    /// 菜单动作要打开转换浮层时先选中卡片；收藏夹网格里的记录不在卡片流里，网格随之关闭。
    private func selectForAction(_ item: HistoryPanelItem) {
        if case .member = item {
            selectDetached(item)
            closeFolder()
        } else {
            selectedItemID = item.id
        }
    }

    private func recordMenuEntries(
        _ record: ClipboardRecord,
        item: HistoryPanelItem,
        memberOf groupID: UUID?
    ) -> [HistoryMenuEntry] {
        let availableTransforms = ClipboardTextTransforms.availableTransforms(for: record)
        var entries: [HistoryMenuEntry] = [
            .action(L("粘贴", "Paste"), symbol: "doc.on.clipboard") { [weak self] in self?.activate(item) }
        ]
        if availableTransforms.contains(.stripFormatting) {
            entries.append(.action(
                L("去除格式并粘贴", "Strip Formatting & Paste"),
                symbol: "wand.and.stars",
                showsShiftReturnShortcut: true
            ) { [weak self] in
                self?.applyTextTransform(.stripFormatting, to: record, pasteAfter: true)
            })
        }
        entries += [
            .action(record.isFavorite ? L("取消收藏", "Unfavorite") : L("收藏", "Favorite"), symbol: record.isFavorite ? "star.slash" : "star") { [weak self] in
                self?.toggleFavorite(record)
            },
            .submenu(L("收藏到", "Add to Collection"), symbol: "folder", addToGroupEntries(for: [record.id]))
        ]
        // 网格里的记录已经在气泡里，不再列「打开收藏夹」。
        if groupID == nil {
            entries.append(contentsOf: openFolderEntries(for: record, item: item))
        }
        entries += [
            .action(L("下载", "Download"), symbol: "arrow.down.circle") { [weak self] in
                self?.downloadRecord(record)
            },
            .action(L("另存为…", "Save As…"), symbol: "square.and.arrow.down") { [weak self] in
                self?.saveRecordAs(record)
            },
            .action(L("贴图到屏幕", "Pin to Screen"), symbol: "pin") { [weak self] in
                self?.pinRecord(record)
            },
            .action(L("转为待办", "Convert to Todo"), symbol: "checklist") { [weak self] in
                self?.selectForAction(item)
                self?.openInspector(.todo)
            }
        ]
        if QRCodeFactory.defaultContent(from: record) != nil {
            entries.append(.action(L("生成二维码", "Generate QR Code"), symbol: "qrcode") { [weak self] in
                self?.selectForAction(item)
                self?.openInspector(.qrCode)
            })
        }
        if let urlString = record.urlString, let url = URL(string: urlString) {
            entries.append(.action(L("打开链接", "Open Link"), symbol: "arrow.up.right") { NSWorkspace.shared.open(url) })
        }
        if record.kind == .image,
           let ocrText = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ocrText.isEmpty {
            entries.append(.action(L("复制图中文字", "Copy Text from Image"), symbol: "text.viewfinder") { [weak self] in
                self?.copyImageOCRText(record)
            })
            entries.append(.action(L("查看图中文字", "View Text from Image"), symbol: "doc.text.magnifyingglass") { [weak self] in
                self?.selectForAction(item)
                self?.openInspector(.imageOCR)
            })
        }
        if !availableTransforms.isEmpty {
            let transformEntries: [HistoryMenuEntry] = availableTransforms.map { kind in
                .submenu(kind.title, symbol: kind.symbolName, [
                    .action(L("复制结果", "Copy Result"), symbol: "doc.on.doc") { [weak self] in
                        self?.applyTextTransform(kind, to: record, pasteAfter: false)
                    },
                    .action(L("直接粘贴", "Paste Result"), symbol: "doc.on.clipboard") { [weak self] in
                        self?.applyTextTransform(kind, to: record, pasteAfter: true)
                    }
                ])
            }
            entries.append(.submenu(L("文本处理", "Text Actions"), symbol: "wand.and.stars", transformEntries))
        }
        entries.append(agentSubmenu(for: record))
        entries += DeviceMenu.entries(for: [record], from: deviceBarHost)
        entries.append(.separator)
        if let groupID, let group = appState.group(id: groupID) {
            entries.append(.action(L("移出「\(group.name)」", "Remove from \"\(group.name)\""), symbol: "minus.square") { [weak self] in
                self?.setMembership([record.id], groupID: groupID, isMember: false)
            })
        }
        entries.append(.action(L("删除", "Delete"), symbol: "trash", isDestructive: true) { [weak self] in
            self?.deleteRecord(record)
        })
        return entries
    }

    private func agentSubmenu(for record: ClipboardRecord) -> HistoryMenuEntry {
        let custom = appState.settings.customAgentDescriptors
        let preferredID = appState.settings.preferredOutboundAgentID
        let cachedAgents = InstalledAgentMenuCache.shared.snapshot(custom: custom)
        let installedIDs = Set(cachedAgents.desktopAgents.map(\.id)).union(cachedAgents.cliAgents.map(\.descriptor.id))
        var subEntries: [HistoryMenuEntry] = []

        if let preferred = AgentRegistry.descriptor(id: preferredID, custom: custom) {
            let isInstalled = installedIDs.contains(preferred.id)
            let title = isInstalled
                ? L("发送到默认（\(preferred.displayName)）", "Send to Default (\(preferred.displayName))")
                : L("发送到默认（\(preferred.displayName) · 未安装）", "Send to Default (\(preferred.displayName) · Not Installed)")
            subEntries.append(.action(title, symbol: "paperplane", isEnabled: isInstalled) { [weak self] in
                self?.sendRecordToAgent(record, agentID: preferred.id)
            })
        }

        let desktopAgents = cachedAgents.desktopAgents
            .filter { $0.id != preferredID }
        for agent in desktopAgents {
            subEntries.append(.action(L("发送到 \(agent.displayName)", "Send to \(agent.displayName)"), symbol: "sparkles") { [weak self] in
                self?.sendRecordToAgent(record, agentID: agent.id)
            })
        }

        let cliTargets = cachedAgents.cliAgents
        if !cliTargets.isEmpty {
            if !subEntries.isEmpty {
                subEntries.append(.separator)
            }
            for (agent, _) in cliTargets {
                subEntries.append(.action(L("复制 \(agent.displayName) 引用 (@path)", "Copy \(agent.displayName) Reference (@path)"), symbol: "terminal") { [weak self] in
                    self?.copyRecordCLIReference(record, agentID: agent.id)
                })
            }
        }

        if installedIDs.isEmpty {
            if !subEntries.isEmpty {
                subEntries.append(.separator)
            }
            subEntries.append(.action(L("配置 AI 目标…", "Configure AI Targets…"), symbol: "gearshape") { [weak self] in
                self?.onClose()
                NotificationCenter.default.post(name: Notification.Name("pasteplus.openAgentSettings"), object: nil)
            })
        }

        return .submenu(L("发送到 AI", "Send to AI"), symbol: "sparkles", subEntries)
    }
}

// MARK: - 收藏到

/// 「收藏到」子菜单：最近的收藏夹（已在其中的打勾，再点移出）、更多收藏夹、新建收藏夹。
/// 卡片栏、晾衣架和跟随光标的小面板共用同一份菜单。
@MainActor
enum FavoriteFolderMenu {
    /// 这批记录是否都已在收藏夹里。
    static func contains(_ recordIDs: [UUID], groupID: UUID, appState: AppState) -> Bool {
        !recordIDs.isEmpty && recordIDs.allSatisfy { appState.groupMembership[$0]?.contains(groupID) == true }
    }

    static func addEntries(
        appState: AppState,
        recordIDs: [UUID],
        setMembership: @escaping (UUID, Bool) -> Void,
        newFolder: @escaping () -> Void
    ) -> [HistoryMenuEntry] {
        func entry(for group: ClipboardGroup) -> HistoryMenuEntry {
            let isMember = contains(recordIDs, groupID: group.id, appState: appState)
            return .action(group.name, isChecked: isMember) {
                setMembership(group.id, !isMember)
            }
        }
        let recent = appState.recentGroups()
        var entries = recent.map(entry(for:))
        let others = appState.groups.dropFirst(recent.count).map(\.group).stableSorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if !others.isEmpty {
            entries.append(.submenu(L("更多收藏夹", "More Collections"), others.map(entry(for:))))
        }
        if !entries.isEmpty { entries.append(.separator) }
        entries.append(.action(L("新建收藏夹…", "New Collection…"), symbol: "folder.badge.plus", perform: newFolder))
        return entries
    }
}

// MARK: - 弹出

/// 在光标处弹出共用的菜单。工具条按钮用它，外观就能和其他图标按钮保持一致，
/// 不必换成 SwiftUI `Menu` 自带的按钮样式。
@MainActor
enum HistoryMenuPopup {
    static func show(_ entries: [HistoryMenuEntry]) {
        guard !entries.isEmpty else { return }
        let menu = NSMenu()
        HistoryMenuActionTarget().menuItems(entries).forEach { menu.addItem($0) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

// MARK: - 转换

extension HistoryMenuActionTarget {
    /// 把共用的菜单定义转成 AppKit 菜单项。
    func menuItems(_ entries: [HistoryMenuEntry]) -> [NSMenuItem] {
        entries.map { entry in
            switch entry.kind {
            case .separator:
                return NSMenuItem.separator()
            case .submenu(let children):
                let item = submenu(entry.title, items: menuItems(children))
                item.image = entry.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                return item
            case .action(let perform):
                let item = item(
                    entry.title,
                    isChecked: entry.isChecked,
                    isEnabled: entry.isEnabled,
                    keyEquivalent: entry.showsShiftReturnShortcut ? "\r" : "",
                    keyModifiers: entry.showsShiftReturnShortcut ? [.shift] : [],
                    action: perform
                )
                item.image = entry.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                return item
            }
        }
    }
}

/// 打开菜单时才生成内容，设备在不在线这类状态总是新的。
struct HistoryMenu: View {
    let entries: () -> [HistoryMenuEntry]

    var body: some View { HistoryMenuContent(entries: entries()) }
}

/// 把共用的菜单定义转成 SwiftUI 菜单内容。
struct HistoryMenuContent: View {
    var entries: [HistoryMenuEntry]

    var body: some View {
        ForEach(entries) { entry in
            switch entry.kind {
            case .separator:
                Divider()
            case .submenu(let children):
                Menu {
                    HistoryMenuContent(entries: children)
                } label: {
                    label(for: entry)
                }
            case .action(let perform):
                if entry.showsShiftReturnShortcut {
                    Button(role: entry.isDestructive ? .destructive : nil, action: perform) {
                        if entry.isChecked {
                            Label(entry.title, systemImage: "checkmark")
                        } else {
                            label(for: entry)
                        }
                    }
                    .keyboardShortcut(.return, modifiers: .shift)
                    .disabled(!entry.isEnabled)
                } else {
                    Button(role: entry.isDestructive ? .destructive : nil, action: perform) {
                        if entry.isChecked {
                            Label(entry.title, systemImage: "checkmark")
                        } else {
                            label(for: entry)
                        }
                    }
                    .disabled(!entry.isEnabled)
                }
            }
        }
    }

    @ViewBuilder
    private func label(for entry: HistoryMenuEntry) -> some View {
        if let symbol = entry.symbol {
            Label(entry.title, appSymbol: symbol)
        } else {
            Text(entry.title)
        }
    }
}

/// Caches desktop and CLI agent discovery off `@MainActor` so context-menu construction
/// never blocks the UI thread scanning `/Applications` or `PATH`.
@MainActor
final class InstalledAgentMenuCache {
    static let shared = InstalledAgentMenuCache()

    private var cachedCustomDescriptors: [AgentDescriptor]?
    private var cachedDesktopAgents: [AgentDescriptor] = []
    private var cachedCLIAgents: [(descriptor: AgentDescriptor, executableURL: URL)] = []
    private var lastRefreshedAt: Date = .distantPast
    private var refreshTask: Task<Void, Never>?
    private let cacheTTL: TimeInterval = 30

    private init() {}

    func snapshot(custom: [AgentDescriptor]) -> (
        desktopAgents: [AgentDescriptor],
        cliAgents: [(descriptor: AgentDescriptor, executableURL: URL)]
    ) {
        refreshIfNeeded(custom: custom)
        if cachedCustomDescriptors == custom {
            return (cachedDesktopAgents, cachedCLIAgents)
        }
        let validIDs = Set(AgentRegistry.mergedDescriptors(custom: custom).map(\.id))
        return (
            cachedDesktopAgents.filter { validIDs.contains($0.id) },
            cachedCLIAgents.filter { validIDs.contains($0.descriptor.id) }
        )
    }

    func refreshIfNeeded(custom: [AgentDescriptor], force: Bool = false) {
        let now = Date()
        let isStale = cachedCustomDescriptors != custom
            || force
            || now.timeIntervalSince(lastRefreshedAt) >= cacheTTL
        guard isStale, refreshTask == nil else { return }

        let targetCustom = custom
        refreshTask = Task { @MainActor [weak self] in
            let discovered = await Task.detached(priority: .utility) {
                Self.probeInstalledAgents(custom: targetCustom)
            }.value
            guard let self else { return }
            self.refreshTask = nil
            self.cachedCustomDescriptors = targetCustom
            self.cachedDesktopAgents = discovered.desktops
            self.cachedCLIAgents = discovered.clis
            self.lastRefreshedAt = Date()
        }
    }

    private nonisolated static func probeInstalledAgents(custom: [AgentDescriptor]) -> (
        desktops: [AgentDescriptor],
        clis: [(descriptor: AgentDescriptor, executableURL: URL)]
    ) {
        let merged = AgentRegistry.mergedDescriptors(custom: custom)
        let appDirs = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        let fm = FileManager.default
        let desktops = merged.filter { descriptor in
            let supportsPaste = descriptor.capabilities.contains(.acceptsImagePaste)
                || descriptor.capabilities.contains(.acceptsTextPaste)
            guard supportsPaste else { return false }
            for bundleID in descriptor.macosBundleIdentifiers where !bundleID.isEmpty {
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
                    return true
                }
            }
            for appName in descriptor.macosAppNames where !appName.isEmpty {
                let normalized = appName.hasSuffix(".app") ? appName : "\(appName).app"
                for dir in appDirs {
                    if fm.fileExists(atPath: dir.appendingPathComponent(normalized, isDirectory: true).path) {
                        return true
                    }
                }
            }
            return false
        }
        let clis = AgentOutboundService.installedCLIAgents(custom: custom)
        return (desktops, clis)
    }
}
