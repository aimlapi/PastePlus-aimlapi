import AppKit
import PastePlusCore
import SwiftUI

extension SettingsPanelView {
    private enum RetentionPreset: Hashable {
        case days7
        case days30
        case days90
        case forever
        case custom

        var daysString: String? {
            switch self {
            case .days7: "7"
            case .days30: "30"
            case .days90: "90"
            case .forever: "0"
            case .custom: nil
            }
        }
    }

    dynamic var historyStorageSettings: ViewPart<some View> { ViewPart {
        let hasNonDefaultBudgets = appState.settings.historyLimits != .default

        return VStack(alignment: .leading, spacing: 18) {
            historyUsageSummaryCard

            SettingsGroup(title: L("记录", "Capture")) {
                SettingsRow(
                    title: L("暂停监听剪贴板", "Pause Clipboard Monitoring"),
                    detail: appState.settings.isMonitoringPaused
                        ? L("已暂停，新复制的内容不会进入历史", "Paused. New copies are not saved to history")
                        : nil,
                    isHighlighted: highlightedTargetID == "pause_monitoring"
                ) {
                    SettingsToggle(isOn: pausedBinding)
                }
                .id("pause_monitoring")

                SettingsDivider()

                SettingsRow(
                    title: L("粘贴后保持原位", "Keep Position After Paste"),
                    detail: L("粘贴历史记录后不再把它移到首位，保持当前列表顺序", "Pasted history items stay in place instead of moving to the top"),
                    isHighlighted: highlightedTargetID == "history_keep_order_on_paste"
                ) {
                    SettingsToggle(isOn: keepOrderAfterPasteBinding)
                }
                .id("history_keep_order_on_paste")

                SettingsDivider()

                SettingsRow(
                    title: L("图片离线文字索引", "Offline Image OCR Index"),
                    detail: L("在后台离线识别图片（含已有历史）中的文字，便于搜索与复制", "Recognizes text in images (including existing history) offline for search and copy"),
                    isHighlighted: highlightedTargetID == "history_image_ocr_index"
                ) {
                    SettingsToggle(isOn: imageOCRIndexBinding)
                }
                .id("history_image_ocr_index")
            }

            VStack(alignment: .leading, spacing: 7) {
                SettingsGroupHeader(title: L("保留与容量", "Retention & Capacity")) {
                    if hasNonDefaultBudgets {
                        Button(L("恢复默认配额", "Reset Defaults")) {
                            historyDraft = .default
                            loadHistoryDraftFields()
                            historyDraftError = nil
                            historyRiskMessage = nil
                            scheduleAutoApplyHistoryDraft(immediate: true)
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                }

                SettingsGroup(
                    footer: L(
                        "收藏项长期保留，不计入上限。",
                        "Favorites are kept indefinitely and excluded from limits."
                    )
                ) {
                    SettingsRow(
                        title: L("历史保留时间", "Retention Period"),
                        help: L("选「永久」时仍受总条数与磁盘配额保护。", "\"Forever\" remains bounded by item count and storage caps.")
                    ) {
                        VStack(alignment: .trailing, spacing: 8) {
                            SettingsSegmentedPicker(
                                selection: retentionPresetBinding,
                                options: [
                                    .init(value: .days7, title: L("7 天", "7d")),
                                    .init(value: .days30, title: L("30 天", "30d")),
                                    .init(value: .days90, title: L("90 天", "90d")),
                                    .init(value: .forever, title: L("永久", "Forever")),
                                    .init(value: .custom, title: L("自定义", "Custom"))
                                ]
                            )

                            if shouldShowCustomRetentionField {
                                SettingsBudgetField(
                                    text: $historyRetentionText,
                                    range: 0...ClipboardHistoryLimits.maximumRetentionDays,
                                    unit: L("天", "days"),
                                    onCommit: { scheduleAutoApplyHistoryDraft() }
                                )
                            }
                        }
                    }

                    SettingsDivider()

                    budgetRow(
                        title: L("历史记录上限", "Max History Items"),
                        text: $historyCountText,
                        unit: L("条", "items"),
                        range: ClipboardHistoryLimits.minimumRecordCount...ClipboardHistoryLimits.maximumRecordCount
                    )
                }
            }

            if let pendingHistoryPreview, let pendingHistoryLimits {
                inlineHistoryCleanupConfirmationBanner(
                    preview: pendingHistoryPreview,
                    limits: pendingHistoryLimits
                )
            }

            if let historyDraftError {
                Label(historyDraftError, appSymbol: "xmark.octagon.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PanelDesign.danger)
            }
            if let historyRiskMessage {
                Label(historyRiskMessage, appSymbol: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PanelDesign.warning)
            }

            SettingsGroup(title: L("清空", "Clear")) {
                SettingsRow(
                    title: L("清空历史记录", "Clear History"),
                    detail: L("默认保留收藏、待办与二维码", "Keeps favorites, todos, and QR codes")
                ) {
                    Button {
                        confirmClearHistory()
                    } label: {
                        Label(L("清空历史…", "Clear…"), appSymbol: "trash")
                    }
                    .buttonStyle(CapsuleActionButtonStyle())
                    .disabled(isClearingHistory)
                }
            }

            if let clearHistoryMessage {
                Label(
                    clearHistoryMessage,
                    appSymbol: clearHistorySucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(clearHistorySucceeded ? PanelDesign.success : PanelDesign.danger)
            }

            SettingsAdvancedSection(
                isExpanded: advancedBinding(for: .history),
                title: L("高级存储配额", "Advanced Storage Budgets"),
                hasUnseenBadge: appState.settings.settingsGuidance.hasUnseenFeatures(in: .history, isAdvanced: true),
                customizedCount: historyAdvancedCustomizedCount
            ) {
                SettingsGroup {
                    budgetRow(
                        title: L("单条文本上限", "Max Text Item Size"),
                        text: $historyTextItemText,
                        unit: "MiB",
                        range: 1...64
                    )
                    SettingsDivider()
                    budgetRow(
                        title: L("文本总量上限", "Total Text Budget"),
                        text: $historyTotalText,
                        unit: "MiB",
                        range: 16...16_384
                    )
                    SettingsDivider()
                    budgetRow(
                        title: L("单张图片上限", "Max Image Size"),
                        text: $historyImageText,
                        unit: "MiB",
                        range: 1...512
                    )
                    SettingsDivider()
                    budgetRow(
                        title: L("单张图片像素上限", "Max Image Pixels"),
                        text: $historyPixelsText,
                        unit: "MP",
                        range: 1...250
                    )
                    SettingsDivider()
                    budgetRow(
                        title: L("图片磁盘总量", "Total Image Disk Budget"),
                        text: $historyDiskText,
                        unit: "GiB",
                        range: 1...1_024,
                        isHighlighted: highlightedTargetID == "history_disk_budget"
                    )
                    .id("history_disk_budget")
                }
            }
        }
        .onAppear {
            loadHistoryDraftFields()
        }
    } }

    private var pausedBinding: Binding<Bool> {
        Binding {
            appState.settings.isMonitoringPaused
        } set: { value in
            appState.updateSettings { $0.isMonitoringPaused = value }
        }
    }

    private var imageOCRIndexBinding: Binding<Bool> {
        Binding {
            appState.settings.indexClipboardImagesWithOCR
        } set: { value in
            appState.updateSettings { $0.indexClipboardImagesWithOCR = value }
        }
    }

    private var keepOrderAfterPasteBinding: Binding<Bool> {
        Binding {
            appState.settings.keepHistoryOrderAfterPaste
        } set: { value in
            appState.updateSettings { $0.keepHistoryOrderAfterPaste = value }
        }
    }

    private func inlineHistoryCleanupConfirmationBanner(
        preview: HistoryCleanupPreview,
        limits: ClipboardHistoryLimits
    ) -> some View {
        let textSize = ByteCountFormatter.string(fromByteCount: preview.textBytes, countStyle: .file)
        let imageSize = ByteCountFormatter.string(fromByteCount: preview.imageBytes, countStyle: .file)

        return HStack(alignment: .center, spacing: 12) {
            Image(appSymbol: "exclamationmark.triangle.fill", pointSize: 13)
                .foregroundStyle(PanelDesign.warning)

            VStack(alignment: .leading, spacing: 2) {
                Text(L("新配额将清理 \(preview.recordCount) 条旧记录", "New limits will remove \(preview.recordCount) old items"))
                    .font(PanelDesign.labelFont)
                    .foregroundStyle(PanelDesign.textPrimary)
                Text(L("预计释放文本 \(textSize)、图片 \(imageSize)（收藏项不受影响）", "Frees \(textSize) text and \(imageSize) images (favorites preserved)"))
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
            }

            Spacer(minLength: 8)

            Button(L("恢复原值", "Revert")) {
                historyApplyTask?.cancel()
                pendingHistoryLimits = nil
                pendingHistoryPreview = nil
                historyDraft = appState.settings.historyLimits
                loadHistoryDraftFields()
                historyDraftError = nil
            }
            .buttonStyle(CapsuleActionButtonStyle())

            Button(L("确认应用", "Clean & Apply")) {
                let expectedRevision = preview.revision
                Task { @MainActor in
                    if await appState.applyHistoryLimits(limits, expectedRevision: expectedRevision) {
                        historyDraft = limits
                        loadHistoryDraftFields()
                        historyDraftError = nil
                        pendingHistoryLimits = nil
                        pendingHistoryPreview = nil
                    } else {
                        historyDraftError = appState.persistenceMessage ?? L("历史数据已变化，请重新调整。", "History data changed; try again.")
                        pendingHistoryLimits = nil
                        pendingHistoryPreview = nil
                    }
                }
            }
            .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(PanelDesign.warning.opacity(0.11))
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: PanelDesign.warning.opacity(0.38),
                calibrationColor: PanelDesign.accentSecondary
            )
        )
    }

    private dynamic var historyUsageSummaryCard: ViewPart<some View> { ViewPart {
        let usage = appState.historyUsage
        let limits = appState.settings.historyLimits
        let totalBytes = usage.textBytes + usage.imageBytes
        let totalBudgetBytes = max(1, limits.maximumTotalTextBytes + limits.maximumImageDiskBytes)
        let totalSize = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        let totalBudget = ByteCountFormatter.string(fromByteCount: totalBudgetBytes, countStyle: .file)
        let textSize = ByteCountFormatter.string(fromByteCount: usage.textBytes, countStyle: .file)
        let imageSize = ByteCountFormatter.string(fromByteCount: usage.imageBytes, countStyle: .file)
        let textBudget = ByteCountFormatter.string(fromByteCount: limits.maximumTotalTextBytes, countStyle: .file)
        let diskBudget = ByteCountFormatter.string(fromByteCount: limits.maximumImageDiskBytes, countStyle: .file)
        let diskRatio = limits.maximumImageDiskBytes > 0
            ? min(1.0, max(0.0, Double(usage.imageBytes) / Double(limits.maximumImageDiskBytes)))
            : 0
        let totalRatio = min(1.0, max(0.0, Double(totalBytes) / Double(totalBudgetBytes)))
        let usagePercent = Int((totalRatio * 100).rounded())
        let isNearDiskBudget = diskRatio >= 0.8
        let imageColor = isNearDiskBudget ? PanelDesign.warning : PanelDesign.accent

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(totalSize)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(PanelDesign.textPrimary)
                    Text("/ \(totalBudget)")
                        .font(PanelDesign.captionFont)
                        .monospacedDigit()
                        .foregroundStyle(PanelDesign.textMuted)
                }

                Spacer(minLength: 8)

                if isNearDiskBudget {
                    Button {
                        navigateTo(
                            section: .history,
                            expandAdvanced: true,
                            highlightID: "history_disk_budget"
                        )
                    } label: {
                        Text(L("扩容预算 →", "Expand Budget →"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PanelDesign.warning)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(PanelDesign.warning.opacity(0.14))
                            .clipShape(PanelChromeShape(role: .capsule))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("\(usagePercent)%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PanelDesign.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            NativeLiquidGlass.recessedWellFill(
                                for: PanelDesign.fieldFill,
                                reduceTransparency: reduceTransparency
                            )
                        )
                        .clipShape(PanelChromeShape(role: .capsule))
                        .overlay(
                            PanelChromeShape(role: .capsule)
                                .stroke(PanelDesign.borderSubtle, lineWidth: 0.75)
                        )
                }
            }

            GeometryReader { proxy in
                let trackWidth = max(0, proxy.size.width)
                let fillWidth = totalBytes > 0 ? min(trackWidth, max(12, trackWidth * totalRatio)) : 0
                let hasImages = usage.imageBytes > 0
                let hasText = usage.textBytes > 0
                let segmentSpacing: CGFloat = (hasImages && hasText) ? 2 : 0
                let usableWidth = max(0, fillWidth - segmentSpacing)
                let imageShare = totalBytes > 0 ? Double(usage.imageBytes) / Double(totalBytes) : 0
                let (imageWidth, textWidth): (CGFloat, CGFloat) = {
                    guard hasImages || hasText else { return (0, 0) }
                    if hasImages && hasText {
                        let minSeg: CGFloat = min(5, usableWidth * 0.5)
                        let rawImg = usableWidth * imageShare
                        let img = min(max(minSeg, rawImg), usableWidth - minSeg)
                        let txt = max(0, usableWidth - img)
                        return (img, txt)
                    }
                    return hasImages ? (fillWidth, 0) : (0, fillWidth)
                }()

                ZStack(alignment: .leading) {
                    PanelChromeShape(role: .capsule)
                        .fill(
                            NativeLiquidGlass.recessedWellFill(
                                for: PanelDesign.fieldFill,
                                reduceTransparency: reduceTransparency
                            )
                        )
                        .overlay(
                            PanelChromeShape(role: .capsule)
                                .stroke(PanelDesign.borderSubtle, lineWidth: 0.75)
                        )

                    if totalBytes > 0 {
                        HStack(spacing: segmentSpacing) {
                            if hasImages {
                                Rectangle()
                                    .fill(imageColor)
                                    .frame(width: imageWidth)
                            }
                            if hasText {
                                Rectangle()
                                    .fill(PanelDesign.accentSecondary)
                                    .frame(width: textWidth)
                            }
                        }
                        .frame(width: fillWidth, height: 10, alignment: .leading)
                        .clipShape(PanelChromeShape(role: .capsule))
                    }
                }
            }
            .frame(height: 10)

            Rectangle()
                .fill(PanelDesign.divider)
                .frame(height: 1)

            HStack(spacing: 0) {
                storageMetricColumn(
                    dotColor: imageColor,
                    label: L("图片", "Images"),
                    value: imageSize,
                    budget: diskBudget
                )
                Rectangle()
                    .fill(PanelDesign.divider)
                    .frame(width: 1, height: 24)
                storageMetricColumn(
                    dotColor: PanelDesign.accentSecondary,
                    label: L("文本", "Text"),
                    value: textSize,
                    budget: textBudget
                )
                .padding(.leading, 14)
                Rectangle()
                    .fill(PanelDesign.divider)
                    .frame(width: 1, height: 24)
                storageMetricColumn(
                    dotColor: PanelDesign.textDim,
                    label: L("记录", "Items"),
                    value: "\(usage.recordCount)",
                    budget: "\(limits.maximumRecordCount)"
                )
                .padding(.leading, 14)
            }
        }
        .padding(16)
        .background(
            NativeLiquidGlass.innerSurfaceFill(
                for: PanelDesign.settingsGroup,
                reduceTransparency: reduceTransparency
            )
        )
        .clipShape(PanelChromeShape(role: .card))
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: isNearDiskBudget ? PanelDesign.warning.opacity(0.45) : PanelDesign.hairline,
                calibrationColor: PanelDesign.accent
            )
        )
    } }

    private dynamic func storageMetricColumn(
        dotColor: Color,
        label: String,
        value: String,
        budget: String
    ) -> ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PanelDesign.textMuted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(PanelDesign.textPrimary)
                Text("/ \(budget)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(PanelDesign.textMuted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    } }

    private var retentionPresetBinding: Binding<RetentionPreset> {
        Binding(
            get: {
                if isCustomRetentionSelected {
                    return .custom
                }
                switch historyRetentionText.trimmingCharacters(in: .whitespacesAndNewlines) {
                case "7": return .days7
                case "30": return .days30
                case "90": return .days90
                case "0": return .forever
                default: return .custom
                }
            },
            set: { preset in
                if let days = preset.daysString {
                    isCustomRetentionSelected = false
                    historyRetentionText = days
                    scheduleAutoApplyHistoryDraft(immediate: true)
                } else {
                    isCustomRetentionSelected = true
                }
            }
        )
    }

    private var shouldShowCustomRetentionField: Bool {
        if isCustomRetentionSelected {
            return true
        }
        let trimmed = historyRetentionText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !["7", "30", "90", "0"].contains(trimmed)
    }

    private var historyAdvancedCustomizedCount: Int {
        let current = appState.settings.historyLimits
        let defaults = ClipboardHistoryLimits.default
        var count = 0
        if current.maximumTextItemBytes != defaults.maximumTextItemBytes { count += 1 }
        if current.maximumTotalTextBytes != defaults.maximumTotalTextBytes { count += 1 }
        if current.maximumImageBytes != defaults.maximumImageBytes { count += 1 }
        if current.maximumImagePixels != defaults.maximumImagePixels { count += 1 }
        if current.maximumImageDiskBytes != defaults.maximumImageDiskBytes { count += 1 }
        return count
    }

    private func confirmClearHistory() {
        Task { @MainActor in
            let total = appState.historyUsage.recordCount
            let removable = await appState.historyDeletionCount(.all(includingFavorites: false)) ?? total
            let protected = max(0, total - removable)
            let groupCount = appState.groups.count
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("清空剪贴板历史？", "Clear Clipboard History?")
            alert.informativeText = L(
                "当前共 \(total) 条记录，其中收藏 \(protected) 条默认保留。将删除历史记录和对应的图片，此操作无法撤销；待办和二维码不受影响。",
                "\(total) items total (\(protected) favorites kept by default). This deletes history items and their images and cannot be undone. Todos and QR codes are kept."
            )
            let includeFavorites = NSButton(
                checkboxWithTitle: groupCount > 0
                    ? L("同时删除收藏和 \(groupCount) 个收藏夹", "Also delete favorites and \(groupCount) collections")
                    : L("同时删除收藏项", "Also delete favorites"),
                target: nil,
                action: nil
            )
            includeFavorites.state = .off
            includeFavorites.isEnabled = protected > 0 || groupCount > 0
            alert.accessoryView = includeFavorites
            let clearButton = alert.addButton(withTitle: L("清空", "Clear"))
            clearButton.hasDestructiveAction = true
            alert.addButton(withTitle: L("取消", "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }

            isClearingHistory = true
            defer { isClearingHistory = false }
            if let removed = await appState.clearHistory(includingFavorites: includeFavorites.state == .on) {
                clearHistoryMessage = removed > 0
                    ? L("已清空 \(removed) 条记录。", "Cleared \(removed) items.")
                    : L("没有可清空的记录。", "No items to clear.")
                clearHistorySucceeded = true
            } else {
                clearHistoryMessage = appState.persistenceMessage ?? L("清空失败。", "Failed to clear history.")
                clearHistorySucceeded = false
            }
        }
    }

    private func budgetRow(
        title: String,
        text: Binding<String>,
        unit: String,
        range: ClosedRange<Int>,
        isHighlighted: Bool = false
    ) -> some View {
        SettingsRow(title: title, isHighlighted: isHighlighted) {
            SettingsBudgetField(
                text: text,
                range: range,
                unit: unit,
                onCommit: { scheduleAutoApplyHistoryDraft() }
            )
        }
    }

    func loadHistoryDraftFields() {
        historyCountText = "\(historyDraft.maximumRecordCount)"
        historyTextItemText = "\(max(1, historyDraft.maximumTextItemBytes / 1_048_576))"
        historyTotalText = "\(max(16, historyDraft.maximumTotalTextBytes / 1_048_576))"
        historyImageText = "\(max(1, historyDraft.maximumImageBytes / 1_048_576))"
        historyPixelsText = "\(max(1, historyDraft.maximumImagePixels / 1_000_000))"
        historyDiskText = "\(max(1, historyDraft.maximumImageDiskBytes / 1_073_741_824))"
        historyRetentionText = "\(historyDraft.retentionDays)"
        isCustomRetentionSelected = ![7, 30, 90, 0].contains(historyDraft.retentionDays)
    }

    func scheduleAutoApplyHistoryDraft(immediate: Bool = false) {
        historyApplyTask?.cancel()
        historyApplyTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard !Task.isCancelled else { return }
            await applyHistoryDraft()
        }
    }

    private func applyHistoryDraft() async {
        do {
            let limits = ClipboardHistoryLimits(
                retentionDays: try parseBudgetInt(historyRetentionText, field: L("保留时间", "Retention Period")),
                maximumRecordCount: try parseBudgetInt(historyCountText, field: L("记录条数", "Max History Items")),
                maximumTextItemBytes: try multiplied(parseBudgetInt(historyTextItemText, field: L("单条文本", "Max Text Item Size")), by: 1_048_576, field: L("单条文本", "Max Text Item Size")),
                maximumTotalTextBytes: Int64(try multiplied(parseBudgetInt(historyTotalText, field: L("文本总量", "Total Text Budget")), by: 1_048_576, field: L("文本总量", "Total Text Budget"))),
                maximumImageBytes: Int64(try multiplied(parseBudgetInt(historyImageText, field: L("单张图片", "Max Image Size")), by: 1_048_576, field: L("单张图片", "Max Image Size"))),
                maximumImagePixels: Int64(try multiplied(parseBudgetInt(historyPixelsText, field: L("图片像素", "Max Image Pixels")), by: 1_000_000, field: L("图片像素", "Max Image Pixels"))),
                maximumImageDiskBytes: try multiplied(parseBudgetInt(historyDiskText, field: L("图片磁盘总量", "Total Image Disk Budget")), by: 1_073_741_824, field: L("图片磁盘总量", "Total Image Disk Budget"))
            )
            let validated = try limits.validated()
            historyDraftError = nil
            historyRiskMessage = validated.exceedsDefaultRiskThreshold
                ? L("当前预算高于默认值 4 倍，请确认磁盘和内存空间充足。", "Current budget is over 4x the default. Ensure sufficient disk space and memory.")
                : nil

            if validated == appState.settings.historyLimits {
                pendingHistoryLimits = nil
                pendingHistoryPreview = nil
                historyDraft = validated
                return
            }

            switch await appState.previewHistoryLimits(validated) {
            case let .failure(error):
                historyDraftError = L("预算校验失败：\(error.localizedDescription)", "Budget validation failed: \(error.localizedDescription)")
            case let .success(preview) where !preview.isEmpty:
                withAnimation(reduceMotion ? nil : PanelDesign.quickAnimation) {
                    pendingHistoryLimits = validated
                    pendingHistoryPreview = preview
                }
            case let .success(preview):
                if await appState.applyHistoryLimits(validated, expectedRevision: preview.revision) {
                    historyDraft = validated
                    pendingHistoryLimits = nil
                    pendingHistoryPreview = nil
                } else {
                    historyDraftError = appState.persistenceMessage ?? L("历史数据已变化，请重新调整。", "History data changed; try again.")
                }
            }
        } catch {
            historyDraftError = error.localizedDescription
        }
    }

    private func parseBudgetInt(_ text: String, field: String) throws -> Int {
        do {
            let value = try HistoryBudgetInputParser.parseUnsignedInteger(
                text,
                range: 0...Int64.max
            )
            guard value <= Int64(Int.max) else { throw HistoryBudgetInputError.overflow }
            return Int(value)
        } catch HistoryBudgetInputError.overflow {
            throw BudgetInputError.overflow(field)
        } catch {
            throw BudgetInputError.invalid(field)
        }
    }

    private func multiplied(_ value: Int, by multiplier: Int, field: String) throws -> Int {
        do {
            let result = try HistoryBudgetInputParser.scaled(Int64(value), by: Int64(multiplier))
            guard result <= Int64(Int.max) else { throw HistoryBudgetInputError.overflow }
            return Int(result)
        } catch {
            throw BudgetInputError.overflow(field)
        }
    }

    private func multiplied(_ value: Int, by multiplier: Int64, field: String) throws -> Int64 {
        do {
            return try HistoryBudgetInputParser.scaled(Int64(value), by: multiplier)
        } catch {
            throw BudgetInputError.overflow(field)
        }
    }
}

private enum BudgetInputError: LocalizedError {
    case invalid(String)
    case overflow(String)

    var errorDescription: String? {
        switch self {
        case let .invalid(field): return L("\(field)必须是有效的非负整数（仅允许数字和正确的分组符）。", "\(field) must be a valid non-negative integer.")
        case let .overflow(field): return L("\(field)数值过大，已拒绝应用。", "\(field) value is too large and was rejected.")
        }
    }
}
