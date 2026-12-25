import Foundation

/// 设置页分区键，用于新功能角标归属、侧栏红点提示与看过即消追踪。
public enum SettingsGuidanceSection: String, Codable, CaseIterable, Hashable, Sendable {
    case general
    case appearance
    case shortcuts
    case panels
    case history
    case screenshot
    case recording
    case sync
    case agents
    case permissions
    case support
}

/// 单个「NEW」引导角标的静态元数据。
public struct FeatureBadgeDescriptor: Equatable, Sendable, Identifiable {
    public let id: String
    public let section: SettingsGuidanceSection
    public let isAdvanced: Bool
    public let introducedVersion: String

    public init(
        id: String,
        section: SettingsGuidanceSection,
        isAdvanced: Bool,
        introducedVersion: String
    ) {
        self.id = id
        self.section = section
        self.isAdvanced = isAdvanced
        self.introducedVersion = introducedVersion
    }
}

/// 全量设置页新功能角标目录（macOS 与 Windows 共享同一套 ID 与引入版本）。
public enum FeatureBadgeCatalog {
    public static let historyTabs = "history_tabs"
    public static let soundFeedback = "sound_feedback"
    public static let screenshotPanelShortcuts = "screenshot_panel_shortcuts"
    public static let imageExportFormat = "image_export_format"
    public static let recordingUnlimitedMP4 = "recording_unlimited_mp4"
    public static let deviceSync = "device_sync"

    public static let all: [FeatureBadgeDescriptor] = [
        FeatureBadgeDescriptor(
            id: historyTabs,
            section: .panels,
            isAdvanced: false,
            introducedVersion: "0.21.0"
        ),
        FeatureBadgeDescriptor(
            id: soundFeedback,
            section: .general,
            isAdvanced: false,
            introducedVersion: "0.21.0"
        ),
        FeatureBadgeDescriptor(
            id: screenshotPanelShortcuts,
            section: .shortcuts,
            isAdvanced: true,
            introducedVersion: "0.21.0"
        ),
        FeatureBadgeDescriptor(
            id: imageExportFormat,
            section: .general,
            isAdvanced: false,
            introducedVersion: "0.21.1"
        ),
        FeatureBadgeDescriptor(
            id: recordingUnlimitedMP4,
            section: .recording,
            isAdvanced: false,
            introducedVersion: "0.21.1"
        ),
        FeatureBadgeDescriptor(
            id: deviceSync,
            section: .sync,
            isAdvanced: false,
            introducedVersion: "0.28.0"
        )
    ]

    public static let allIDs: [String] = all.map(\.id)

    public static func descriptor(for id: String) -> FeatureBadgeDescriptor? {
        all.first { $0.id == id }
    }

    public static func features(
        in section: SettingsGuidanceSection,
        isAdvanced: Bool? = nil
    ) -> [FeatureBadgeDescriptor] {
        all.filter { feature in
            guard feature.section == section else { return false }
            if let isAdvanced {
                return feature.isAdvanced == isAdvanced
            }
            return true
        }
    }
}

/// 跨端同步的设置引导状态：新手快速上手卡、版本更新微横幅与新功能角标已读记录。
public struct SettingsGuidance: Codable, Equatable, Sendable {
    public var quickStartDismissed: Bool
    public var lastSeenAppVersion: String
    public var dismissedUpdateBannerVersion: String
    public var seenFeatureIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case quickStartDismissed
        case lastSeenAppVersion
        case dismissedUpdateBannerVersion
        case seenFeatureIDs
    }

    public init(
        quickStartDismissed: Bool = false,
        lastSeenAppVersion: String = "",
        dismissedUpdateBannerVersion: String = "",
        seenFeatureIDs: [String] = []
    ) {
        self.quickStartDismissed = quickStartDismissed
        self.lastSeenAppVersion = lastSeenAppVersion
        self.dismissedUpdateBannerVersion = dismissedUpdateBannerVersion
        self.seenFeatureIDs = Self.deduplicated(seenFeatureIDs)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        quickStartDismissed = try container.decodeIfPresent(Bool.self, forKey: .quickStartDismissed) ?? false
        lastSeenAppVersion = try container.decodeIfPresent(String.self, forKey: .lastSeenAppVersion) ?? ""
        dismissedUpdateBannerVersion = try container.decodeIfPresent(String.self, forKey: .dismissedUpdateBannerVersion) ?? ""
        let rawSeen = try container.decodeIfPresent([String].self, forKey: .seenFeatureIDs) ?? []
        seenFeatureIDs = Self.deduplicated(rawSeen)
    }

    public static func currentAppVersion(bundle: Bundle = .main) -> String {
        (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// 启动时根据「全新安装 / 老用户首次升级 / 已知版本升级」对账引导状态。
    public mutating func reconcileOnLaunch(
        currentVersion: String,
        hasExistingSettings: Bool,
        guidanceWasPresent: Bool? = nil
    ) {
        let normalizedCurrent = Self.normalizedVersionString(currentVersion)
        let hadPersistedGuidance = guidanceWasPresent ?? !lastSeenAppVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if !hasExistingSettings {
            // 全新安装：展示快速上手卡，不显示更新微横幅与历史 NEW 角标。
            quickStartDismissed = false
            lastSeenAppVersion = normalizedCurrent
            dismissedUpdateBannerVersion = normalizedCurrent
            seenFeatureIDs = FeatureBadgeCatalog.allIDs
            return
        }

        if !hadPersistedGuidance {
            // 既有老用户升级到首次引入 SettingsGuidance 的版本：
            // 跳过新手卡、预标 0.21.0 特性为已读，保留 0.21.1 新特性角标与更新微横幅。
            quickStartDismissed = true
            let baselineSeen = FeatureBadgeCatalog.all
                .filter { Self.compareVersions($0.introducedVersion, "0.21.0") != .orderedDescending }
                .map(\.id)
            seenFeatureIDs = Self.deduplicated(seenFeatureIDs + baselineSeen)
            dismissedUpdateBannerVersion = ""
            lastSeenAppVersion = normalizedCurrent
            return
        }

        guard !normalizedCurrent.isEmpty else { return }

        let normalizedLastSeen = Self.normalizedVersionString(lastSeenAppVersion)
        if normalizedLastSeen != normalizedCurrent {
            // 已有引导状态的老版本升级：保留 quickStartDismissed，
            // 大于 lastSeenAppVersion 的新特性保持未读，更新 lastSeenAppVersion。
            seenFeatureIDs = Self.deduplicated(seenFeatureIDs)
            lastSeenAppVersion = normalizedCurrent
        }
    }

    public func isFeatureUnseen(_ featureID: String) -> Bool {
        guard FeatureBadgeCatalog.descriptor(for: featureID) != nil else { return false }
        return !seenFeatureIDs.contains(featureID)
    }

    public func hasUnseenFeatures(
        in section: SettingsGuidanceSection,
        isAdvanced: Bool? = nil
    ) -> Bool {
        FeatureBadgeCatalog.features(in: section, isAdvanced: isAdvanced).contains { feature in
            !seenFeatureIDs.contains(feature.id)
        }
    }

    public mutating func markFeatureSeen(_ featureID: String) {
        guard FeatureBadgeCatalog.descriptor(for: featureID) != nil else { return }
        if !seenFeatureIDs.contains(featureID) {
            seenFeatureIDs.append(featureID)
        }
    }

    /// 看过即消：切换分区或关闭设置页时调用。
    @discardableResult
    public mutating func markSectionSeen(
        _ section: SettingsGuidanceSection,
        includeBasic: Bool = true,
        includeAdvanced: Bool = false
    ) -> Bool {
        var changed = false
        for feature in FeatureBadgeCatalog.features(in: section) {
            let shouldMark = feature.isAdvanced ? includeAdvanced : includeBasic
            if shouldMark, !seenFeatureIDs.contains(feature.id) {
                seenFeatureIDs.append(feature.id)
                changed = true
            }
        }
        return changed
    }

    public mutating func dismissQuickStart() {
        quickStartDismissed = true
    }

    public mutating func dismissUpdateBanner(version: String) {
        dismissedUpdateBannerVersion = Self.normalizedVersionString(version)
    }

    public func shouldShowUpdateBanner(currentVersion: String) -> Bool {
        let normalizedCurrent = Self.normalizedVersionString(currentVersion)
        guard quickStartDismissed, !normalizedCurrent.isEmpty else { return false }
        return Self.normalizedVersionString(dismissedUpdateBannerVersion) != normalizedCurrent
    }

    /// 语义化版本号数字比较（忽略前导 `v`）。
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftParts = versionComponents(lhs)
        let rightParts = versionComponents(rhs)
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let left = index < leftParts.count ? leftParts[index] : 0
            let right = index < rightParts.count ? rightParts[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func normalizedVersionString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private static func versionComponents(_ raw: String) -> [Int] {
        let cleaned = normalizedVersionString(raw)
        guard !cleaned.isEmpty else { return [0] }
        return cleaned.split(separator: ".").map { segment in
            let digits = segment.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }

    private static func deduplicated(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
