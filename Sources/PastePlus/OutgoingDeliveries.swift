import PastePlusCore
import PastePlusSync
import SwiftUI

/// 用户发给一台设备的一次内容，可能有好几条。
///
/// 进度一秒变好几次，所以单独放在这里：只有显示它的那一小块跟着重绘。
@MainActor
final class OutgoingDelivery: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case sending
        /// 对方刚断开，连上后继续。
        case waiting
        case delivered
        case cancelled
        /// 附带给用户看的原因。
        case failed(String)

        var isFinished: Bool { self != .sending && self != .waiting }
    }

    /// 同时在路上的不超过这么多份，免得一批图片一起占着内存。
    private static let maximumInFlight = 4

    private struct Part {
        let recordID: UUID
        /// 已经交给引擎。
        var isStarted = false
        var fraction = 0.0
        var phase = Phase.sending
    }

    nonisolated let id = UUID()
    let deviceID: String
    /// 例如「一张图片」「3 条内容」。
    let label: String
    let startedAt = SyncClock.now
    /// 每条内容一次发送，键是交给引擎的编号。
    private var parts: [UUID: Part]
    /// 全部内容的平均进度，只增不减。
    @Published private(set) var fraction = 0.0
    @Published private(set) var phase = Phase.sending
    /// 进度显示在原来的卡片上。设备栏还显示着的时候不重复显示。
    @Published var showsOnCards = false
    /// 正由屏幕角落的提示显示：用快捷键发送时面板没有打开。
    var isInHUD = false

    init(_ records: [ClipboardRecord], to deviceID: String) {
        self.deviceID = deviceID
        label = Self.describe(records)
        parts = Dictionary(uniqueKeysWithValues: records.map { (UUID(), Part(recordID: $0.id)) })
    }

    private static func describe(_ records: [ClipboardRecord]) -> String {
        guard records.count == 1, let record = records.first else { return L("\(records.count) 条内容", "\(records.count) items") }
        switch record.kind {
        case .text: return L("一段文字", "Text")
        case .link: return L("一个链接", "Link")
        case .image: return L("一张图片", "Image")
        case .file:
            let names = record.filePaths.map { ($0 as NSString).lastPathComponent }
            return SyncClipSummary.label(names: names, count: names.count)
        }
    }

    var count: Int { parts.count }
    var recordIDs: [UUID] { parts.values.map(\.recordID) }
    var unfinishedTokens: [UUID] { parts.filter { !$0.value.phase.isFinished }.map(\.key) }
    var deliveredCount: Int { parts.values.filter { $0.phase == .delivered }.count }

    var isBusy: Bool { parts.values.filter { $0.isStarted && !$0.phase.isFinished }.count >= Self.maximumInFlight }

    func markStarted(_ token: UUID) { parts[token]?.isStarted = true }

    func token(for record: UUID) -> UUID? { parts.first { $0.value.recordID == record }?.key }

    /// 一条内容自己的进度。
    func fraction(of record: UUID) -> Double { parts.values.first { $0.recordID == record }?.fraction ?? 0 }

    func phase(of record: UUID) -> Phase? { parts.values.first { $0.recordID == record }?.phase }

    fileprivate func update(_ token: UUID, fraction: Double?, phase: Phase) {
        guard var part = parts[token], !part.phase.isFinished else { return }
        part.phase = phase
        part.fraction = phase == .delivered ? 1 : max(part.fraction, fraction ?? 0)
        parts[token] = part
        self.fraction = max(self.fraction, parts.values.reduce(0) { $0 + $1.fraction } / Double(max(parts.count, 1)))
        self.phase = overall
    }

    private var overall: Phase {
        let phases = parts.values.map(\.phase)
        if phases.contains(.sending) { return .sending }
        if phases.contains(.waiting) { return .waiting }
        let failure = phases.compactMap { if case let .failed(reason) = $0 { reason } else { nil } }.first
        if let failure {
            let failed = phases.count - deliveredCount
            guard phases.count > 1 else { return .failed(failure) }
            return .failed(L("\(phases.count) 条里有 \(failed) 条没送到：\(failure)", "\(failed) of \(phases.count) not delivered: \(failure)"))
        }
        return phases.contains(.cancelled) ? .cancelled : .delivered
    }

    /// 例如「35%」。很小的内容一次就到，没有中间过程。
    var percent: String? { fraction > 0 && fraction < 1 ? "\(Int(fraction * 100))%" : nil }
}

/// 正在发出的内容，以及原来的卡片上要不要显示进度。
@MainActor
final class OutgoingDeliveries: ObservableObject {
    static let shared = OutgoingDeliveries()

    /// 键是历史记录。同一条内容又发了一次时，以后一次为准。
    @Published private(set) var byRecord: [UUID: OutgoingDelivery] = [:]
    private var byToken: [UUID: OutgoingDelivery] = [:]
    /// 一次发送有了结果，或者被取消。
    var onFinish: (OutgoingDelivery) -> Void = { _ in }

    private init() {}

    func add(_ delivery: OutgoingDelivery) {
        for token in delivery.unfinishedTokens { byToken[token] = delivery }
        for record in delivery.recordIDs { byRecord[record] = delivery }
    }

    /// 还没有结果的那次发送。
    func active(for record: UUID) -> OutgoingDelivery? {
        byRecord[record].flatMap { $0.phase(of: record)?.isFinished == false ? $0 : nil }
    }

    func handle(_ status: SyncDeliveryStatus) {
        let fraction = status.total > 0 ? Double(status.completed) / Double(status.total) : nil
        update(status.id, fraction: fraction, phase: Self.phase(status.phase))
    }

    func fail(_ token: UUID, _ error: Error) {
        update(token, fraction: nil, phase: .failed(Self.explain(error as? SyncError)))
    }

    func cancel(_ token: UUID) { update(token, fraction: nil, phase: .cancelled) }

    private func update(_ token: UUID, fraction: Double?, phase: OutgoingDelivery.Phase) {
        guard let delivery = byToken[token] else { return }
        delivery.update(token, fraction: fraction, phase: phase)
        if phase.isFinished { byToken[token] = nil }
        guard delivery.phase.isFinished else { return }
        onFinish(delivery)
        Task {
            // 打勾或叹号在卡片上停一下再消失。
            try? await Task.sleep(for: .seconds(delivery.phase == .cancelled ? 0.1 : 1.6))
            for record in delivery.recordIDs where byRecord[record] === delivery { byRecord[record] = nil }
        }
    }

    private static func phase(_ phase: SyncDeliveryStatus.Phase) -> OutgoingDelivery.Phase {
        switch phase {
        case .running: .sending
        case .waiting: .waiting
        case .delivered: .delivered
        case .cancelled: .cancelled
        case .cancelledByPeer: .failed(L("对方取消了接收", "It was cancelled on the other computer"))
        case .declined: .failed(L("那边关了接收", "Receiving is turned off there"))
        case let .failed(error): .failed(explain(error))
        }
    }

    private static func explain(_ error: SyncError?) -> String {
        switch error {
        case .closed, .timedOut: L("那边离线了", "It went offline")
        case .sourceUnavailable: L("原文件已经不在了", "The original file is gone")
        case .tooLarge: L("一次最多发 2000 个文件", "Up to 2,000 files at once")
        case .diskFull: L("那边磁盘空间不够", "Not enough disk space there")
        case nil: L("文件读不出来", "The file can't be read")
        default: L("传输中断了", "The transfer was interrupted")
        }
    }
}

extension SyncDeviceStatus {
    /// 现在不能发过去的原因。能发时为空。
    var deliveryObstacle: String? {
        if takesDeliveries { return nil }
        switch connection {
        case .connecting: return L("正在连接…", "Connecting…")
        case .offline, .stopped: return L("离线", "Offline")
        case .lan, .tailscale, .other: break
        }
        return switch direct {
        case .off: L("那边关了接收", "Receiving is off")
        case .outdated: L("需要更新 PastePlus", "Needs an update")
        case .unknown, .ready: L("正在连接…", "Connecting…")
        }
    }
}

// MARK: - 原来的卡片上的进度

/// 内容还在发送时，显示在原来那张卡片或那一行上。
struct OutgoingBadge: View {
    let recordID: UUID
    var isCompact = false

    @ObservedObject private var deliveries = OutgoingDeliveries.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let delivery = deliveries.byRecord[recordID] {
                OutgoingBadgeContent(recordID: recordID, delivery: delivery, isCompact: isCompact)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: deliveries.byRecord[recordID]?.id)
    }
}

private struct OutgoingBadgeContent: View {
    let recordID: UUID
    @ObservedObject var delivery: OutgoingDelivery
    let isCompact: Bool

    @ObservedObject private var directory = SyncDeviceDirectory.shared
    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = theme.revision
        let phase = delivery.phase(of: recordID) ?? .cancelled
        let color = directory.color(ofDevice: delivery.deviceID)
        ZStack {
            if delivery.showsOnCards, phase != .cancelled {
                HStack(spacing: 5) {
                    ZStack {
                        switch phase {
                        case .delivered:
                            Image(appSymbol: "checkmark.circle.fill", pointSize: 13).foregroundStyle(PanelDesign.success)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                        case .failed:
                            Image(appSymbol: "exclamationmark.triangle.fill", pointSize: 12).foregroundStyle(PanelDesign.danger)
                                .transition(.opacity)
                        case .sending, .waiting, .cancelled:
                            ring(color, isWaiting: phase == .waiting)
                        }
                    }
                    .frame(width: 14, height: 14)
                    if !isCompact || phase == .sending {
                        Text(text(phase))
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(PanelDesign.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.leading, 5)
                .padding(.trailing, 8)
                .frame(height: 22)
                .background(Capsule().fill(PanelDesign.bgElevated).shadow(color: .black.opacity(0.16), radius: 4, y: 1.5))
                .overlay(Capsule().strokeBorder(border(phase, color).opacity(0.55), lineWidth: 1))
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85, anchor: .bottomTrailing).combined(with: .opacity))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(directory.name(ofDevice: delivery.deviceID)) \(text(phase))")
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.72), value: phase)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.72), value: delivery.showsOnCards)
    }

    private func ring(_ color: Color, isWaiting: Bool) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.03, delivery.fraction(of: recordID)))
                .stroke(color.opacity(isWaiting ? 0.4 : 1), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1.5)
        .animation(.linear(duration: 0.25), value: delivery.fraction(of: recordID))
    }

    private func border(_ phase: OutgoingDelivery.Phase, _ color: Color) -> Color {
        switch phase {
        case .delivered: PanelDesign.success
        case .failed: PanelDesign.danger
        case .sending, .waiting, .cancelled: color
        }
    }

    private func text(_ phase: OutgoingDelivery.Phase) -> String {
        let name = directory.name(ofDevice: delivery.deviceID)
        switch phase {
        case .sending:
            let percent = "\(Int(delivery.fraction(of: recordID) * 100))%"
            return isCompact ? percent : "\(name) \(percent)"
        case .waiting: return L("等“\(name)”连上", "Waiting for \(name)")
        case .delivered: return L("已送到", "Delivered")
        case .failed: return L("没有送到", "Not delivered")
        case .cancelled: return ""
        }
    }
}
