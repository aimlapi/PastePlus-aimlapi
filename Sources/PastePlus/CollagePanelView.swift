import AppKit
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

/// 拼图左侧列表的一张可选图片：来自 `.image` 记录，或从 `.file` 记录展开出的本地图片文件。
private struct CollageSourceItem: Identifiable, Hashable, Sendable {
    var id: String
    var path: String
}

/// 格子里的图片：来自剪贴板历史（带来源 ID）或从访达拖入的文件。
private struct CollageSlotImage: Hashable {
    var sourceID: String?
    var path: String
}

/// 拖入格子的内容：历史图片 ID、另一个格子，或访达文件。
private enum CollageDropPayload {
    case text(String)
    case file(URL)
}

private enum CollageWorkspaceMode: String {
    case grid
    case longPager
}

struct CollagePanelView: View {
    @ObservedObject var appState: AppState
    var onClose: () -> Void

    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isPanelVisible) private var isPanelVisible

    @State private var selectedTemplateID = CollageTemplateCatalog.default.id
    @State private var slotImages: [Int: CollageSlotImage] = [:]
    @State private var slotPlacements: [Int: CollageImagePlacement] = [:]
    @State private var selectedSlotID: Int?
    @State private var exportScale: CollageExportScale = .x2
    @State private var collageStyle = CollageStyle.default
    @State private var didLoadPreferences = false
    @State private var isRendering = false
    @State private var renderTask: Task<Void, Never>?
    @State private var statusMessage: String?
    @State private var statusTask: Task<Void, Never>?
    @State private var dragOverSlotID: Int?
    @State private var pagedImageSources: [CollageSourceItem] = []

    /// Canvas workspace viewport (preview only; does not affect export).
    @State private var viewportZoom: CGFloat = 1
    @State private var viewportOffset: CGSize = .zero
    @State private var isSpacePressed = false
    @State private var viewportPanSession = ViewportPanSession()
    @State private var viewportPinchSession = ViewportPinchSession()

    /// Smart Long-Image Pager state.
    @State private var workspaceMode: CollageWorkspaceMode = .grid
    @State private var pagerSourceImage: CollageSlotImage?
    @State private var pagerSourcePixelSize: CGSize?
    @State private var pagerAspect: LongImagePageAspectRatio = .threeByFour
    @State private var pagerAnalysis: CollageRenderer.LongImagePagerAnalysis?
    @State private var selectedPagerSliceIndex: Int = 0
    @State private var isAnalyzingPager = false
    @State private var isDropTargetedPager = false
    @State private var pagerAnalyzeTask: Task<Void, Never>?
    @State private var pagerAnalysisToken: UInt64 = 0
    @State private var defaultPagerPickTask: Task<Void, Never>?

    static let slotDragPrefix = "collage-slot:"

    private var selectedTemplate: CollageTemplate {
        CollageTemplateCatalog.template(id: selectedTemplateID) ?? CollageTemplateCatalog.default
    }

    private var imageSources: [CollageSourceItem] {
        pagedImageSources
    }

    private var selectedAspectID: String {
        CollageTemplateCatalog.aspectID(of: selectedTemplateID) ?? "1x1"
    }

    private var aspectSelection: Binding<String> {
        Binding(
            get: { selectedAspectID },
            set: { aspectID in
                selectedTemplateID = CollageTemplateCatalog.templateID(
                    switching: selectedTemplateID,
                    toAspectID: aspectID
                )
            }
        )
    }

    /// 当前比例下的版式，收藏的排在前面。
    private var templatesForAspect: [CollageTemplate] {
        CollageTemplateOrdering.ordered(
            templates: CollageTemplateCatalog.templates(aspectID: selectedAspectID),
            favoriteIDs: appState.settings.favoriteCollageTemplateIDs
        )
    }

    private var favoriteIDSet: Set<String> {
        Set(appState.settings.favoriteCollageTemplateIDs)
    }

    private var exportPixelLabel: String {
        let size = CollageExportSize.pixelSize(aspect: selectedTemplate.aspect, scale: exportScale)
        return "\(size.width) × \(size.height)"
    }

    private var filledSlotCount: Int {
        selectedTemplate.slots.filter { slotImages[$0.id] != nil }.count
    }

    /// 历史图片 → 所在格子序号（从 1 开始），用于缩略图角标。
    private var slotNumberBySourceID: [String: Int] {
        var result: [String: Int] = [:]
        for (slotID, image) in slotImages {
            guard let sourceID = image.sourceID else { continue }
            result[sourceID] = min(result[sourceID] ?? Int.max, slotID + 1)
        }
        return result
    }

    private var canAutoFill: Bool {
        guard filledSlotCount < selectedTemplate.slots.count else { return false }
        let used = Set(slotImages.values.compactMap(\.sourceID))
        return imageSources.contains { !used.contains($0.id) }
    }

    var body: some View {
        let _ = theme.revision
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .frame(height: 52)
                .background {
                    if PanelTheme.usesNativeLiquidGlass && !reduceTransparency {
                        let scale = 0.20 + 0.80 * NativeLiquidGlassPolicy.normalizedOpacity(PanelTheme.surfaceOpacity)
                        (PanelDesign.isDark
                            ? Color(red: 0.11, green: 0.13, blue: 0.17).opacity(0.45 * scale)
                            : Color.white.opacity(0.45 * scale))
                    } else {
                        PanelBackdrop(level: .elevated)
                    }
                }
            Rectangle().fill(PanelDesign.hairline).frame(height: 1)
            // 隐藏时卸载预览与交互监听，编辑状态仍保留在根视图。
            if isPanelVisible {
                HStack(spacing: 0) {
                    CollageSourcePanel(
                        imageSources: imageSources,
                        slotNumberBySourceID: slotNumberBySourceID,
                        selectedPagerSourceID: workspaceMode == .longPager ? pagerSourceImage?.sourceID : nil,
                        canAutoFill: canAutoFill && workspaceMode == .grid,
                        isLongPagerMode: workspaceMode == .longPager,
                        themeRevision: theme.revision,
                        onAutoFill: autoFill,
                        onSelectItem: { item in
                            if workspaceMode == .longPager {
                                selectPagerItem(item)
                            } else {
                                fillFromItem(item)
                            }
                        }
                    )
                    .equatable()
                    .frame(width: 212)
                    Rectangle().fill(PanelDesign.hairline).frame(width: 1)
                    Group {
                        if workspaceMode == .longPager {
                            longPagerCanvas
                        } else {
                            canvas
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Rectangle().fill(PanelDesign.hairline).frame(width: 1)
                    Group {
                        if workspaceMode == .longPager {
                            longPagerInspector
                        } else {
                            inspector
                        }
                    }
                    .frame(width: 252)
                }
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 940, minHeight: 600)
        .premiumPanelBackground()
        .appColorScheme()
        .background {
            if isPanelVisible {
                KeyboardHandlingView(onKeyDown: handleKey)
                SpaceKeyTracker(isPressed: $isSpacePressed)
            }
        }
        .task(id: isPanelVisible ? appState.historyRevision : nil) {
            guard isPanelVisible else { return }
            await reloadImagePage()
        }
        .overlay(alignment: .top) {
            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        Capsule(style: .continuous)
                            .fill(PanelDesign.bgElevated)
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(PanelDesign.borderSubtle, lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    )
                    .padding(.top, 62)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: statusMessage)
        .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: appState.settings.favoriteCollageTemplateIDs)
        .onAppear {
            loadCollagePreferencesIfNeeded()
        }
        .onChange(of: isPanelVisible) {
            if !isPanelVisible {
                isSpacePressed = false
                viewportPanSession.baseOffset = nil
                viewportPinchSession.baseZoom = nil
                dragOverSlotID = nil
                NSCursor.arrow.set()
                appState.requestIdleMemoryReclaim()
            }
        }
        .onChange(of: selectedTemplateID) {
            let template = selectedTemplate
            slotImages = CollageFillPolicy.reassignForTemplateChange(
                current: slotImages,
                newSlotCount: template.slots.count
            )
            slotPlacements = CollageFillPolicy.reassignPlacementsForTemplateChange(
                current: slotPlacements,
                newSlotCount: template.slots.count
            )
            if let selectedSlotID, selectedSlotID >= template.slots.count {
                self.selectedSlotID = nil
            }
            persistCollagePreferences()
        }
        .onChange(of: collageStyle) {
            persistCollagePreferences()
        }
        .onChange(of: exportScale) {
            persistCollagePreferences()
        }
        .onChange(of: workspaceMode) {
            if workspaceMode == .longPager {
                ensureDefaultPagerSource()
            }
        }
        .onChange(of: pagerAspect) {
            if let existing = pagerAnalysis, existing.path == pagerSourceImage?.path {
                let replanned = CollageRenderer.replanLongImagePages(from: existing, aspect: pagerAspect)
                pagerAnalysis = replanned
                selectedPagerSliceIndex = min(max(selectedPagerSliceIndex, 0), max(0, replanned.slices.count - 1))
            } else {
                schedulePagerAnalysis()
            }
        }
        .onDisappear {
            renderTask?.cancel()
            renderTask = nil
            pagerAnalyzeTask?.cancel()
            pagerAnalyzeTask = nil
            defaultPagerPickTask?.cancel()
            defaultPagerPickTask = nil
            isAnalyzingPager = false
            statusTask?.cancel()
            statusTask = nil
        }
        #if PASTEPLUS_DEBUG_TOOLS
        .onReceive(appState.debugUIControl.$collageCommand) { command in
            guard let command else { return }
            appState.debugUIControl.consumeCollageCommand(command)
            if let aspectID = command.aspectID {
                selectedTemplateID = CollageTemplateCatalog.templateID(
                    switching: selectedTemplateID,
                    toAspectID: aspectID
                )
            }
            if let templateID = command.templateID {
                selectedTemplateID = templateID
            }
            if let presetID = command.stylePresetID,
               let preset = CollageStylePreset.all.first(where: { $0.id == presetID }) {
                collageStyle = preset.style
            }
            if command.autoFill {
                Task { @MainActor in
                    await reloadImagePage()
                    autoFill()
                }
            }
        }
        .debugAutomationIdentifier(AccessibilityIdentifiers.collagePanel)
        #endif
    }

    /// 查询跟随视图任务取消，旧查询不能覆盖重新打开后的列表；
    /// 同时兼容 `.image` 记录与访达/历史中复制的单张或多张图片 `.file` 记录。
    private func reloadImagePage() async {
        let records = await appState.historyRecordWindow(
            kind: .image,
            pageSize: 100,
            maximumCount: 300
        )
        guard !Task.isCancelled else { return }
        let expanded = await Task.detached(priority: .utility) { () -> [CollageSourceItem] in
            var items: [CollageSourceItem] = []
            items.reserveCapacity(min(records.count, 300))
            var seenPaths = Set<String>()
            let maxItems = 300
            for record in records {
                if Task.isCancelled || items.count >= maxItems { break }
                switch record.kind {
                case .image:
                    guard let path = record.imagePath, !path.isEmpty else { continue }
                    if seenPaths.insert(path).inserted {
                        items.append(CollageSourceItem(id: record.id.uuidString, path: path))
                    }
                case .file:
                    let imagePaths = ClipboardImageFileClassifier.imageFilePaths(inFileRecordText: record.text)
                    for (index, path) in imagePaths.enumerated() {
                        if Task.isCancelled || items.count >= maxItems { break }
                        guard seenPaths.insert(path).inserted else { continue }
                        let url = URL(fileURLWithPath: path)
                        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                              values.isRegularFile == true else {
                            continue
                        }
                        items.append(CollageSourceItem(id: "\(record.id.uuidString)#\(index)", path: path))
                    }
                case .text, .link:
                    continue
                }
            }
            return items
        }.value
        guard !Task.isCancelled else { return }
        pagedImageSources = expanded
    }

    private func loadCollagePreferencesIfNeeded() {
        guard !didLoadPreferences else {
            return
        }
        didLoadPreferences = true
        let settings = appState.settings
        collageStyle = settings.collageStyle
        // Drop background path if the file was removed.
        if let path = collageStyle.backgroundImagePath,
           !FileManager.default.fileExists(atPath: path) {
            collageStyle.backgroundImagePath = nil
        }
        exportScale = settings.collageExportScale
        if CollageTemplateCatalog.template(id: settings.lastCollageTemplateID) != nil {
            selectedTemplateID = settings.lastCollageTemplateID
        } else {
            selectedTemplateID = CollageTemplateCatalog.default.id
        }
    }

    private func persistCollagePreferences() {
        guard didLoadPreferences else {
            return
        }
        let style = collageStyle
        let scale = exportScale
        let templateID = selectedTemplateID
        let current = appState.settings
        guard current.collageStyle != style
            || current.collageExportScale != scale
            || current.lastCollageTemplateID != templateID else {
            return
        }
        appState.updateSettings {
            $0.collageStyle = style
            $0.collageExportScale = scale
            $0.lastCollageTemplateID = templateID
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(appSymbol: "rectangle.grid.2x2", pointSize: 14)
                    .foregroundStyle(PanelDesign.accent)
                Text(L("拼图", "Collage"))
                    .font(PanelDesign.sectionTitleFont)
                    .foregroundStyle(PanelDesign.textPrimary)
            }

            SettingsSegmentedPicker(
                selection: $workspaceMode,
                options: [
                    .init(value: CollageWorkspaceMode.grid, title: L("拼图版式", "Grid")),
                    .init(value: CollageWorkspaceMode.longPager, title: L("长图分页", "Smart Pager"))
                ]
            )
            .fixedSize()
            .help(L("在宫格拼图与长图智能分页之间切换", "Switch between grid collage and smart long-image paging"))

            if workspaceMode == .grid {
                SettingsSegmentedPicker(
                    selection: aspectSelection,
                    options: CollageAspectPreset.all.map { .init(value: $0.id, title: $0.title) }
                )
                .fixedSize()
                .help(L("画布比例（切换时保留当前版式）", "Canvas aspect ratio (preserves current layout)"))

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Text(L("导出", "Export"))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .fixedSize()
                    CollageScalePicker(selection: $exportScale)
                    Text(exportPixelLabel)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(PanelDesign.textDim)
                        .frame(minWidth: 82, alignment: .leading)
                        .help(L("导出像素尺寸", "Export pixel dimensions"))
                }

                HStack(spacing: 6) {
                    CollageCommandButton(
                        title: L("复制", "Copy"),
                        systemImage: "doc.on.doc",
                        help: L("复制拼图到剪贴板（⌘C）", "Copy collage to clipboard (⌘C)"),
                        isEnabled: !isRendering
                    ) {
                        copyCollage()
                    }
                    CollageCommandButton(
                        title: isRendering ? L("合成中…", "Rendering…") : L("导出 \(appState.settings.imageExportFormat.displayName)", "Export \(appState.settings.imageExportFormat.displayName)"),
                        systemImage: isRendering ? "hourglass" : "square.and.arrow.down",
                        help: L("保存为 \(appState.settings.imageExportFormat.displayName)（⌘S）", "Save as \(appState.settings.imageExportFormat.displayName) (⌘S)"),
                        isProminent: true,
                        isEnabled: !isRendering
                    ) {
                        exportCollage()
                    }
                }
            } else {
                Spacer(minLength: 8)

                if let analysis = pagerAnalysis {
                    Text(L("共 \(analysis.slices.count) 页 · \(analysis.pixelWidth)×\(analysis.pixelHeight)", "\(analysis.slices.count) pages · \(analysis.pixelWidth)×\(analysis.pixelHeight)"))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(PanelDesign.textDim)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    CollageCommandButton(
                        title: L("复制当前页", "Copy Page"),
                        systemImage: "doc.on.doc",
                        help: L("复制当前选中页到剪贴板（⌘C）", "Copy selected page to clipboard (⌘C)"),
                        isEnabled: !isRendering && !isAnalyzingPager && !(pagerAnalysis?.slices.isEmpty ?? true)
                    ) {
                        copySelectedPagerSlice()
                    }
                    CollageCommandButton(
                        title: isRendering ? L("导出中…", "Exporting…") : L("导出全部页…", "Export All…"),
                        systemImage: isRendering ? "hourglass" : "square.and.arrow.down",
                        help: L("按 \(appState.settings.imageExportFormat.displayName) 批量导出全部分页到指定文件夹（⌘S）", "Batch-export all pages as \(appState.settings.imageExportFormat.displayName) (⌘S)"),
                        isProminent: true,
                        isEnabled: !isRendering && !isAnalyzingPager && !(pagerAnalysis?.slices.isEmpty ?? true)
                    ) {
                        exportAllPagerSlices()
                    }
                }
            }

            PanelToolbarIconButton(systemName: "xmark", helpText: L("关闭（Esc）", "Close (Esc)")) {
                onClose()
            }
        }
    }

    // MARK: - Canvas

    private var canvas: some View {
        GeometryReader { geometry in
            let workArea = CGRect(
                x: 28,
                y: 24,
                width: max(geometry.size.width - 56, 1),
                height: max(geometry.size.height - 24 - 72, 1)
            )
            let baseRect = letterboxedRect(in: workArea, aspect: selectedTemplate.aspect.value)
            let previewFactor = baseRect.height / Double(CollageExportSize.baseHeight)
            let laidOut = CollageStyleLayout.layoutSlots(
                template: selectedTemplate,
                canvasWidth: baseRect.width,
                canvasHeight: baseRect.height,
                style: collageStyle,
                styleScaleFactor: previewFactor
            )
            let canvasRadius = CollageStyleLayout.scaledLength(
                collageStyle.canvasCornerRadius,
                styleScaleFactor: previewFactor
            )
            let slotRadius = CollageStyleLayout.scaledLength(
                collageStyle.slotCornerRadius,
                styleScaleFactor: previewFactor
            )
            let borderWidth = CollageStyleLayout.scaledLength(
                collageStyle.borderWidth,
                styleScaleFactor: previewFactor
            )
            ZStack {
                // 工作区背景：点击空白处取消选中格子；原生液态玻璃下铺设沉稳非纯透画布避免壁纸干扰拼图配色。
                (PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                    ? NativeLiquidGlass.contentCanvasFill(
                        for: PanelDesign.bgBase,
                        reduceTransparency: reduceTransparency
                    )
                    : PanelDesign.bgBase)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedSlotID = nil }

                // Artboard (scaled / panned as a viewport).
                ZStack {
                    if collageStyle.backgroundColor.a < 0.999 {
                        CheckerboardBackground(cell: 8)
                    }
                    RoundedRectangle(cornerRadius: canvasRadius, style: .continuous)
                        .fill(Color(rgba: collageStyle.backgroundColor))

                    AsyncImagePreview(path: collageStyle.backgroundImagePath, maxPixelSize: 768) { image, _ in
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: baseRect.width, height: baseRect.height)
                                .clipped()
                        }
                    }

                    ForEach(laidOut) { laid in
                        let slotSize = CGSize(width: laid.width, height: laid.height)
                        slotView(
                            slotID: laid.id,
                            slotSize: slotSize,
                            cornerRadius: min(slotRadius, min(laid.width, laid.height) / 2),
                            borderWidth: borderWidth
                        )
                        .frame(width: slotSize.width, height: slotSize.height)
                        .position(
                            x: laid.x + laid.width / 2,
                            y: laid.y + laid.height / 2
                        )
                    }
                }
                .frame(width: baseRect.width, height: baseRect.height)
                .clipShape(RoundedRectangle(cornerRadius: max(canvasRadius, 0), style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
                .scaleEffect(viewportZoom, anchor: .center)
                .offset(viewportOffset)
                .position(x: baseRect.midX, y: baseRect.midY)
                // When space is held, block slot hit-testing so pan goes to the viewport.
                .allowsHitTesting(!isSpacePressed)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .highPriorityGesture(isSpacePressed ? viewportPanGesture : nil)
            .simultaneousGesture(isSpacePressed ? viewportMagnificationGesture : nil)
            .background {
                CollageScrollWheelCatcher(role: .viewport(isSpacePressed: isSpacePressed)) { delta in
                    let factor: CGFloat = delta > 0 ? 1.08 : (1 / 1.08)
                    adjustViewportZoom(by: factor)
                }
            }
            .onHover { hovering in
                if hovering, isSpacePressed {
                    NSCursor.openHand.set()
                } else if !hovering {
                    NSCursor.arrow.set()
                }
            }
            .onChange(of: isSpacePressed) {
                if isSpacePressed {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                    viewportPanSession.baseOffset = nil
                }
            }
            .overlay(alignment: .bottom) {
                HStack(alignment: .center) {
                    canvasContextBar
                    Spacer(minLength: 12)
                    viewportZoomControls
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .clipped()
    }

    /// 选中格子时显示格子操作，否则显示当前进度与操作提示。
    @ViewBuilder
    private var canvasContextBar: some View {
        if let selectedSlotID, selectedSlotID < selectedTemplate.slots.count {
            let hasImage = slotImages[selectedSlotID] != nil
            HStack(spacing: 2) {
                Text(L("格子 \(selectedSlotID + 1)", "Slot \(selectedSlotID + 1)"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .padding(.horizontal, 8)
                if hasImage {
                    CollageBarDivider()
                    CollageBarButton(title: L("适应", "Fit"), systemImage: "arrow.up.left.and.arrow.down.right", help: L("完整显示整张图片", "Fit entire image in slot")) {
                        fitSelectedSlot()
                    }
                    CollageBarButton(title: L("铺满", "Fill"), systemImage: "rectangle", help: L("铺满格子并居中", "Fill slot and center")) {
                        slotPlacements[selectedSlotID] = .identity
                    }
                    CollageBarDivider()
                    CollageBarButton(title: L("移除", "Remove"), systemImage: "trash", help: L("移除这张图片（⌫）", "Remove image (⌫)"), isDestructive: true) {
                        removeImage(from: selectedSlotID)
                    }
                } else {
                    Text(L("点击左侧图片填入此格", "Click an image on the left to fill this slot"))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .padding(.trailing, 8)
                }
            }
            .padding(4)
            .collageFloatingSurface()
        } else {
            HStack(spacing: 8) {
                Text("\(filledSlotCount)/\(selectedTemplate.slots.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        filledSlotCount == selectedTemplate.slots.count ? PanelDesign.success : PanelDesign.textSecondary
                    )
                Text(
                    filledSlotCount == 0
                        ? L("点击左侧图片依次填入，或使用「自动填充」", "Click images on the left to fill, or use Auto Fill")
                        : L("拖动图片调整位置 · 滚轮缩放 · 拖动左上角把手交换格子", "Drag to pan · Scroll to zoom · Drag top-left handle to swap")
                )
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
                .lineLimit(1)
                if !slotImages.isEmpty {
                    CollageBarDivider()
                    CollageBarButton(title: L("清空", "Clear"), systemImage: "trash", help: L("清空所有格子", "Clear all slots"), isDestructive: true) {
                        clearSlots()
                    }
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, slotImages.isEmpty ? 10 : 4)
            .padding(.vertical, slotImages.isEmpty ? 7 : 4)
            .collageFloatingSurface()
        }
    }

    private var viewportZoomControls: some View {
        HStack(spacing: 0) {
            CollageBarButton(systemImage: "minus", help: L("缩小画布", "Zoom Out")) {
                adjustViewportZoom(by: 1 / 1.15)
            }
            Button {
                resetViewport()
            } label: {
                Text("\(Int((viewportZoom * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(PanelDesign.textSecondary)
                    .monospacedDigit()
                    .frame(minWidth: 38, minHeight: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("预览缩放，点击还原（⌘0）。⌘/⌥ + 滚轮缩放，按住空格拖动平移；不影响导出", "Preview zoom — click to reset (⌘0). ⌘/⌥ + scroll to zoom, Space + drag to pan. Does not affect export."))
            CollageBarButton(systemImage: "plus", help: L("放大画布", "Zoom In")) {
                adjustViewportZoom(by: 1.15)
            }
        }
        .padding(4)
        .collageFloatingSurface()
    }

    private var viewportPanGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if viewportPanSession.baseOffset == nil {
                    viewportPanSession.baseOffset = viewportOffset
                    NSCursor.closedHand.set()
                }
                guard let base = viewportPanSession.baseOffset else {
                    return
                }
                viewportOffset = CGSize(
                    width: base.width + value.translation.width,
                    height: base.height + value.translation.height
                )
            }
            .onEnded { _ in
                viewportPanSession.baseOffset = nil
                if isSpacePressed {
                    NSCursor.openHand.set()
                }
            }
    }

    private var viewportMagnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { magnification in
                if viewportPinchSession.baseZoom == nil {
                    viewportPinchSession.baseZoom = viewportZoom
                }
                guard let base = viewportPinchSession.baseZoom else {
                    return
                }
                viewportZoom = min(max(base * magnification, 0.2), 5)
            }
            .onEnded { _ in
                viewportPinchSession.baseZoom = nil
            }
    }

    private func adjustViewportZoom(by factor: CGFloat) {
        let next = min(max(viewportZoom * factor, 0.2), 5)
        withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
            viewportZoom = next
        }
    }

    private func resetViewport() {
        withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
            viewportZoom = 1
            viewportOffset = .zero
        }
    }

    private func slotView(
        slotID: Int,
        slotSize: CGSize,
        cornerRadius: Double,
        borderWidth: Double
    ) -> some View {
        let slotImage = slotImages[slotID]
        let placement = slotPlacements[slotID] ?? .identity
        let isSelected = selectedSlotID == slotID
        let isDragTarget = dragOverSlotID == slotID

        return AsyncImagePreview(path: slotImage?.path, maxPixelSize: 768) { image, isLoaded in
            CollageSlotCell(
                image: image,
                hasAssignment: slotImage != nil,
                isImageLoaded: isLoaded,
                placement: placement,
                slotSize: slotSize,
                cornerRadius: cornerRadius,
                borderWidth: borderWidth,
                borderColor: Color(rgba: collageStyle.borderColor),
                isSelected: isSelected,
                isDragTarget: isDragTarget,
                slotIndex: slotID,
                interactionsEnabled: !isSpacePressed,
                onSelect: { selectedSlotID = slotID },
                onPlacementChange: { slotPlacements[slotID] = $0 },
                onRemove: { removeImage(from: slotID) },
                onDrop: { payloads in
                    handleDrop(payloads, on: slotID)
                },
                onDragTargetChange: { targeted in
                    dragOverSlotID = targeted ? slotID : (dragOverSlotID == slotID ? nil : dragOverSlotID)
                }
            )
        }
    }

    // MARK: - Smart Long-Image Pager Canvas & Inspector

    private var longPagerCanvas: some View {
        ZStack {
            (PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? NativeLiquidGlass.contentCanvasFill(
                    for: PanelDesign.bgBase,
                    reduceTransparency: reduceTransparency
                )
                : PanelDesign.bgBase)

            if let source = pagerSourceImage {
                GeometryReader { geometry in
                    let availableW = max(geometry.size.width - 56, 220)
                    let aspectHeight = pagerAnalysis.map {
                        availableW * CGFloat($0.pixelHeight) / CGFloat(max(1, $0.pixelWidth))
                    }
                    let artWidth = min(availableW, 460)
                    let artHeight: CGFloat = {
                        if let analysis = pagerAnalysis, analysis.pixelWidth > 0 {
                            return artWidth * CGFloat(analysis.pixelHeight) / CGFloat(analysis.pixelWidth)
                        }
                        if let size = pagerSourcePixelSize, size.width > 0 {
                            return artWidth * CGFloat(size.height) / CGFloat(size.width)
                        }
                        return max(artWidth * 1.4, (aspectHeight ?? 480) * 0.6)
                    }()

                    ScrollView {
                        VStack(spacing: 12) {
                            ZStack(alignment: .topLeading) {
                                AsyncImagePreview(path: source.path, maxPixelSize: 1600) { image, _ in
                                    if let image {
                                        Image(nsImage: image)
                                            .resizable()
                                            .interpolation(.high)
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: artWidth, height: artHeight)
                                    } else {
                                        Rectangle()
                                            .fill(PanelDesign.bgElevated)
                                            .frame(width: artWidth, height: artHeight)
                                            .overlay {
                                                ProgressView().controlSize(.small)
                                            }
                                    }
                                }

                                if let analysis = pagerAnalysis, analysis.pixelHeight > 0 {
                                    let scale = artHeight / CGFloat(analysis.pixelHeight)
                                    ForEach(analysis.slices) { slice in
                                        let sliceY = CGFloat(slice.startY) * scale
                                        let sliceH = max(18, CGFloat(slice.height) * scale)
                                        let isSelected = slice.index == selectedPagerSliceIndex

                                        Button {
                                            selectedPagerSliceIndex = slice.index
                                        } label: {
                                            ZStack(alignment: .topLeading) {
                                                Rectangle()
                                                    .fill(
                                                        isSelected
                                                            ? PanelDesign.accent.opacity(0.10)
                                                            : Color.clear
                                                    )
                                                    .overlay(
                                                        Rectangle()
                                                            .strokeBorder(
                                                                isSelected ? PanelDesign.accent : Color.clear,
                                                                lineWidth: 2
                                                            )
                                                    )

                                                HStack(spacing: 6) {
                                                    Text("P\(slice.pageNumber)")
                                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                                        .foregroundStyle(isSelected ? PanelDesign.accentForeground : PanelDesign.textPrimary)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background(
                                                            Capsule(style: .continuous)
                                                                .fill(isSelected ? PanelDesign.accent : PanelDesign.bgElevated.opacity(0.92))
                                                        )
                                                    Text("\(analysis.pixelWidth)×\(slice.height)")
                                                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                                        .foregroundStyle(PanelDesign.textPrimary)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(
                                                            Capsule(style: .continuous)
                                                                .fill(PanelDesign.bgElevated.opacity(0.88))
                                                        )
                                                }
                                                .padding(8)
                                            }
                                            .frame(width: artWidth, height: sliceH)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .offset(y: sliceY)

                                        if slice.index > 0 {
                                            Rectangle()
                                                .fill(Color.clear)
                                                .frame(width: artWidth, height: 2)
                                                .overlay(
                                                    Path { path in
                                                        path.move(to: .zero)
                                                        path.addLine(to: CGPoint(x: artWidth, y: 0))
                                                    }
                                                    .stroke(
                                                        PanelDesign.accent,
                                                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                                                    )
                                                )
                                                .offset(y: sliceY)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                }
                            }
                            .frame(width: artWidth, height: artHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(
                                        isDropTargetedPager ? PanelDesign.accent : PanelDesign.borderSubtle,
                                        lineWidth: isDropTargetedPager ? 2 : 1
                                    )
                            )
                            .shadow(color: .black.opacity(0.20), radius: 16, y: 6)
                            .padding(.vertical, 24)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(appSymbol: "scissors", pointSize: 28)
                        .foregroundStyle(PanelDesign.accent)
                    Text(L("长图智能分页", "Smart Long-Image Pager"))
                        .font(PanelDesign.sectionTitleFont)
                        .foregroundStyle(PanelDesign.textPrimary)
                    Text(L("点击左侧长截图或拖入任意图片，自动识别段落空白处切分，避免截断一行文字。", "Click a long screenshot on the left or drop an image here. Automatically snaps cuts to whitespace gaps to avoid slicing through text."))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                    CollageCommandButton(
                        title: L("选择图片文件…", "Choose Image File…"),
                        systemImage: "photo",
                        help: L("从磁盘选择长图进行智能分页", "Choose a long image file from disk")
                    ) {
                        pickPagerSourceFile()
                    }
                }
                .padding(24)
            }
        }
        .onDrop(of: [.fileURL, .text], isTargeted: $isDropTargetedPager) { providers in
            Task { @MainActor in
                let payloads = await CollageDropLoader.load(providers)
                handlePagerDrop(payloads)
            }
            return true
        }
        .overlay(alignment: .bottom) {
            if let analysis = pagerAnalysis {
                HStack(spacing: 8) {
                    Text(L("共 \(analysis.slices.count) 页", "\(analysis.slices.count) pages"))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(PanelDesign.accent)
                    Text(
                        analysis.slices.count <= 1
                            ? L("当前图片高度适合单页展示，无需切分", "Image fits in a single page at this ratio")
                            : L("切线已避开文字行 · 点击预览页或右侧卡片切换", "Cuts aligned to whitespace gaps · Click any page to select")
                    )
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
                    .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .collageFloatingSurface()
                .padding(.bottom, 14)
            }
        }
    }

    private var longPagerInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CollageInspectorSection(title: L("目标比例", "Page Ratio")) {
                    EmptyView()
                } content: {
                    VStack(spacing: 6) {
                        ForEach(LongImagePageAspectRatio.allCases) { ratio in
                            let isSelected = ratio == pagerAspect
                            Button {
                                pagerAspect = ratio
                            } label: {
                                HStack {
                                    Text(ratio.title)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textSecondary)
                                    Spacer()
                                    Text(ratio.shortLabel)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(isSelected ? PanelDesign.accent : PanelDesign.textDim)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    PanelChromeShape(role: .control, corner: 7)
                                        .fill(isSelected ? PanelDesign.accent.opacity(0.12) : PanelDesign.bgHighlight)
                                )
                                .overlay(
                                    PanelChromeBorder(
                                        role: .control,
                                        color: isSelected ? PanelDesign.accent : PanelDesign.borderSubtle,
                                        calibrationColor: PanelDesign.accentSecondary,
                                        corner: 7
                                    )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(L("自动在目标高度附近寻找最平滑空白行切分，尽量不把同一行文字切到两页。", "Finds the quietest whitespace gap near each target page height so text lines stay intact."))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let source = pagerSourceImage {
                    CollageInspectorSection(title: L("原图", "Source")) {
                        Button(L("换图…", "Change…")) {
                            pickPagerSourceFile()
                        }
                        .buttonStyle(.plain)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.accent)
                    } content: {
                        HStack {
                            Text(URL(fileURLWithPath: source.path).lastPathComponent)
                                .font(PanelDesign.captionFont)
                                .foregroundStyle(PanelDesign.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if let analysis = pagerAnalysis {
                                Text("\(analysis.pixelWidth)×\(analysis.pixelHeight)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(PanelDesign.textDim)
                            }
                        }
                    }
                }

                if isAnalyzingPager {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("正在分析空白行边界…", "Analyzing whitespace valleys…"))
                            .font(PanelDesign.captionFont)
                            .foregroundStyle(PanelDesign.textMuted)
                    }
                } else if let analysis = pagerAnalysis {
                    CollageInspectorSection(title: L("分页结果", "Pages")) {
                        Text(L("\(analysis.slices.count) 页", "\(analysis.slices.count)"))
                            .font(PanelDesign.captionFont)
                            .foregroundStyle(PanelDesign.textDim)
                    } content: {
                        VStack(spacing: 6) {
                            ForEach(analysis.slices) { slice in
                                let isSelected = slice.index == selectedPagerSliceIndex
                                HStack(spacing: 8) {
                                    Button {
                                        selectedPagerSliceIndex = slice.index
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text("P\(slice.pageNumber)")
                                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                                .foregroundStyle(isSelected ? PanelDesign.accentForeground : PanelDesign.textPrimary)
                                                .frame(minWidth: 26)
                                                .padding(.vertical, 3)
                                                .background(
                                                    Capsule(style: .continuous)
                                                        .fill(isSelected ? PanelDesign.accent : PanelDesign.bgHighlight)
                                                )
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text("\(analysis.pixelWidth) × \(slice.height)")
                                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(PanelDesign.textPrimary)
                                                Text("y: \(slice.startY)–\(slice.endY)")
                                                    .font(.system(size: 9.5, design: .monospaced))
                                                    .foregroundStyle(PanelDesign.textDim)
                                            }
                                            Spacer(minLength: 4)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    CollageCommandButton(
                                        title: L("复制", "Copy"),
                                        systemImage: "doc.on.doc",
                                        help: L("复制第 \(slice.pageNumber) 页", "Copy page \(slice.pageNumber)"),
                                        isCompact: true,
                                        isEnabled: !isRendering
                                    ) {
                                        selectedPagerSliceIndex = slice.index
                                        copyPagerSlice(at: slice.index)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    PanelChromeShape(role: .control, corner: 8)
                                        .fill(isSelected ? PanelDesign.accent.opacity(0.08) : PanelDesign.bgHighlight.opacity(0.6))
                                )
                                .overlay(
                                    PanelChromeBorder(
                                        role: .control,
                                        color: isSelected ? PanelDesign.accent : PanelDesign.borderSubtle,
                                        calibrationColor: PanelDesign.accentSecondary,
                                        corner: 8
                                    )
                                )
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(
            PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? NativeLiquidGlass.contentCanvasFill(
                    for: PanelDesign.bgSidebar,
                    reduceTransparency: reduceTransparency
                )
                : PanelDesign.bgSidebar
        )
    }

    // MARK: - Inspector

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CollageLayoutGridSection(
                    slotCount: selectedTemplate.slots.count,
                    templates: templatesForAspect,
                    selectedTemplateID: selectedTemplateID,
                    favoriteIDSet: favoriteIDSet,
                    themeRevision: theme.revision,
                    onSelect: { selectedTemplateID = $0 },
                    onToggleFavorite: toggleFavorite
                )
                .equatable()

                CollageInspectorSection(title: L("风格", "Style")) {
                    Button(L("重置", "Reset")) {
                        collageStyle = CollageStyle(backgroundImagePath: collageStyle.backgroundImagePath)
                    }
                    .buttonStyle(.plain)
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.accent)
                    .help(L("恢复无缝样式（保留背景图）", "Reset to seamless style (keeps background image)"))
                } content: {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 64), spacing: 6)],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(CollageStylePreset.all) { preset in
                            CollagePresetChip(
                                preset: preset,
                                isSelected: preset.matches(collageStyle)
                            ) {
                                withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                                    collageStyle = preset.applied(to: collageStyle)
                                }
                            }
                        }
                    }
                    VStack(spacing: 12) {
                        CollageSliderRow(title: L("格子间距", "Slot Spacing"), value: $collageStyle.slotSpacing, range: 0...80)
                        CollageSliderRow(title: L("外边距", "Outer Padding"), value: $collageStyle.outerPadding, range: 0...80)
                        CollageSliderRow(title: L("格子圆角", "Slot Radius"), value: $collageStyle.slotCornerRadius, range: 0...80)
                        CollageSliderRow(title: L("画布圆角", "Canvas Radius"), value: $collageStyle.canvasCornerRadius, range: 0...80)
                        CollageSliderRow(title: L("边框粗细", "Border Width"), value: $collageStyle.borderWidth, range: 0...24)
                    }
                    .padding(.top, 4)
                }

                CollageInspectorSection(title: L("颜色", "Colors")) {
                    EmptyView()
                } content: {
                    CollageColorRow(title: L("背景", "Fill"), color: $collageStyle.backgroundColor)
                    CollageColorRow(title: L("边框", "Border"), color: $collageStyle.borderColor)
                        .opacity(collageStyle.borderWidth > 0.25 ? 1 : 0.5)
                        .help(collageStyle.borderWidth > 0.25 ? L("边框颜色", "Border color") : L("先调大边框粗细", "Increase border width first"))
                }

                CollageInspectorSection(title: L("背景图", "Background Image")) {
                    EmptyView()
                } content: {
                    backgroundImageRow
                }
            }
            .padding(14)
        }
        .background(
            PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? NativeLiquidGlass.contentCanvasFill(
                    for: PanelDesign.bgSidebar,
                    reduceTransparency: reduceTransparency
                )
                : PanelDesign.bgSidebar
        )
    }

    @ViewBuilder
    private var backgroundImageRow: some View {
        if let path = collageStyle.backgroundImagePath {
            HStack(spacing: 10) {
                AsyncImagePreview(path: path, maxPixelSize: 120) { image, _ in
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        PanelDesign.bgHighlight
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(PanelDesign.borderSubtle, lineWidth: 1)
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 10) {
                        Button(L("更换", "Replace")) { pickBackgroundImage() }
                            .foregroundStyle(PanelDesign.accent)
                        Button(L("移除", "Remove")) { collageStyle.backgroundImagePath = nil }
                            .foregroundStyle(PanelDesign.danger)
                    }
                    .buttonStyle(.plain)
                    .font(PanelDesign.captionFont.weight(.semibold))
                }
            }
        } else {
            CollageCommandButton(
                title: L("选择图片…", "Choose Image…"),
                systemImage: "photo",
                help: L("选择铺在格子后面的背景图", "Choose a background image behind the slots"),
                isFullWidth: true
            ) {
                pickBackgroundImage()
            }
        }
    }

    private func pickBackgroundImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L("选择拼图背景图", "Choose Collage Background Image")
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        collageStyle.backgroundImagePath = url.path
    }

    private func toggleFavorite(_ id: String) {
        let next = CollageTemplateOrdering.togglingFavorite(
            id: id,
            in: appState.settings.favoriteCollageTemplateIDs
        )
        appState.updateSettings { $0.favoriteCollageTemplateIDs = next }
    }

    // MARK: - Long-Image Pager Actions

    private func ensureDefaultPagerSource() {
        if pagerSourceImage != nil {
            if pagerAnalysis == nil && !isAnalyzingPager {
                schedulePagerAnalysis()
            }
            return
        }
        if let selectedSlotID, let existing = slotImages[selectedSlotID] {
            pagerSourceImage = existing
            pagerSourcePixelSize = nil
            schedulePagerAnalysis()
            return
        }
        if let firstAssigned = slotImages.sorted(by: { $0.key < $1.key }).first?.value {
            pagerSourceImage = firstAssigned
            pagerSourcePixelSize = nil
            schedulePagerAnalysis()
            return
        }
        let candidates: [(id: String, path: String)] = imageSources.prefix(24).map { ($0.id, $0.path) }
        guard !candidates.isEmpty else { return }

        defaultPagerPickTask?.cancel()
        defaultPagerPickTask = Task { @MainActor in
            let work = Task.detached(priority: .userInitiated) { () -> (id: String, path: String, size: CGSize?)? in
                var best: (id: String, path: String, size: CGSize?)?
                var bestAspectRatio = 0.0
                for candidate in candidates {
                    if Task.isCancelled { return nil }
                    guard let rawSize = ImagePreviewCache.pixelSize(at: candidate.path),
                          rawSize.width > 0 else {
                        continue
                    }
                    let cgSize = CGSize(width: rawSize.width, height: rawSize.height)
                    let aspect = Double(rawSize.height) / Double(rawSize.width)
                    if best == nil || aspect > bestAspectRatio {
                        best = (candidate.id, candidate.path, cgSize)
                        bestAspectRatio = aspect
                    }
                }
                if let best {
                    return best
                }
                guard let fallback = candidates.first else { return nil }
                return (fallback.id, fallback.path, nil)
            }
            let picked = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, pagerSourceImage == nil, let picked else { return }
            defaultPagerPickTask = nil
            pagerSourceImage = CollageSlotImage(sourceID: picked.id, path: picked.path)
            pagerSourcePixelSize = picked.size
            selectedPagerSliceIndex = 0
            schedulePagerAnalysis()
        }
    }

    private func selectPagerItem(_ item: CollageSourceItem) {
        defaultPagerPickTask?.cancel()
        defaultPagerPickTask = nil
        pagerSourceImage = CollageSlotImage(sourceID: item.id, path: item.path)
        pagerSourcePixelSize = nil
        selectedPagerSliceIndex = 0
        schedulePagerAnalysis()
    }

    private func pickPagerSourceFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = L("选择需要分页的长图", "Choose Long Image for Paging")
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        defaultPagerPickTask?.cancel()
        defaultPagerPickTask = nil
        pagerSourceImage = CollageSlotImage(sourceID: nil, path: url.path)
        pagerSourcePixelSize = nil
        selectedPagerSliceIndex = 0
        schedulePagerAnalysis()
    }

    private func handlePagerDrop(_ payloads: [CollageDropPayload]) {
        for payload in payloads {
            switch payload {
            case let .text(raw):
                if let item = imageSources.first(where: { $0.id == raw }) {
                    defaultPagerPickTask?.cancel()
                    defaultPagerPickTask = nil
                    pagerSourceImage = CollageSlotImage(sourceID: item.id, path: item.path)
                    pagerSourcePixelSize = nil
                    selectedPagerSliceIndex = 0
                    schedulePagerAnalysis()
                    return
                }
            case let .file(url):
                if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
                    defaultPagerPickTask?.cancel()
                    defaultPagerPickTask = nil
                    pagerSourceImage = CollageSlotImage(sourceID: nil, path: url.path)
                    pagerSourcePixelSize = nil
                    selectedPagerSliceIndex = 0
                    schedulePagerAnalysis()
                    return
                }
            }
        }
        showStatus(L("只能拖入图片文件", "Only image files can be dropped here"))
    }

    private func schedulePagerAnalysis() {
        pagerAnalyzeTask?.cancel()
        pagerAnalyzeTask = nil
        pagerAnalysisToken &+= 1
        let token = pagerAnalysisToken
        let sourceChanged = pagerAnalysis?.path != pagerSourceImage?.path
        pagerAnalysis = nil
        if sourceChanged {
            selectedPagerSliceIndex = 0
        }
        guard let source = pagerSourceImage else {
            pagerSourcePixelSize = nil
            isAnalyzingPager = false
            return
        }
        let path = source.path
        let aspect = pagerAspect
        isAnalyzingPager = true
        pagerAnalyzeTask = Task { @MainActor in
            let work = Task.detached(priority: .userInitiated) { () -> (analysis: CollageRenderer.LongImagePagerAnalysis?, pixelSize: CGSize?) in
                guard !Task.isCancelled else { return (nil, nil) }
                let rawSize = ImagePreviewCache.pixelSize(at: path).map {
                    CGSize(width: $0.width, height: $0.height)
                }
                let analysis = CollageRenderer.analyzeLongImagePages(at: path, aspect: aspect)
                return (analysis, rawSize)
            }
            let outcome = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled, pagerAnalysisToken == token else { return }
            isAnalyzingPager = false
            pagerAnalyzeTask = nil
            pagerAnalysis = outcome.analysis
            if let analysis = outcome.analysis {
                pagerSourcePixelSize = CGSize(width: analysis.pixelWidth, height: analysis.pixelHeight)
            } else {
                pagerSourcePixelSize = outcome.pixelSize
            }
            if let count = outcome.analysis?.slices.count, count > 0 {
                selectedPagerSliceIndex = min(max(selectedPagerSliceIndex, 0), count - 1)
            } else {
                selectedPagerSliceIndex = 0
            }
        }
    }

    private func copySelectedPagerSlice() {
        copyPagerSlice(at: selectedPagerSliceIndex)
    }

    private func copyPagerSlice(at sliceIndex: Int) {
        guard !isRendering,
              !isAnalyzingPager,
              let source = pagerSourceImage,
              let analysis = pagerAnalysis,
              analysis.slices.contains(where: { $0.index == sliceIndex }) else {
            return
        }
        isRendering = true
        let path = source.path
        let slices = analysis.slices
        renderTask?.cancel()
        renderTask = Task { @MainActor in
            let work = Task.detached(priority: .userInitiated) {
                CollageRenderer.exportLongImageSlices(
                    at: path,
                    slices: slices,
                    format: .png,
                    onlyIndex: sliceIndex
                )
            }
            let exported = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            renderTask = nil
            isRendering = false
            guard !Task.isCancelled else { return }
            guard let item = exported?.first else {
                showStatus(L("切片复制失败，请重试", "Could not copy page slice. Please try again."))
                return
            }
            if ClipboardCoordinator.shared.writePNG(
                item.data,
                policy: .ingestOnce(.image(data: item.data, fileExtension: "png"))
            ) {
                showStatus(L("已复制第 \(item.slice.pageNumber) 页（\(analysis.pixelWidth)×\(item.slice.height)）", "Copied page \(item.slice.pageNumber) (\(analysis.pixelWidth)×\(item.slice.height))"))
            } else {
                showStatus(L("无法写入系统剪贴板", "Could not write to system clipboard"))
            }
        }
    }

    private func exportAllPagerSlices() {
        guard !isRendering,
              !isAnalyzingPager,
              let source = pagerSourceImage,
              let analysis = pagerAnalysis,
              !analysis.slices.isEmpty else {
            return
        }

        let exportFormat = appState.settings.imageExportFormat
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = L("选择长图分页导出文件夹", "Choose Export Folder for Pages")
        panel.prompt = L("导出 \(analysis.slices.count) 页", "Export \(analysis.slices.count) Pages")
        panel.directoryURL = ClipboardRecordExport.resolvedDirectory(
            configuredPath: appState.settings.exportDirectoryPath
        )
        guard panel.runModal() == .OK, let folderURL = panel.url else {
            return
        }

        isRendering = true
        let path = source.path
        let slices = analysis.slices
        let basePrefix = "\(L("长图分页", "Paged"))-\(Self.exportDateFormatter.string(from: Date()))"

        renderTask?.cancel()
        renderTask = Task { @MainActor in
            let work = Task.detached(priority: .userInitiated) { () -> Int in
                let fm = FileManager.default
                var uniquePrefix = basePrefix
                var suffix = 2
                while slices.contains(where: { slice in
                    let candidateName = String(
                        format: "%@-P%02d.%@",
                        uniquePrefix,
                        slice.pageNumber,
                        exportFormat.pathExtension
                    )
                    return fm.fileExists(atPath: folderURL.appendingPathComponent(candidateName).path)
                }) {
                    uniquePrefix = "\(basePrefix)-\(suffix)"
                    suffix += 1
                }

                var writtenURLs: [URL] = []
                let ok = CollageRenderer.exportLongImageSlices(
                    at: path,
                    slices: slices,
                    format: exportFormat
                ) { slice, data in
                    let filename = String(
                        format: "%@-P%02d.%@",
                        uniquePrefix,
                        slice.pageNumber,
                        exportFormat.pathExtension
                    )
                    let targetURL = folderURL.appendingPathComponent(filename)
                    try data.write(to: targetURL, options: .atomic)
                    writtenURLs.append(targetURL)
                }
                if !ok {
                    for url in writtenURLs {
                        try? fm.removeItem(at: url)
                    }
                    return -1
                }
                return writtenURLs.count
            }
            let exported = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            renderTask = nil
            isRendering = false
            guard !Task.isCancelled else { return }
            if exported > 0 {
                showStatus(L("已导出 \(exported) 页到「\(folderURL.lastPathComponent)」", "Exported \(exported) pages to \"\(folderURL.lastPathComponent)\""))
            } else {
                showStatus(L("分页导出失败，请检查写入权限", "Failed to export pages. Check folder permissions."))
            }
        }
    }

    // MARK: - Slot editing

    private func fillFromItem(_ item: CollageSourceItem) {
        let previous = slotImages
        slotImages = CollageFillPolicy.assignmentsAfterClick(
            current: slotImages,
            slotCount: selectedTemplate.slots.count,
            selectedSlot: selectedSlotID,
            recordID: CollageSlotImage(sourceID: item.id, path: item.path)
        )
        // Reset placement for slots whose image actually changed.
        for (slotID, assigned) in slotImages where previous[slotID] != assigned {
            slotPlacements[slotID] = .identity
        }
        if let empty = selectedTemplate.slots.first(where: { slotImages[$0.id] == nil }) {
            selectedSlotID = empty.id
        } else if selectedSlotID == nil {
            selectedSlotID = selectedTemplate.slots.last?.id
        }
    }

    private func autoFill() {
        let candidates = imageSources.map { CollageSlotImage(sourceID: $0.id, path: $0.path) }
        let previous = slotImages
        slotImages = CollageFillPolicy.autoFilled(
            current: slotImages,
            slotCount: selectedTemplate.slots.count,
            candidates: candidates
        )
        let added = slotImages.keys.filter { previous[$0] == nil }
        for slotID in added {
            slotPlacements[slotID] = .identity
        }
        selectedSlotID = nil
        if !added.isEmpty {
            showStatus(L("已填入 \(added.count) 张图片", "Filled \(added.count) images"))
        }
    }

    private func assign(_ image: CollageSlotImage, to slotID: Int) {
        slotImages[slotID] = image
        slotPlacements[slotID] = .identity
        selectedSlotID = slotID
        dragOverSlotID = nil
    }

    private func removeImage(from slotID: Int) {
        slotImages.removeValue(forKey: slotID)
        slotPlacements.removeValue(forKey: slotID)
    }

    private func fitSelectedSlot() {
        guard let selectedSlotID,
              let path = slotImages[selectedSlotID]?.path,
              let size = ImagePreviewCache.pixelSize(at: path),
              let slot = selectedTemplate.slots.first(where: { $0.id == selectedSlotID }) else {
            return
        }
        // 比例与格子大小无关，用 1x 导出尺寸下的格子计算即可。
        let canvas = CollageExportSize.pixelSize(aspect: selectedTemplate.aspect, scale: .x1)
        let laidOut = CollageStyleLayout.layoutSlots(
            template: selectedTemplate,
            canvasWidth: Double(canvas.width),
            canvasHeight: Double(canvas.height),
            style: collageStyle,
            exportScale: .x1
        ).first { $0.id == slot.id }
        guard let laidOut else { return }
        let zoom = CollagePlacementMath.fitZoom(
            imageWidth: Double(size.width),
            imageHeight: Double(size.height),
            slotWidth: laidOut.width,
            slotHeight: laidOut.height
        )
        slotPlacements[selectedSlotID] = CollageImagePlacement(zoom: zoom)
    }

    private func handleDrop(_ payloads: [CollageDropPayload], on slotID: Int) {
        dragOverSlotID = nil
        var files: [URL] = []
        for payload in payloads {
            switch payload {
            case let .text(raw):
                if raw.hasPrefix(Self.slotDragPrefix),
                   let source = Int(raw.dropFirst(Self.slotDragPrefix.count)) {
                    swapSlots(source, slotID)
                    return
                }
                if let item = imageSources.first(where: { $0.id == raw }) {
                    assign(CollageSlotImage(sourceID: item.id, path: item.path), to: slotID)
                    return
                }
            case let .file(url):
                if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
                    files.append(url)
                }
            }
        }
        guard let first = files.first else {
            if payloads.contains(where: { if case .file = $0 { return true } else { return false } }) {
                showStatus(L("只能拖入图片文件", "Only image files can be dropped here"))
            }
            return
        }
        assign(CollageSlotImage(sourceID: nil, path: first.path), to: slotID)
        // 多个文件依次填入后续空格。
        var remaining = files.dropFirst().map { CollageSlotImage(sourceID: nil, path: $0.path) }[...]
        for slot in selectedTemplate.slots where slotImages[slot.id] == nil {
            guard let next = remaining.popFirst() else { break }
            slotImages[slot.id] = next
            slotPlacements[slot.id] = .identity
        }
    }

    private func swapSlots(_ first: Int, _ second: Int) {
        guard first != second else { return }
        withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
            slotImages = CollageFillPolicy.swapped(slotImages, first, second)
            slotPlacements = CollageFillPolicy.swapped(slotPlacements, first, second)
        }
        selectedSlotID = second
    }

    private func clearSlots() {
        slotImages = [:]
        slotPlacements = [:]
        selectedSlotID = nil
        showStatus(L("已清空拼图", "Cleared collage"))
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.isEditingText {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            switch event.keyCode {
            case 8: // C
                if workspaceMode == .longPager {
                    guard !isAnalyzingPager, pagerAnalysis != nil else { return true }
                    copySelectedPagerSlice()
                } else {
                    copyCollage()
                }
                return true
            case 1: // S
                if workspaceMode == .longPager {
                    guard !isAnalyzingPager, pagerAnalysis != nil else { return true }
                    exportAllPagerSlices()
                } else {
                    exportCollage()
                }
                return true
            case 29: // 0
                resetViewport()
                return true
            default:
                return false
            }
        }
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if workspaceMode == .longPager {
            switch event.keyCode {
            case 125, 124: // ↓ / → next slice
                guard !isAnalyzingPager, let count = pagerAnalysis?.slices.count, count > 0 else { return false }
                selectedPagerSliceIndex = (selectedPagerSliceIndex + 1) % count
                return true
            case 126, 123: // ↑ / ← previous slice
                guard !isAnalyzingPager, let count = pagerAnalysis?.slices.count, count > 0 else { return false }
                selectedPagerSliceIndex = (selectedPagerSliceIndex - 1 + count) % count
                return true
            case 53: // escape
                onClose()
                return true
            default:
                return false
            }
        }
        switch event.keyCode {
        case 51, 117: // delete / forward delete
            guard let selectedSlotID, slotImages[selectedSlotID] != nil else {
                return false
            }
            removeImage(from: selectedSlotID)
            return true
        case 123, 124: // ← / → 切换选中格子
            let count = selectedTemplate.slots.count
            guard count > 0 else { return false }
            let step = event.keyCode == 124 ? 1 : -1
            let current = selectedSlotID ?? (step > 0 ? -1 : count)
            selectedSlotID = (current + step + count) % count
            return true
        case 53: // escape
            if selectedSlotID != nil {
                selectedSlotID = nil
            } else {
                onClose()
            }
            return true
        default:
            return false
        }
    }

    private func copyCollage() {
        renderCollage(format: .png) { data in
            // 与截图复制一致：合成结果记入 PastePlus 历史。
            if ClipboardCoordinator.shared.writePNG(
                data,
                policy: .ingestOnce(.image(data: data, fileExtension: "png"))
            ) {
                showStatus(L("已复制到剪贴板（\(exportPixelLabel)）", "Copied to clipboard (\(exportPixelLabel))"))
            } else {
                showStatus(L("无法写入系统剪贴板", "Could not write to system clipboard"))
            }
        }
    }

    private func exportCollage() {
        let exportFormat = appState.settings.imageExportFormat
        let panel = NSSavePanel()
        panel.allowedContentTypes = [exportFormat.contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = defaultExportFileName(pathExtension: exportFormat.pathExtension)
        panel.title = L("导出拼图", "Export Collage")
        panel.message = L(
            "将拼图保存为 \(exportFormat.displayName)（\(exportPixelLabel)）",
            "Save collage as \(exportFormat.displayName) (\(exportPixelLabel))"
        )
        panel.directoryURL = ClipboardRecordExport.resolvedDirectory(
            configuredPath: appState.settings.exportDirectoryPath
        )
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        renderCollage(format: exportFormat) { data in
            do {
                try data.write(to: url, options: .atomic)
                showStatus(L("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)"))
            } catch {
                showStatus(L("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"))
            }
        }
    }

    private func renderCollage(
        format: ImageExportFormat,
        onSuccess: @escaping (Data) -> Void
    ) {
        guard !isRendering else {
            return
        }
        isRendering = true
        statusMessage = nil

        let template = selectedTemplate
        let scale = exportScale
        let placements = slotPlacements
        let style = collageStyle
        let pathBySlot: [Int: String] = slotImages
            .filter { slotID, _ in slotID < template.slots.count }
            .mapValues(\.path)
        let snapshot = CollageRenderSnapshot(
            template: template,
            imagePaths: pathBySlot,
            placements: placements,
            style: style,
            backgroundImagePath: style.backgroundImagePath,
            scale: scale
        )

        renderTask?.cancel()
        renderTask = Task { @MainActor in
            do {
                let work = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let outputSize = CollageExportSize.pixelSize(
                        aspect: snapshot.template.aspect,
                        scale: snapshot.scale
                    )
                    let laidOutSlots = CollageStyleLayout.layoutSlots(
                        template: snapshot.template,
                        canvasWidth: Double(outputSize.width),
                        canvasHeight: Double(outputSize.height),
                        style: snapshot.style,
                        exportScale: snapshot.scale
                    )
                    let slotsByID = Dictionary(uniqueKeysWithValues: laidOutSlots.map { ($0.id, $0) })
                    var uniquePaths = Set(snapshot.imagePaths.values)
                    if let backgroundImagePath = snapshot.backgroundImagePath {
                        uniquePaths.insert(backgroundImagePath)
                    }
                    let decodedSourceBudget = 128 * 1024 * 1024
                    let pixelsPerSource = max(
                        1,
                        decodedSourceBudget / max(1, uniquePaths.count) / 4
                    )
                    let budgetEdge = max(256, Int(Double(pixelsPerSource).squareRoot()))
                    let canvasEdge = max(outputSize.width, outputSize.height)
                    var limitByPath: [String: Int] = [:]
                    for (slotID, path) in snapshot.imagePaths {
                        guard let slot = slotsByID[slotID] else { continue }
                        let sourceSize = ImagePreviewCache.pixelSize(at: path)
                            ?? (width: Int(slot.width), height: Int(slot.height))
                        let drawSize = CollagePlacementMath.drawSize(
                            imageWidth: Double(sourceSize.width),
                            imageHeight: Double(sourceSize.height),
                            slotWidth: slot.width,
                            slotHeight: slot.height,
                            placement: snapshot.placements[slotID] ?? .identity
                        )
                        let requestedEdge = max(256, Int(max(drawSize.width, drawSize.height).rounded(.up)))
                        let limit = min(canvasEdge, budgetEdge, requestedEdge)
                        limitByPath[path] = max(limitByPath[path] ?? 0, limit)
                    }

                    var imagesByPath: [String: NSImage] = [:]
                    for (path, limit) in limitByPath {
                        try Task.checkCancellation()
                        if let image = autoreleasepool(invoking: {
                            ImagePreviewCache.transientPreview(at: path, maxPixelSize: limit)
                        }) {
                            imagesByPath[path] = image
                        }
                    }
                    var images: [Int: NSImage] = [:]
                    for (slotID, path) in snapshot.imagePaths {
                        try Task.checkCancellation()
                        if let image = imagesByPath[path] {
                            images[slotID] = image
                        }
                    }
                    let backgroundImage = snapshot.backgroundImagePath.flatMap {
                        ImagePreviewCache.transientPreview(
                            at: $0,
                            maxPixelSize: min(canvasEdge, budgetEdge)
                        )
                    }
                    return CollageRenderer.render(
                        template: snapshot.template,
                        images: images,
                        placements: snapshot.placements,
                        style: snapshot.style,
                        backgroundImage: backgroundImage,
                        scale: snapshot.scale,
                        format: format
                    )
                }
                let data = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled else {
                    isRendering = false
                    renderTask = nil
                    return
                }
                isRendering = false
                renderTask = nil
                guard let data else {
                    showStatus(L("合成失败，请重试", "Rendering failed. Please try again."))
                    return
                }
                onSuccess(data)
            } catch is CancellationError {
                isRendering = false
                renderTask = nil
            } catch {
                isRendering = false
                renderTask = nil
                showStatus(L("合成失败，请重试", "Rendering failed. Please try again."))
            }
        }
    }

    private static let exportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private func defaultExportFileName(pathExtension: String) -> String {
        "\(L("拼图", "Collage"))-\(Self.exportDateFormatter.string(from: Date())).\(pathExtension)"
    }

    private func showStatus(_ message: String) {
        statusMessage = message
        statusTask?.cancel()
        statusTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            if statusMessage == message {
                statusMessage = nil
            }
        }
    }

    private func letterboxedRect(in area: CGRect, aspect: Double) -> CGRect {
        guard area.width > 0, area.height > 0, aspect > 0 else {
            return .zero
        }
        let width: CGFloat
        let height: CGFloat
        if area.width / area.height > aspect {
            height = area.height
            width = height * aspect
        } else {
            width = area.width
            height = width / aspect
        }
        return CGRect(
            x: area.midX - width / 2,
            y: area.midY - height / 2,
            width: width,
            height: height
        )
    }
}

private struct CollageSourcePanel: View, Equatable {
    let imageSources: [CollageSourceItem]
    let slotNumberBySourceID: [String: Int]
    let selectedPagerSourceID: String?
    let canAutoFill: Bool
    let isLongPagerMode: Bool
    let themeRevision: UInt
    let onAutoFill: () -> Void
    let onSelectItem: (CollageSourceItem) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.imageSources == rhs.imageSources
            && lhs.slotNumberBySourceID == rhs.slotNumberBySourceID
            && lhs.selectedPagerSourceID == rhs.selectedPagerSourceID
            && lhs.canAutoFill == rhs.canAutoFill
            && lhs.isLongPagerMode == rhs.isLongPagerMode
            && lhs.themeRevision == rhs.themeRevision
    }

    var body: some View {
        let _ = themeRevision
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(L("图片", "Images"))
                    .font(PanelDesign.labelFont)
                    .foregroundStyle(PanelDesign.textPrimary)
                if !imageSources.isEmpty {
                    Text("\(imageSources.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(PanelDesign.textDim)
                }
                Spacer(minLength: 4)
                if !isLongPagerMode {
                    CollageCommandButton(
                        title: L("自动填充", "Auto Fill"),
                        systemImage: "sparkles",
                        help: L("用最近的图片按顺序填满空格", "Fill empty slots with recent images"),
                        isCompact: true,
                        isEnabled: canAutoFill
                    ) {
                        onAutoFill()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            if imageSources.isEmpty {
                VStack(spacing: 10) {
                    Image(appSymbol: "photo.on.rectangle.angled", pointSize: 22)
                        .foregroundStyle(PanelDesign.textDim)
                    Text(L("还没有图片", "No Images Yet"))
                        .font(PanelDesign.labelFont)
                        .foregroundStyle(PanelDesign.textSecondary)
                    Text(L("复制或截图后，图片会出现在这里；也可以直接从访达拖入格子。", "Copied or captured images appear here. You can also drag images from Finder into slots."))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        ForEach(imageSources) { item in
                            CollageSourceThumbnail(
                                path: item.path,
                                slotNumber: isLongPagerMode ? nil : slotNumberBySourceID[item.id],
                                isSelectedHighlight: isLongPagerMode && selectedPagerSourceID == item.id
                            ) {
                                onSelectItem(item)
                            }
                            .draggable(item.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }

                Text(
                    isLongPagerMode
                        ? L("点击载入长图 · 或拖图到画布", "Click to load · Or drop onto canvas")
                        : L("点击依次填入 · 拖到指定格子", "Click to fill · Drag to a slot")
                )
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textDim)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) {
                        Rectangle().fill(PanelDesign.hairline).frame(height: 1)
                    }
            }
        }
        .background(PanelBackdrop(level: .sidebar))
    }
}

private struct CollageLayoutGridSection: View, Equatable {
    let slotCount: Int
    let templates: [CollageTemplate]
    let selectedTemplateID: String
    let favoriteIDSet: Set<String>
    let themeRevision: UInt
    let onSelect: (String) -> Void
    let onToggleFavorite: (String) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.slotCount == rhs.slotCount
            && lhs.templates == rhs.templates
            && lhs.selectedTemplateID == rhs.selectedTemplateID
            && lhs.favoriteIDSet == rhs.favoriteIDSet
            && lhs.themeRevision == rhs.themeRevision
    }

    var body: some View {
        let _ = themeRevision
        CollageInspectorSection(title: L("版式", "Layout")) {
            Text(L("\(slotCount) 张", "\(slotCount) slots"))
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textDim)
        } content: {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                spacing: 6
            ) {
                ForEach(templates) { template in
                    CollageTemplateTile(
                        template: template,
                        isSelected: template.id == selectedTemplateID,
                        isFavorite: favoriteIDSet.contains(template.id),
                        onSelect: { onSelect(template.id) },
                        onToggleFavorite: { onToggleFavorite(template.id) }
                    )
                }
            }
        }
    }
}

// MARK: - Controls

/// 带文字的命令按钮；主按钮使用强调色。
private struct CollageCommandButton: View {
    var title: String
    var systemImage: String
    var help: String
    var isProminent = false
    var isCompact = false
    var isFullWidth = false
    var isEnabled = true
    var action: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let _ = themeController.revision
        Button(action: action) {
            HStack(spacing: 5) {
                Image(appSymbol: systemImage, pointSize: isCompact ? 10 : 11)
                Text(title)
                    .font(.system(size: isCompact ? 11 : 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isProminent ? PanelDesign.accentForeground : PanelDesign.textPrimary)
            .padding(.horizontal, isCompact ? 8 : 12)
            .frame(maxWidth: isFullWidth ? .infinity : nil, minHeight: isCompact ? 24 : 28)
            .background(
                PanelChromeShape(role: .control, corner: 7)
                    .fill(fill)
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: isProminent ? Color.clear : PanelDesign.borderSubtle,
                    calibrationColor: PanelDesign.accentSecondary,
                    corner: 7
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(CollagePressButtonStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                isHovering = hovering && isEnabled
            }
        }
        .help(help)
        .accessibilityLabel(title)
    }

    private var fill: Color {
        if isProminent {
            return isHovering ? PanelDesign.accent.opacity(0.88) : PanelDesign.accent
        }
        return isHovering ? PanelDesign.bgHover : PanelDesign.bgHighlight
    }
}

private struct CollagePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// 导出倍率：紧凑的三段切换。
private struct CollageScalePicker: View {
    @Binding var selection: CollageExportScale
    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = themeController.revision
        HStack(spacing: 2) {
            ForEach(CollageExportScale.allCases) { scale in
                let isSelected = scale == selection
                Button {
                    selection = scale
                } label: {
                    Text(scale.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textMuted)
                        .frame(width: 30, height: 22)
                        .background {
                            if isSelected {
                                PanelChromeShape(role: .control, corner: 5)
                                    .fill(PanelDesign.segmentedThumbFill)
                                    .overlay(
                                        PanelChromeShape(role: .control, corner: 5)
                                            .stroke(
                                                PanelDesign.isDark
                                                    ? PanelDesign.accent.opacity(0.36)
                                                    : PanelDesign.border,
                                                lineWidth: 0.8
                                            )
                                    )
                                    .shadow(color: .black.opacity(PanelDesign.isDark ? 0.22 : 0.08), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("导出 \(scale.title)", "Export \(scale.title)"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            PanelChromeShape(role: .control, corner: 7)
                .fill(
                    NativeLiquidGlass.recessedWellFill(
                        for: PanelDesign.fieldFill,
                        reduceTransparency: reduceTransparency
                    )
                )
        )
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary,
                corner: 7
            )
        )
        .help(L("导出倍率", "Export Scale"))
    }
}

/// 画布底部浮动条里的按钮。
private struct CollageBarButton: View {
    var title: String?
    var systemImage: String
    var help: String
    var isDestructive = false
    var action: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isHovering = false

    init(
        title: String? = nil,
        systemImage: String,
        help: String,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.help = help
        self.isDestructive = isDestructive
        self.action = action
    }

    var body: some View {
        let _ = themeController.revision
        Button(action: action) {
            HStack(spacing: 4) {
                Image(appSymbol: systemImage, pointSize: 10)
                if let title {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(
                isDestructive && isHovering ? PanelDesign.danger : PanelDesign.textSecondary
            )
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 24, minHeight: 24)
            .background(
                PanelChromeShape(role: .control, corner: 6)
                    .fill(isHovering ? PanelDesign.bgHighlight : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(CollagePressButtonStyle())
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(title ?? help)
    }
}

private struct CollageBarDivider: View {
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        Rectangle()
            .fill(PanelDesign.hairline)
            .frame(width: 1, height: 14)
            .padding(.horizontal, 3)
    }
}

private extension View {
    func collageFloatingSurface() -> some View {
        background(
            ZStack {
                PanelChromeShape(role: .control, corner: 10)
                    .fill(PanelDesign.bgElevated)
                NativeLiquidGlassBackground(
                    shape: RoundedRectangle(cornerRadius: 10, style: .continuous),
                    layer: .toolbar
                ) {
                    EmptyView()
                }
            }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        )
        .overlay(
            PanelChromeBorder(
                role: .control,
                color: PanelDesign.borderSubtle,
                calibrationColor: PanelDesign.accentSecondary,
                corner: 10
            )
        )
    }
}

private struct CollageInspectorSection<Accessory: View, Content: View>: View {
    var title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(PanelDesign.labelFont)
                    .foregroundStyle(PanelDesign.textPrimary)
                Spacer(minLength: 4)
                accessory
            }
            content
        }
    }
}

private struct CollageSliderRow: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
                Spacer()
                Text("\(Int(value.rounded()))")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(value > 0.5 ? PanelDesign.textPrimary : PanelDesign.textDim)
                    .monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: { value = min(max($0.rounded(), range.lowerBound), range.upperBound) }
                ),
                in: range
            )
            .controlSize(.mini)
            .tint(PanelDesign.accent)
            .accessibilityLabel(title)
        }
    }
}

private struct CollageColorRow: View {
    var title: String
    @Binding var color: CollageColorRGBA

    @ObservedObject private var themeController = PanelThemeController.shared

    private static var swatches: [(String, CollageColorRGBA)] {
        [
            (L("透明", "Transparent"), .clear),
            (L("白色", "White"), .white),
            (L("浅灰", "Light Gray"), .lightGray),
            (L("深灰", "Dark Gray"), CollageColorRGBA(r: 0.09, g: 0.09, b: 0.11)),
            (L("黑色", "Black"), .black)
        ]
    }

    var body: some View {
        let _ = themeController.revision
        HStack(spacing: 8) {
            Text(title)
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
                .frame(width: 44, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(Self.swatches, id: \.0) { name, swatch in
                    let isSelected = swatch == color
                    Button {
                        color = swatch
                    } label: {
                        ZStack {
                            if swatch.a < 0.02 {
                                CheckerboardBackground(cell: 4)
                            } else {
                                Color(rgba: swatch)
                            }
                        }
                        .frame(width: 16, height: 16)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(PanelDesign.border, lineWidth: 1))
                        .padding(2)
                        .overlay(
                            Circle().stroke(isSelected ? PanelDesign.accent : Color.clear, lineWidth: 1.5)
                        )
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(name)
                    .accessibilityLabel("\(title) \(name)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            Spacer(minLength: 0)
            ColorPicker(
                "",
                selection: Binding(
                    get: { Color(rgba: color) },
                    set: { color = $0.collageRGBA }
                ),
                supportsOpacity: true
            )
            .labelsHidden()
            .help(L("自定义\(title)颜色", "Custom \(title) color"))
        }
    }
}

private struct CollagePresetChip: View {
    var preset: CollageStylePreset
    var isSelected: Bool
    var action: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isHovering = false

    var body: some View {
        let _ = themeController.revision
        Button(action: action) {
            VStack(spacing: 5) {
                CollagePresetPreview(style: preset.style)
                    .frame(height: 34)
                Text(preset.title)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(5)
            .frame(maxWidth: .infinity)
            .background(
                PanelChromeShape(role: .control, corner: 8)
                    .fill(isHovering ? PanelDesign.bgHighlight : Color.clear)
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: isSelected ? PanelDesign.accent : PanelDesign.borderSubtle,
                    calibrationColor: PanelDesign.accentSecondary,
                    lineWidth: isSelected ? 2 : 1,
                    corner: 8
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(CollagePressButtonStyle())
        .onHover { isHovering = $0 }
        .help(L("套用「\(preset.title)」风格", "Apply \"\(preset.title)\" style"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 风格预设缩略图：四宫格示意间距、圆角与背景色。
private struct CollagePresetPreview: View {
    var style: CollageStyle
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        Canvas { context, size in
            let side = min(size.width, size.height)
            let canvasRect = CGRect(x: (size.width - side) / 2, y: 0, width: side, height: side)
            let factor = side / 160
            let canvasPath = Path(
                roundedRect: canvasRect,
                cornerRadius: style.canvasCornerRadius * factor
            )
            if style.backgroundColor.a > 0.02 {
                context.fill(canvasPath, with: .color(Color(rgba: style.backgroundColor)))
            } else {
                context.stroke(canvasPath, with: .color(PanelDesign.border), lineWidth: 0.5)
            }
            let padding = style.outerPadding * factor
            let spacing = style.slotSpacing * factor
            let inner = canvasRect.insetBy(dx: padding, dy: padding)
            let cell = CGSize(width: (inner.width - spacing) / 2, height: (inner.height - spacing) / 2)
            for row in 0..<2 {
                for column in 0..<2 {
                    let rect = CGRect(
                        x: inner.minX + CGFloat(column) * (cell.width + spacing),
                        y: inner.minY + CGFloat(row) * (cell.height + spacing),
                        width: cell.width,
                        height: cell.height
                    )
                    let path = Path(roundedRect: rect, cornerRadius: style.slotCornerRadius * factor)
                    context.fill(path, with: .color(PanelDesign.accent.opacity(0.55 + Double(row + column) * 0.12)))
                    if style.borderWidth > 0.25 {
                        context.stroke(
                            path,
                            with: .color(Color(rgba: style.borderColor)),
                            lineWidth: max(style.borderWidth * factor, 0.75)
                        )
                    }
                }
            }
        }
    }
}

private struct CollageTemplateTile: View {
    var template: CollageTemplate
    var isSelected: Bool
    var isFavorite: Bool
    var onSelect: () -> Void
    var onToggleFavorite: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var isHovering = false

    private var layoutTitle: String {
        CollageTemplateCatalog.layout(of: template.id)?.title ?? template.title
    }

    var body: some View {
        let _ = themeController.revision
        Button(action: onSelect) {
            VStack(spacing: 5) {
                TemplateGlyphView(template: template, isSelected: isSelected)
                    .aspectRatio(template.aspect.value, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 40)
                Text(layoutTitle)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
            .background(
                PanelChromeShape(role: .control, corner: 8)
                    .fill(isHovering ? PanelDesign.bgHighlight : Color.clear)
            )
            .overlay(
                PanelChromeBorder(
                    role: .control,
                    color: isSelected ? PanelDesign.accent : Color.clear,
                    calibrationColor: PanelDesign.accentSecondary,
                    lineWidth: isSelected ? 2 : 1,
                    corner: 8
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(CollagePressButtonStyle())
        .overlay(alignment: .topTrailing) {
            if isFavorite || isHovering {
                Button(action: onToggleFavorite) {
                    Image(appSymbol: isFavorite ? "star.fill" : "star", pointSize: 9)
                        .foregroundStyle(isFavorite ? PanelDesign.warning : PanelDesign.textDim)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? L("取消收藏", "Unfavorite") : L("收藏并置顶", "Favorite & Pin to Top"))
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(isFavorite ? L("取消收藏", "Unfavorite") : L("收藏并置顶", "Favorite & Pin to Top"), action: onToggleFavorite)
        }
        .help(template.title)
        .accessibilityLabel(template.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CollageSourceThumbnail: View {
    var path: String?
    var slotNumber: Int?
    var isSelectedHighlight: Bool = false
    var action: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        let _ = themeController.revision
        Button(action: action) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    AsyncImagePreview(path: path, maxPixelSize: 240) { image, isLoaded in
                        if let image {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                PanelDesign.bgHighlight
                                Image(appSymbol: isLoaded ? "exclamationmark.triangle" : "photo", pointSize: 13)
                                    .foregroundStyle(PanelDesign.textDim)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            (slotNumber != nil || isSelectedHighlight)
                                ? PanelDesign.accent
                                : (isHovering ? PanelDesign.accent.opacity(0.5) : PanelDesign.borderSubtle),
                            lineWidth: (slotNumber != nil || isSelectedHighlight) ? 2 : 1
                        )
                )
                .overlay(alignment: .topLeading) {
                    if let slotNumber {
                        Text("\(slotNumber)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(PanelDesign.accentForeground)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Circle().fill(PanelDesign.accent))
                            .padding(5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .overlay {
                    if isHovering, slotNumber == nil {
                        Image(appSymbol: "plus", pointSize: 14)
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(.black.opacity(0.45)))
                            .transition(.opacity)
                    }
                }
                .scaleEffect(isHovering && !reduceMotion ? 1.03 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                isHovering = hovering
            }
        }
        .animation(reduceMotion ? nil : PanelDesign.quickAnimation, value: slotNumber)
        .help(slotNumber.map { L("已在格子 \($0)；点击再填入一次", "In slot \($0); click to add again") } ?? L("点击填入下一个空格，或拖到指定格子", "Click to fill next empty slot, or drag to a slot"))
    }
}

// MARK: - Canvas helpers

private final class ViewportPanSession {
    var baseOffset: CGSize?
}

private final class ViewportPinchSession {
    var baseZoom: CGFloat?
}

/// Tracks space bar for canvas pan mode.
private struct SpaceKeyTracker: NSViewRepresentable {
    @Binding var isPressed: Bool

    func makeNSView(context: Context) -> SpaceKeyView {
        let view = SpaceKeyView()
        view.onChange = { isPressed = $0 }
        return view
    }

    func updateNSView(_ nsView: SpaceKeyView, context: Context) {
        nsView.onChange = { isPressed = $0 }
    }

    static func dismantleNSView(_ nsView: SpaceKeyView, coordinator: ()) {
        nsView.stop()
    }

    final class SpaceKeyView: NSView {
        var onChange: ((Bool) -> Void)?
        nonisolated(unsafe) private var keyDownMonitor: Any?
        nonisolated(unsafe) private var keyUpMonitor: Any?
        nonisolated(unsafe) private var resignObserver: NSObjectProtocol?
        private var isDown = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            start()
        }

        func stop() {
            tearDownMonitors()
            setDown(false)
        }

        private func start() {
            guard keyDownMonitor == nil else {
                return
            }
            keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      window.isKeyWindow,
                      PanelEventRouting.accepts(event, in: window) else {
                    return event
                }
                if event.keyCode == 49, !event.isARepeat, !(event.window?.firstResponder is NSTextView) {
                    self.setDown(true)
                    return nil
                }
                return event
            }
            keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
                guard let self,
                      PanelEventRouting.accepts(event, in: self.window) else {
                    return event
                }
                if event.keyCode == 49 {
                    self.setDown(false)
                    return nil
                }
                return event
            }
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.setDown(false)
                }
            }
        }

        private func setDown(_ down: Bool) {
            guard isDown != down else {
                return
            }
            isDown = down
            onChange?(down)
        }

        nonisolated private func tearDownMonitors() {
            if let keyDownMonitor { NSEvent.removeMonitor(keyDownMonitor) }
            if let keyUpMonitor { NSEvent.removeMonitor(keyUpMonitor) }
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
            }
            keyDownMonitor = nil
            keyUpMonitor = nil
            resignObserver = nil
        }

        deinit {
            tearDownMonitors()
        }
    }
}

/// Shared scroll-wheel router so canvas viewport + up to 9 slots share a single local NSEvent monitor.
@MainActor
private final class CollageScrollWheelRouter {
    static let shared = CollageScrollWheelRouter()

    private struct WeakSlot {
        weak var view: CollageScrollWheelCatcher.CatcherView?
    }

    private weak var viewportView: CollageScrollWheelCatcher.CatcherView?
    private var slotViews: [ObjectIdentifier: WeakSlot] = [:]
    private var monitor: Any?

    func register(_ view: CollageScrollWheelCatcher.CatcherView, isViewport: Bool) {
        if isViewport {
            viewportView = view
        } else {
            slotViews[ObjectIdentifier(view)] = WeakSlot(view: view)
        }
        installMonitorIfNeeded()
    }

    func unregister(_ view: CollageScrollWheelCatcher.CatcherView) {
        if viewportView === view {
            viewportView = nil
        }
        slotViews.removeValue(forKey: ObjectIdentifier(view))
        pruneAndStopMonitorIfEmpty()
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.route(event) ?? event
        }
    }

    private func pruneAndStopMonitorIfEmpty() {
        slotViews = slotViews.filter { $0.value.view?.window != nil }
        let hasActiveViewport = viewportView?.window != nil
        if !hasActiveViewport && slotViews.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func route(_ event: NSEvent) -> NSEvent? {
        let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
        guard abs(delta) > 0.01 else { return event }

        if let viewport = viewportView,
           let window = viewport.window,
           PanelEventRouting.accepts(event, in: window) {
            let loc = viewport.convert(event.locationInWindow, from: nil)
            if viewport.bounds.contains(loc) {
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let modifierZoom = modifiers.contains(.command) || modifiers.contains(.option)
                if viewport.isSpacePressed || modifierZoom {
                    viewport.onScroll?(delta)
                    return nil
                }
            }
        }

        for entry in slotViews.values {
            guard let slotView = entry.view,
                  let window = slotView.window,
                  PanelEventRouting.accepts(event, in: window) else {
                continue
            }
            let loc = slotView.convert(event.locationInWindow, from: nil)
            if slotView.bounds.contains(loc) {
                slotView.onScroll?(delta)
                return nil
            }
        }
        return event
    }
}

private struct CollageScrollWheelCatcher: NSViewRepresentable {
    enum Role {
        case viewport(isSpacePressed: Bool)
        case slot
    }

    var role: Role
    var onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        apply(to: nsView)
    }

    static func dismantleNSView(_ nsView: CatcherView, coordinator: ()) {
        nsView.stop()
    }

    private func apply(to view: CatcherView) {
        switch role {
        case let .viewport(isSpacePressed):
            view.isViewport = true
            view.isSpacePressed = isSpacePressed
        case .slot:
            view.isViewport = false
            view.isSpacePressed = false
        }
        view.onScroll = onScroll
    }

    final class CatcherView: NSView {
        var isViewport = false
        var isSpacePressed = false
        var onScroll: ((CGFloat) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                CollageScrollWheelRouter.shared.register(self, isViewport: isViewport)
            } else {
                CollageScrollWheelRouter.shared.unregister(self)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        func stop() {
            CollageScrollWheelRouter.shared.unregister(self)
        }
    }
}

private struct CollageSlotCell: View {
    let image: NSImage?
    /// 已分配但尚未加载的图片，不应显示成空位。
    let hasAssignment: Bool
    let isImageLoaded: Bool
    let placement: CollageImagePlacement
    let slotSize: CGSize
    let cornerRadius: Double
    let borderWidth: Double
    let borderColor: Color
    let isSelected: Bool
    let isDragTarget: Bool
    let slotIndex: Int
    var interactionsEnabled: Bool = true
    var onSelect: () -> Void
    var onPlacementChange: (CollageImagePlacement) -> Void
    var onRemove: () -> Void
    var onDrop: ([CollageDropPayload]) -> Void
    var onDragTargetChange: (Bool) -> Void

    /// Gesture bases must live outside `@State` so the first `onChanged` can
    /// capture them synchronously (SwiftUI state writes apply after the frame).
    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var gestureSession = CollageSlotGestureSession()
    @GestureState private var isDraggingImage = false
    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    private var isCompact: Bool {
        min(slotSize.width, slotSize.height) < 72
    }

    var body: some View {
        let _ = themeController.revision
        ZStack {
            if let image {
                fittedImage(image)
            } else {
                emptyPlaceholder
            }
        }
        .frame(width: max(slotSize.width, 1), height: max(slotSize.height, 1))
        .clipShape(shape)
        .contentShape(shape)
        .overlay {
            if borderWidth > 0.25 {
                shape
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            }
        }
        .overlay {
            shape
                .strokeBorder(
                    style: StrokeStyle(
                        lineWidth: selectionStrokeWidth,
                        dash: image == nil && !isSelected && !isDragTarget ? [5, 4] : []
                    )
                )
                .foregroundStyle(selectionStrokeColor)
        }
        .overlay {
            if isDragTarget {
                shape.fill(PanelDesign.accent.opacity(0.16))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if image != nil, isHovering || isSelected, interactionsEnabled, !isDraggingImage {
                swapHandle
            }
        }
        .overlay(alignment: .topTrailing) {
            if hasAssignment, isHovering, interactionsEnabled, !isDraggingImage {
                removeButton
            }
        }
        .onHover { isHovering = $0 }
        .onTapGesture {
            guard interactionsEnabled else {
                return
            }
            onSelect()
        }
        .gesture(interactionsEnabled && image != nil ? panGesture : nil)
        .simultaneousGesture(interactionsEnabled && image != nil ? magnificationGesture : nil)
        .background {
            if interactionsEnabled, image != nil {
                CollageScrollWheelCatcher(role: .slot) { delta in
                    onSelect()
                    let factor = delta > 0 ? 1.08 : (1.0 / 1.08)
                    onPlacementChange(CollagePlacementMath.zoomed(placement: placement, magnification: factor))
                }
            }
        }
        .onDrop(
            of: [.fileURL, .utf8PlainText, .plainText],
            isTargeted: Binding(
                get: { isDragTarget },
                set: { targeted in
                    guard interactionsEnabled else { return }
                    onDragTargetChange(targeted)
                }
            )
        ) { providers in
            guard interactionsEnabled else {
                return false
            }
            onDragTargetChange(false)
            let handler = onDrop
            Task { @MainActor in
                let payloads = await CollageDropLoader.load(providers)
                if !payloads.isEmpty {
                    handler(payloads)
                }
            }
            return true
        }
        .allowsHitTesting(interactionsEnabled)
        .help(image != nil ? L("拖动调整位置，捏合或滚轮缩放", "Drag to pan, pinch or scroll to zoom") : (hasAssignment ? placeholderLabel : L("点击左侧图片填入，或从访达拖入图片", "Click an image on the left or drag from Finder")))
    }

    private var selectionStrokeWidth: CGFloat {
        if isSelected || isDragTarget || isDraggingImage {
            return 2.5
        }
        if image == nil {
            return isHovering ? 1.5 : 1
        }
        return isHovering ? 1.5 : 0
    }

    private var selectionStrokeColor: Color {
        if isSelected || isDragTarget || isDraggingImage {
            return PanelDesign.accent
        }
        if isHovering {
            return PanelDesign.accent.opacity(0.6)
        }
        return PanelDesign.border.opacity(0.85)
    }

    /// 拖动把手到另一个格子即可交换两格内容。
    private var swapHandle: some View {
        Image(appSymbol: "arrow.up.and.down.and.arrow.left.and.right", pointSize: 10)
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(.black.opacity(0.55)))
            .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 0.5))
            .padding(6)
            .contentShape(Circle())
            .draggable("\(CollagePanelView.slotDragPrefix)\(slotIndex)") {
                Image(appSymbol: "rectangle.grid.2x2", pointSize: 16)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PanelDesign.accent))
            }
            .help(L("拖到另一个格子以交换", "Drag to another slot to swap"))
            .transition(.opacity)
    }

    private var removeButton: some View {
        Button(action: onRemove) {
            Image(appSymbol: "xmark", pointSize: 9)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.black.opacity(0.55)))
                .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(6)
        .help(L("移除图片", "Remove image"))
        .transition(.opacity)
    }

    private var emptyPlaceholder: some View {
        ZStack {
            (isHovering || isSelected ? PanelDesign.accent.opacity(0.06) : Color.clear)
            VStack(spacing: 6) {
                if hasAssignment {
                    Image(appSymbol: isImageLoaded ? "photo.badge.exclamationmark" : "photo", pointSize: 14)
                        .foregroundStyle(PanelDesign.textDim)
                } else {
                    Image(appSymbol: "plus", pointSize: isCompact ? 12 : 16)
                        .foregroundStyle(isSelected ? PanelDesign.accent : PanelDesign.textMuted)
                        .frame(width: isCompact ? 24 : 32, height: isCompact ? 24 : 32)
                        .background(
                            Circle().fill(isSelected ? PanelDesign.accent.opacity(0.14) : PanelDesign.bgHighlight)
                        )
                }
                if !isCompact {
                    Text(hasAssignment ? placeholderLabel : L("格子 \(slotIndex + 1)", "Slot \(slotIndex + 1)"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PanelDesign.textDim)
                }
            }
        }
    }

    /// 加载失败后再提示图片缺失，保留槽位及裁剪设置。
    private var placeholderLabel: String {
        guard hasAssignment else { return L("空位", "Empty") }
        return isImageLoaded ? L("图片缺失", "Missing") : L("加载中", "Loading")
    }

    private func fittedImage(_ image: NSImage) -> some View {
        let imageSize = image.size
        let draw = CollagePlacementMath.drawSize(
            imageWidth: Double(imageSize.width),
            imageHeight: Double(imageSize.height),
            slotWidth: Double(slotSize.width),
            slotHeight: Double(slotSize.height),
            placement: placement
        )
        let center = CollagePlacementMath.centerOffset(
            placement: placement,
            drawWidth: draw.width,
            drawHeight: draw.height,
            slotWidth: Double(slotSize.width),
            slotHeight: Double(slotSize.height)
        )
        let offset = CGSize(width: center.x, height: center.y)

        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: max(draw.width, 1), height: max(draw.height, 1))
            .offset(offset)
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($isDraggingImage) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if gestureSession.panBase == nil {
                    gestureSession.panBase = placement
                    onSelect()
                }
                guard let image, let panBase = gestureSession.panBase else {
                    return
                }
                let imageSize = image.size
                let next = CollagePlacementMath.panned(
                    placement: panBase,
                    dx: Double(value.translation.width),
                    dy: Double(value.translation.height),
                    imageWidth: Double(imageSize.width),
                    imageHeight: Double(imageSize.height),
                    slotWidth: Double(slotSize.width),
                    slotHeight: Double(slotSize.height)
                )
                onPlacementChange(next)
            }
            .onEnded { _ in
                gestureSession.panBase = nil
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { magnification in
                if gestureSession.zoomBase == nil {
                    gestureSession.zoomBase = placement
                    onSelect()
                }
                guard let zoomBase = gestureSession.zoomBase else {
                    return
                }
                onPlacementChange(
                    CollagePlacementMath.zoomed(placement: zoomBase, magnification: magnification)
                )
            }
            .onEnded { _ in
                gestureSession.zoomBase = nil
            }
    }
}

/// 读取拖入的文件 URL 或文本；文件优先，避免访达拖入时被当成路径文本。
@MainActor
private enum CollageDropLoader {
    static func load(_ providers: [NSItemProvider]) async -> [CollageDropPayload] {
        var payloads: [CollageDropPayload] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                let url: URL? = await withCheckedContinuation { continuation in
                    _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                        continuation.resume(returning: (object as? NSURL).map { $0 as URL })
                    }
                }
                if let url {
                    payloads.append(.file(url))
                }
            } else if provider.canLoadObject(ofClass: NSString.self) {
                let text: String? = await withCheckedContinuation { continuation in
                    _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                        continuation.resume(returning: (object as? NSString).map { $0 as String })
                    }
                }
                if let text {
                    payloads.append(.text(text))
                }
            }
        }
        return payloads
    }
}

private final class CollageSlotGestureSession {
    var panBase: CollageImagePlacement?
    var zoomBase: CollageImagePlacement?
}

private struct TemplateGlyphView: View {
    let template: CollageTemplate
    var isSelected = false

    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        Canvas { context, size in
            let gap: CGFloat = 1.5
            for slot in template.slots {
                let rect = CGRect(
                    x: size.width * slot.x + gap / 2,
                    y: size.height * slot.y + gap / 2,
                    width: max(size.width * slot.width - gap, 1),
                    height: max(size.height * slot.height - gap, 1)
                )
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1.5),
                    with: .color(isSelected ? PanelDesign.accent : PanelDesign.textMuted.opacity(0.45))
                )
            }
        }
    }
}

private struct CollageRenderSnapshot: @unchecked Sendable {
    let template: CollageTemplate
    let imagePaths: [Int: String]
    let placements: [Int: CollageImagePlacement]
    let style: CollageStyle
    let backgroundImagePath: String?
    let scale: CollageExportScale
}

private struct CheckerboardBackground: View {
    var cell: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.gray.opacity(0.08)))
            let cols = Int(ceil(size.width / cell))
            let rows = Int(ceil(size.height / cell))
            var lightPath = Path()
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    lightPath.addRect(CGRect(
                        x: CGFloat(col) * cell,
                        y: CGFloat(row) * cell,
                        width: cell,
                        height: cell
                    ))
                }
            }
            context.fill(lightPath, with: .color(Color.gray.opacity(0.18)))
        }
    }
}

private extension Color {
    init(rgba: CollageColorRGBA) {
        self.init(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }

    var collageRGBA: CollageColorRGBA {
        let ns = NSColor(self)
        guard let converted = ns.usingColorSpace(.sRGB) else {
            return .clear
        }
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        converted.getRed(&r, green: &g, blue: &b, alpha: &a)
        return CollageColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
    }
}
