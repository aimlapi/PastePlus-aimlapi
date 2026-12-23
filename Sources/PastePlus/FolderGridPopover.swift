import AppKit
import PastePlusCore
import SwiftUI

/// 网格里拖出记录时交给面板处理的回调。晾衣架支持拖出，标准卡片栏不传。
struct FolderTileDragHandlers {
    var began: (HistoryPanelItem, UUID) -> Void
    var ended: (HistoryPanelItem, UUID, NSPoint, NSDragOperation, ClotheslineDropPolicy.EndReason) -> Void
    var failed: () -> Void
}

/// 收藏夹的网格气泡：单击收藏夹卡片后，从卡片上方（面板贴在顶部时是下方）弹出，
/// 一格一格列出里面的记录，像 Dock 里文件夹的网格叠放。
///
/// 气泡是独立的小窗口，可以伸到面板外面；单击选中，双击或回车粘贴，
/// 右键和卡片一样，方向键移动，Esc 关闭。
struct FolderGridPopover: View {
    @ObservedObject var grid: FolderGridState
    @ObservedObject var appState: AppState
    var summary: ClipboardGroupSummary
    var drag: FolderTileDragHandlers?

    /// 气泡打开期间切换主题也要立刻重绘。
    @ObservedObject private var theme = PanelThemeController.shared

    static let tileWidth: CGFloat = 108
    static let tileHeight: CGFloat = 112
    static let spacing: CGFloat = 8
    static let maximumVisibleRows = 3
    /// 网格四周留白：格子的阴影和选中边框不会被滚动区域裁掉。
    static let gridInset: CGFloat = 4

    private var group: ClipboardGroup {
        appState.group(id: summary.id) ?? summary.group
    }

    private var tint: Color { ClipboardGroupColors.color(group.colorIndex) }

    private var memberCount: Int {
        grid.isLoaded ? grid.members.count : summary.memberCount
    }

    /// 列数随条数变化：少的时候不留大片空白，多的时候最多 5 列。
    private var columns: Int { min(5, max(3, memberCount)) }

    private var gridWidth: CGFloat {
        CGFloat(columns) * Self.tileWidth + CGFloat(columns - 1) * Self.spacing
    }

    private var gridHeight: CGFloat {
        let rows = max(1, Int(ceil(Double(max(1, memberCount)) / Double(columns))))
        let visible = min(rows, Self.maximumVisibleRows)
        return CGFloat(visible) * Self.tileHeight + CGFloat(visible - 1) * Self.spacing
    }

    var body: some View {
        let _ = theme.revision
        VStack(alignment: .leading, spacing: 10) {
            header
            content
                .frame(width: gridWidth + Self.gridInset * 2, height: gridHeight + Self.gridInset * 2, alignment: .top)
        }
        .padding(12)
        .background(KeyboardHandlingView { event in
            grid.handleKey(event, columns: columns)
        })
        .appColorScheme()
        // 气泡底色跟主题走：系统默认材质只认系统外观，深色主题配浅色系统时文字会看不清。
        .presentationBackground {
            NativeLiquidGlassBackground(
                shape: RoundedRectangle(cornerRadius: PanelDesign.radius, style: .continuous),
                layer: .card
            ) {
                PanelBackdrop(level: .elevated)
            }
        }
    }

    private dynamic var header: ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 10, height: 10)
            Text(group.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PanelDesign.textPrimary)
                .lineLimit(1)
            Text(L("\(memberCount) 条", "\(memberCount) items"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PanelDesign.textMuted)
            Spacer(minLength: 8)

            let isCollecting = appState.collectingGroupID == group.id
            Button {
                grid.onToggleCollecting(group)
            } label: {
                Image(appSymbol: isCollecting ? "stop.circle.fill" : "tray.and.arrow.down", pointSize: 12)
                    .foregroundStyle(isCollecting ? tint : PanelDesign.textMuted)
            }
            .buttonStyle(.plain)
            .help(isCollecting ? L("停止收集", "Stop Collecting") : L("开始收集：之后复制的内容自动放进来", "Start Collecting: automatically add future copies here"))

            let isExporting = appState.isExportingGroup(group.id)
            Button {
                grid.onExport(group)
            } label: {
                if isExporting {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                } else {
                    Image(appSymbol: "square.and.arrow.up", pointSize: 12)
                        .foregroundStyle(memberCount == 0 ? PanelDesign.textDim : PanelDesign.textMuted)
                }
            }
            .buttonStyle(.plain)
            .disabled(memberCount == 0 || isExporting)
            .help(isExporting ? L("正在后台导出…", "Exporting in background…") : L("导出为 Markdown", "Export as Markdown"))

            Button {
                grid.edit(group)
            } label: {
                Image(appSymbol: "pencil", pointSize: 12)
                    .foregroundStyle(PanelDesign.textMuted)
            }
            .buttonStyle(.plain)
            .help(L("重命名和颜色", "Rename & Color"))

            Button {
                grid.close()
            } label: {
                Image(appSymbol: "xmark", pointSize: 11)
                    .foregroundStyle(PanelDesign.textMuted)
            }
            .buttonStyle(.plain)
            .help(L("关闭（Esc）", "Close (Esc)"))
        }
        .frame(width: gridWidth)
        .padding(.horizontal, Self.gridInset)
    } }

    @ViewBuilder
    private dynamic var content: ViewPart<some View> { ViewPart {
        if !grid.isLoaded {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if grid.members.isEmpty {
            VStack(spacing: 6) {
                Image(appSymbol: "folder", pointSize: 22)
                    .foregroundStyle(PanelDesign.textDim)
                Text(L("收藏夹是空的", "Collection is empty"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)
                Text(L("右键记录选「收藏到」，就能放进来。", "Right-click any item and choose \"Add to Collection\" to add it here."))
                    .font(.system(size: 11))
                    .foregroundStyle(PanelDesign.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(Self.tileWidth), spacing: Self.spacing), count: columns),
                        spacing: Self.spacing
                    ) {
                        ForEach(grid.members) { record in
                            tile(record)
                                .id(record.id)
                        }
                    }
                    .padding(Self.gridInset)
                }
                .onChange(of: grid.selectedRecordID) {
                    guard let id = grid.selectedRecordID else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    } }

    private func tile(_ record: ClipboardRecord) -> some View {
        let item = HistoryPanelItem.member(groupID: group.id, record: record)
        return FolderTile(record: record, isSelected: grid.selectedRecordID == record.id)
            .frame(width: Self.tileWidth, height: Self.tileHeight)
            .overlay {
                ClotheslineDragSourceView(
                    record: drag == nil ? nil : record,
                    clickID: record.id,
                    onSelect: { _ in grid.selectedRecordID = record.id },
                    onDoubleTap: { modifiers in
                        grid.paste(record, stripFormatting: modifiers.contains(.shift))
                    },
                    onDragBegan: { sessionID in drag?.began(item, sessionID) },
                    onDragEnded: { sessionID, point, operation, reason in
                        drag?.ended(item, sessionID, point, operation, reason)
                    },
                    contextMenuItems: {
                        HistoryMenuActionTarget().menuItems(grid.menuEntries(group.id, record))
                    },
                    onHoverChange: { _ in },
                    onDragFailed: { drag?.failed() }
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(item.accessibilityLabel)
            .accessibilityHint(L("双击粘贴", "Double-click to paste"))
            .accessibilityAddTraits(grid.selectedRecordID == record.id ? .isSelected : [])
    }
}

/// 网格里的一格：上面是内容预览，下面一行是类型和时间。
///
/// 尺寸由格子自己固定：预览区先用固定大小的空容器占位，再把内容叠上去并裁掉溢出，
/// 大图按填充模式显示时不会把格子撑开。
private struct FolderTile: View {
    var record: ClipboardRecord
    var isSelected: Bool

    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }

    private static let previewHeight: CGFloat = 80

    var body: some View {
        let _ = themeRevision
        let colorInfo = HistoryRecordColorInfo(record: record)
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(width: FolderGridPopover.tileWidth, height: Self.previewHeight)
                .overlay { preview(colorInfo: colorInfo) }
                .clipped()
            HStack(spacing: 4) {
                Image(appSymbol: record.kind.panelFooterIcon, pointSize: 9)
                    .foregroundStyle(colorInfo?.mutedInk ?? record.kind.panelTint)
                Text(record.panelRelativeAge)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if record.isFavorite {
                    Image(appSymbol: "star.fill", pointSize: 8)
                        .foregroundStyle(colorInfo?.mutedInk ?? PanelDesign.warning)
                }
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(colorInfo?.mutedInk ?? PanelDesign.textMuted)
            .padding(.horizontal, 7)
            .frame(maxHeight: .infinity)
        }
        .frame(width: FolderGridPopover.tileWidth, height: FolderGridPopover.tileHeight)
        .background(colorInfo?.fill ?? PanelDesign.cardFill)
        .clipShape(PanelChromeShape(role: .card))
        // 边框整条画在格子里面：沿边缘居中描边时外侧一半会被相邻格子或滚动区域盖住，粗细就不均匀。
        .overlay(
            PanelChromeShape(role: .card)
                .strokeBorder(
                    isSelected ? PanelDesign.accent : PanelDesign.hairline,
                    lineWidth: isSelected ? PanelDesign.selectionBorderWidth : 1
                )
        )
        .shadow(
            color: PanelDesign.cardShadow(isSelected: isSelected),
            radius: PanelDesign.usesHardShadow ? 0 : (isSelected ? 5 : 2),
            x: PanelDesign.usesHardShadow ? 2 : 0,
            y: PanelDesign.usesHardShadow ? 2 : 1
        )
    }

    @ViewBuilder
    private dynamic func preview(colorInfo: HistoryRecordColorInfo?) -> ViewPart<some View> { ViewPart {
        switch record.kind {
        case .image:
            AsyncImagePreview(path: record.imagePath, maxPixelSize: 220) { image, didLoad in
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: FolderGridPopover.tileWidth, height: Self.previewHeight)
                } else {
                    Image(appSymbol: didLoad ? "photo.badge.exclamationmark" : "photo", pointSize: 16)
                        .foregroundStyle(PanelDesign.textDim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(PanelDesign.bgHighlight)
                }
            }
        case .link:
            VStack(alignment: .leading, spacing: 3) {
                if let host = record.urlString.flatMap(URL.init(string:))?.host() {
                    Label(host, appSymbol: "globe")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(PanelDesign.accentSecondary)
                        .lineLimit(1)
                }
                Text(record.preview)
                    .font(.system(size: 10))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(7)
        case .file:
            VStack(spacing: 4) {
                Image(appSymbol: "doc", pointSize: 18)
                    .foregroundStyle(PanelDesign.textDim)
                Text(URL(fileURLWithPath: record.filePaths.first ?? record.preview).lastPathComponent)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(PanelDesign.textMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(6)
        case .text:
            Text(record.preview)
                .font(.system(size: 10, weight: colorInfo == nil ? .regular : .semibold, design: colorInfo == nil ? .default : .monospaced))
                .foregroundStyle(colorInfo?.ink ?? PanelDesign.textPrimary)
                .lineLimit(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(7)
        }
    } }
}
