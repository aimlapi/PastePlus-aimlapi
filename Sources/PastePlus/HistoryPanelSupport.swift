import AppKit
import PastePlusCore
import SwiftUI

/// 悬浮表单的用途，标准卡片栏与晾衣架共用。
enum HistoryInspectorMode: Hashable {
    case todo
    case qrCode
    case imageOCR
    /// 新建收藏夹。
    case newGroup
    /// 改收藏夹的名称和颜色。
    case editGroup(UUID)

    var isGroupEditor: Bool {
        switch self {
        case .newGroup, .editGroup: true
        case .todo, .qrCode, .imageOCR: false
        }
    }
}

extension HistoryFilter {
    /// 右上角删除按钮默认删除的范围。待办、二维码不显示这个按钮。
    var deleteScope: HistoryDeleteConfirmation.Scope {
        switch self {
        case .all, .todos, .qrCodes: .all
        case .favorites: .favorites
        case .text, .link, .image: .kind(queryKind)
        }
    }

    /// 空列表时的提示。
    func emptyState(isSearching: Bool) -> (symbol: String, title: String, detail: String) {
        if isSearching {
            return (
                "magnifyingglass",
                L("没有匹配的\(itemNoun)", "No matching \(itemNoun)"),
                L("清空搜索或切换筛选再试。", "Clear your search or try another filter.")
            )
        }
        switch self {
        case .favorites:
            return ("star", L("还没有收藏", "No favorites yet"), L("点星标或按收藏快捷键收藏；右键「收藏到」可以放进收藏夹。", "Click the star or press the favorite shortcut; right-click \"Add to Collection\" to organize."))
        case .todos:
            return ("checklist", L("还没有待办", "No todos yet"), L("选中记录后点「转为待办」，或在待办面板里新建。", "Select an item and click \"Convert to Todo\", or create one in the Todo panel."))
        case .qrCodes:
            return ("qrcode", L("还没有二维码", "No QR codes yet"), L("选中文本或链接后点「转为二维码」。", "Select text or a link and click \"Convert to QR Code\"."))
        case .all, .text, .link, .image:
            return ("doc.on.clipboard", L("当前筛选没有记录", "No items in this filter"), L("复制新的内容后会显示在这里。", "Items you copy will appear here."))
        }
    }

    private var itemNoun: String {
        switch self {
        case .todos: L("待办", "todos")
        case .qrCodes: L("二维码", "QR codes")
        case .all, .favorites, .text, .link, .image: L("记录", "items")
        }
    }

    var tint: Color {
        switch self {
        case .all: PanelDesign.accent
        case .favorites: PanelDesign.warning
        case .text: PanelDesign.kindText
        case .link: PanelDesign.kindLink
        case .image: PanelDesign.kindImage
        case .todos: PanelDesign.success
        case .qrCodes: PanelDesign.qrTint
        }
    }
}

/// 面板内的操作反馈，两种形态共用同一套文案与配色。
enum HistoryFeedback: Equatable {
    case todoCreated
    case qrCodeCreated
    case qrCodeCreatedAndCopied
    case recordDeleted
    case todoDeleted
    case qrCodeCopied
    case qrCodeDeleted
    case historyDeleted(count: Int)
    case groupCreated(count: Int)
    case groupCollecting(String)
    case groupCollectingStopped(String)
    case groupDeleted(String)
    case groupExportStarted(String)
    case groupExported(name: String, directoryPath: String, markdownPath: String, count: Int, missingImages: Int)
    case groupExportEmpty(String)
    case groupExportFailed(String, String)
    case addedToGroup(String, count: Int)
    case removedFromGroup(String)
    case favoritedRecords(Int)
    case unfavoritedRecords(Int)
    case pinFailed
    case recordDownloaded(url: URL)
    case recordDownloadFailed
    case persistenceFailed
    /// 目标 App 原生接收了拖放的内容。
    case dragAcceptedNatively
    /// 已通过合成 ⌘V 粘贴到目标 App。
    case dragPastedToTarget
    /// 找不到可用目标，内容只留在了剪贴板里。
    case dragCopiedToClipboardOnly
    /// 拖拽被取消，没有写入剪贴板也没有粘贴。
    case dragCancelled
    /// 降级粘贴需要辅助功能权限。
    case dragNeedsPermission
    /// 几条一起拖给了不接收拖放的应用。
    case dragSeveralNotAccepted
    case copiedImageOCRText
    case textTransformed(String)
    case pasteQueueStarted(count: Int, order: PasteQueueOrder)
    case agentDeliveryMessage(String)
    /// 点了一张还没传完的卡片。
    case stillReceiving(String)

    var message: String {
        switch self {
        case .todoCreated: L("待办已创建", "Todo created")
        case .qrCodeCreated: L("二维码已生成", "QR code generated")
        case .qrCodeCreatedAndCopied: L("二维码已生成并复制", "QR code generated and copied")
        case .recordDeleted: L("复制记录已删除", "History item deleted")
        case .todoDeleted: L("待办已删除", "Todo deleted")
        case .qrCodeCopied: L("二维码图片已复制", "QR image copied")
        case .qrCodeDeleted: L("二维码已删除", "QR code deleted")
        case .historyDeleted(let count): count > 0 ? L("已删除 \(count) 条记录", "Deleted \(count) items") : L("没有可删除的记录", "No items to delete")
        case .groupCreated(let count): count > 0 ? L("已新建收藏夹，放入 \(count) 条记录", "Created collection with \(count) items") : L("已新建收藏夹", "Collection created")
        case .groupCollecting(let name): L("正在收集到「\(name)」，之后复制的内容会自动放进去", "Collecting into \"\(name)\". New copies will be added automatically.")
        case .groupCollectingStopped(let name): L("已停止收集到「\(name)」", "Stopped collecting into \"\(name)\"")
        case .groupDeleted(let name): L("已删除收藏夹「\(name)」，里面的记录仍是收藏", "Deleted collection \"\(name)\". Its items remain favorited.")
        case .groupExportStarted(let name): L("正在后台导出「\(name)」…", "Exporting \"\(name)\" in background…")
        case .groupExported(let name, _, _, let count, let missingImages):
            missingImages > 0
                ? L("已导出「\(name)」（\(count) 条，\(missingImages) 张图片缺失）", "Exported \"\(name)\" (\(count) items, \(missingImages) missing images)")
                : L("已导出「\(name)」（\(count) 条）", "Exported \"\(name)\" (\(count) items)")
        case .groupExportEmpty(let name): L("收藏夹「\(name)」是空的，没有可导出的内容", "Collection \"\(name)\" is empty")
        case .groupExportFailed(let name, let reason): L("导出「\(name)」失败：\(reason)", "Failed to export \"\(name)\": \(reason)")
        case .addedToGroup(let name, let count): count > 1 ? L("已把 \(count) 条记录收藏到「\(name)」", "Added \(count) items to \"\(name)\"") : L("已收藏到「\(name)」", "Added to \"\(name)\"")
        case .removedFromGroup(let name): L("已移出「\(name)」", "Removed from \"\(name)\"")
        case .favoritedRecords(let count): L("已收藏 \(count) 条记录", "Favorited \(count) items")
        case .unfavoritedRecords(let count): L("已取消收藏 \(count) 条记录", "Unfavorited \(count) items")
        case .pinFailed: L("无法贴图，请选择有效的记录", "Cannot pin; select a valid item")
        case .recordDownloaded(let url): L("已下载到「\(url.deletingLastPathComponent().lastPathComponent)」", "Saved to \(url.deletingLastPathComponent().lastPathComponent)")
        case .recordDownloadFailed: L("下载失败，请检查文件或保存目录", "Download failed. Check the file and export folder.")
        case .persistenceFailed: L("数据库保存失败，操作已回滚", "Failed to save database; changes reverted")
        case .dragAcceptedNatively: L("已拖放到目标应用", "Dropped into target app")
        case .dragPastedToTarget: L("已粘贴到目标应用", "Pasted into target app")
        case .dragCopiedToClipboardOnly: L("已复制到剪贴板", "Copied to clipboard")
        case .dragCancelled: L("已取消拖放", "Drag cancelled")
        case .dragNeedsPermission: L("需要辅助功能权限才能粘贴到其他应用", "Accessibility permission is required to paste into other apps")
        case .dragSeveralNotAccepted: L("这个应用不能一次接收几条内容，请逐条拖过去", "This app can't take several items at once. Drag them one by one.")
        case .copiedImageOCRText: L("已复制图中文字", "Copied text from image")
        case .textTransformed(let summary): summary
        case .pasteQueueStarted(let count, let order):
            L("已加入\(order.shortLabel)顺序粘贴队列（\(count) 条）", "Started \(order.shortLabel) paste queue (\(count) items)")
        case .agentDeliveryMessage(let text): text
        case .stillReceiving(let title): L("「\(title)」还没传完，传完后就能粘贴", "\"\(title)\" is still arriving. You can paste it once it's done.")
        }
    }

    var systemImage: String {
        switch self {
        case .todoCreated, .groupExported: "checkmark.circle.fill"
        case .recordDownloaded: "arrow.down.circle.fill"
        case .qrCodeCreated, .qrCodeCreatedAndCopied, .qrCodeCopied: "qrcode"
        case .recordDeleted, .historyDeleted, .todoDeleted, .qrCodeDeleted, .groupDeleted: "trash.fill"
        case .groupCreated, .addedToGroup, .removedFromGroup: "folder.fill"
        case .groupCollecting, .groupCollectingStopped: "tray.and.arrow.down.fill"
        case .groupExportStarted: "square.and.arrow.up"
        case .groupExportEmpty: "folder"
        case .favoritedRecords, .unfavoritedRecords: "star.fill"
        case .pinFailed, .recordDownloadFailed, .persistenceFailed, .groupExportFailed: "exclamationmark.triangle.fill"
        case .dragAcceptedNatively, .dragPastedToTarget: "arrow.down.doc.fill"
        case .dragCopiedToClipboardOnly: "doc.on.clipboard"
        case .dragCancelled: "xmark.circle"
        case .dragNeedsPermission: "lock.shield"
        case .dragSeveralNotAccepted: "square.stack"
        case .copiedImageOCRText: "text.viewfinder"
        case .textTransformed: "wand.and.stars"
        case .pasteQueueStarted: "list.number"
        case .agentDeliveryMessage: "sparkles"
        case .stillReceiving: "lock.fill"
        }
    }

    var tint: Color {
        switch self {
        case .recordDeleted, .historyDeleted, .todoDeleted, .qrCodeDeleted, .pinFailed, .recordDownloadFailed, .persistenceFailed, .groupExportFailed: PanelDesign.danger
        case .todoCreated, .qrCodeCreated, .qrCodeCreatedAndCopied, .qrCodeCopied, .groupExported, .recordDownloaded: PanelDesign.success
        case .groupCreated, .addedToGroup, .groupCollecting, .groupExportStarted: PanelDesign.accent
        case .removedFromGroup, .groupCollectingStopped, .groupDeleted, .groupExportEmpty: PanelDesign.textMuted
        case .favoritedRecords, .unfavoritedRecords: PanelDesign.warning
        case .dragAcceptedNatively, .dragPastedToTarget: PanelDesign.accent
        case .dragCopiedToClipboardOnly, .dragCancelled, .stillReceiving: PanelDesign.textMuted
        case .dragNeedsPermission, .dragSeveralNotAccepted: PanelDesign.warning
        case .copiedImageOCRText, .textTransformed: PanelDesign.success
        case .pasteQueueStarted, .agentDeliveryMessage: PanelDesign.accent
        }
    }
}

/// 应用定位和图标读取可能触发系统服务，统一在后台串行处理。
actor SourceApplicationIconCache {
    static let shared = SourceApplicationIconCache()
    /// NSCache 本身线程安全；视图构建时同步查它，命中就不用先显示占位图再换。
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()
    private var missingBundleIdentifiers = Set<String>()

    /// 只查内存，不读系统服务。
    nonisolated static func cachedIcon(for bundleIdentifier: String) -> NSImage? {
        cache.object(forKey: bundleIdentifier as NSString)
    }

    /// 将 `NSWorkspace` 返回的多分辨率 `NSISIconImageRep`（最高 1024px）降采样为 32×32px 独立位图，
    /// 彻底脱离 IconServices / CoreUI 缓存（卡片来源徽标实际只绘制 13×13pt）。
    private static func makeCompactBadgeIcon(from source: NSImage, pixelSize: Int = 32) -> NSImage {
        let pointSize = NSSize(width: 16, height: 16)
        var proposedRect = NSRect(origin: .zero, size: pointSize)
        let scale = CGFloat(pixelSize) / pointSize.width
        let hints: [NSImageRep.HintKey: Any] = [
            .ctm: AffineTransform(scale: scale)
        ]
        guard let cgImage = source.cgImage(forProposedRect: &proposedRect, context: nil, hints: hints) else {
            return source
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return NSImage(cgImage: cgImage, size: pointSize)
        }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        guard let baked = context.makeImage() else {
            return NSImage(cgImage: cgImage, size: pointSize)
        }
        return NSImage(cgImage: baked, size: pointSize)
    }

    func icon(for bundleIdentifier: String) -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let key = bundleIdentifier as NSString
        let cache = Self.cache
        if let image = cache.object(forKey: key) {
            return image
        }
        if missingBundleIdentifiers.contains(bundleIdentifier) {
            return nil
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            if missingBundleIdentifiers.count >= 256 {
                missingBundleIdentifiers.removeAll(keepingCapacity: true)
            }
            missingBundleIdentifiers.insert(bundleIdentifier)
            return nil
        }
        let rawIcon = NSWorkspace.shared.icon(forFile: url.path)
        let image = Self.makeCompactBadgeIcon(from: rawIcon)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// 内容的来源，两种形态共用：在哪个应用里复制的；来自其他设备时，前面有那台设备颜色的圆点。
struct SourceApplicationBadge: View {
    var source: ClipboardSource
    @ObservedObject private var directory = SyncDeviceDirectory.shared
    @Environment(\.isPanelVisible) private var isPanelVisible
    /// 异步加载来源图标，绘制时只读取已完成的结果。
    @State private var icon: NSImage?
    /// 图标归属用于屏蔽路径切换后尚未取消的旧结果。
    @State private var loadedBundleIdentifier: String?

    /// 异步结果，或者内存缓存里已有的图标。
    private var resolvedIcon: NSImage? {
        guard let bundleIdentifier = source.applicationBundleIdentifier else { return nil }
        if loadedBundleIdentifier == bundleIdentifier, let icon { return icon }
        return SourceApplicationIconCache.cachedIcon(for: bundleIdentifier)
    }

    /// 应用的名字。那台设备没说是哪个应用时，写设备的名字。
    private var name: String {
        source.applicationName ?? source.device.map(directory.name(of:)) ?? L("未知来源", "Unknown")
    }

    var body: some View {
        let label = directory.label(for: source)
        HStack(spacing: 4) {
            if let device = source.device {
                SyncDeviceDot(color: directory.color(of: device))
            }
            if isPanelVisible, let icon = resolvedIcon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 13, height: 13)
            } else if source.device == nil {
                // 另一台设备上的应用这里可能没装，拿不到图标，那就只写名字。
                Image(appSymbol: "app")
                    .frame(width: 13, height: 13)
            }
            Text(name)
                .lineLimit(1)
        }
        .help(label.isEmpty ? L("未记录来源应用", "Source app not recorded") : label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.isEmpty ? name : label)
        .task(id: isPanelVisible ? source.applicationBundleIdentifier : nil) {
            guard !Task.isCancelled else { return }
            if icon != nil {
                icon = nil
                loadedBundleIdentifier = nil
            }
            guard isPanelVisible, let bundleIdentifier = source.applicationBundleIdentifier else { return }
            // 内存里已有就不必再走一趟 actor。
            guard SourceApplicationIconCache.cachedIcon(for: bundleIdentifier) == nil else { return }
            let image = await SourceApplicationIconCache.shared.icon(for: bundleIdentifier)
            guard !Task.isCancelled else { return }
            icon = image
            loadedBundleIdentifier = bundleIdentifier
        }
        .onDisappear {
            if icon != nil {
                icon = nil
                loadedBundleIdentifier = nil
            }
        }
    }
}

extension ClipboardSource {
    /// 截图、取色这类由 PastePlus 自己产生的内容。
    static var pastePlus: ClipboardSource {
        ClipboardSource(applicationName: "PastePlus", applicationBundleIdentifier: Bundle.main.bundleIdentifier)
    }
}
