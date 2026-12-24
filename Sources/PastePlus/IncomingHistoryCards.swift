import PastePlusCore
import PastePlusSync
import SwiftUI

/// 正在从其他设备接收、先在历史里占着位置的一份内容。
///
/// 进度一秒变好几次，所以单独放在这里：只有它自己的卡片跟着重绘，整个列表不动。
@MainActor
final class IncomingTransfer: ObservableObject {
    let item: IncomingHistoryItem
    @Published var status: SyncTransferStatus
    /// 已经到齐，正在写进历史。
    var hasArrived = false

    init(_ status: SyncTransferStatus, source: String) {
        let kind: ClipboardKind = switch status.summary.kind {
        case .text: .text
        case .image: .image
        case .files: .file
        }
        item = IncomingHistoryItem(kind: kind, title: status.summary.label, source: source)
        self.status = status
    }

    var title: String {
        status.phase == .waiting ? L("等待继续", "Waiting") : L("正在接收", "Receiving")
    }

    var percent: String { "\(Int(status.fraction * 100))%" }
}

/// 还没传完的内容在历史面板里的样子：一把锁、一圈进度。传完后原地换成真正的卡片。
struct IncomingCardContent: View {
    @ObservedObject var transfer: IncomingTransfer
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        let status = transfer.status
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(transfer.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanelDesign.textMuted)
                    .fixedSize()
                Text(transfer.item.startedAt.panelRelativeAge)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PanelDesign.textDim)
                Spacer(minLength: 4)
                AppIcon(systemName: "lock.fill", size: .xs, style: .plain, foregroundColor: PanelDesign.textMuted)
            }
            .lineLimit(1)
            .padding(.top, 10)
            .padding(.bottom, 4)

            VStack(spacing: 5) {
                IncomingProgressRing(transfer: transfer, side: 40)
                Text(transfer.item.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .truncationMode(.middle)
                VStack(spacing: 1) {
                    Text(status.amount)
                        .monospacedDigit()
                    if let outlook = status.outlook { Text(outlook) }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(PanelDesign.textMuted)
                .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 4) {
                Image(appSymbol: "laptopcomputer", pointSize: 10)
                    .frame(width: 13, height: 13)
                Text(transfer.item.source)
                    .lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(PanelDesign.textDim)
            .padding(.top, 4)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 12)
    }
}

/// 下拉面板里的一行。
struct IncomingHistoryRow: View {
    @ObservedObject var transfer: IncomingTransfer

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(systemName: transfer.item.kind.panelFooterIcon, size: .xs, style: .badge(PanelDesign.textDim))
            Text(transfer.item.title)
                .font(PanelDesign.labelFont)
                .foregroundStyle(PanelDesign.textMuted)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(transfer.title) \(transfer.percent)")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(PanelDesign.textMuted)
                .fixedSize()
            Image(appSymbol: "lock.fill", pointSize: 10)
                .foregroundStyle(PanelDesign.textDim)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            ProgressView(value: transfer.status.fraction)
                .progressViewStyle(SyncProgressBarStyle(height: 2))
        }
        .incomingHelp(transfer)
    }
}

/// 下拉面板图片网格里的一格。
struct IncomingHistoryTile: View {
    @ObservedObject var transfer: IncomingTransfer

    var body: some View {
        let shape = PanelChromeShape(role: .card, corner: 8)
        shape
            .fill(PanelDesign.bgHighlight)
            .aspectRatio(1, contentMode: .fit)
            .overlay { IncomingProgressRing(transfer: transfer, side: 44) }
            .overlay(alignment: .topTrailing) {
                Image(appSymbol: "lock.fill", pointSize: 10)
                    .foregroundStyle(PanelDesign.textDim)
                    .padding(7)
            }
            .overlay { PanelChromeBorder(role: .card, color: PanelDesign.hairline, calibrationColor: PanelDesign.hairline, corner: 8) }
            .incomingHelp(transfer)
    }
}

/// 中间写着百分比的一圈进度。
private struct IncomingProgressRing: View {
    @ObservedObject var transfer: IncomingTransfer
    let side: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(PanelDesign.textMuted.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: transfer.status.fraction)
                .stroke(PanelDesign.accent.opacity(transfer.status.phase == .waiting ? 0.4 : 1), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(transfer.percent)
                .font(.system(size: side * 0.26, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(PanelDesign.textPrimary)
        }
        .frame(width: side, height: side)
    }
}

/// 细细的一条进度。
struct SyncProgressBarStyle: ProgressViewStyle {
    var height: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        Capsule()
            .fill(PanelDesign.textMuted.opacity(0.2))
            .frame(height: height)
            .overlay {
                GeometryReader { proxy in
                    Capsule()
                        .fill(PanelDesign.accent)
                        .frame(width: max(height, proxy.size.width * (configuration.fractionCompleted ?? 0)))
                }
            }
    }
}

private extension View {
    @MainActor
    func incomingHelp(_ transfer: IncomingTransfer) -> some View {
        let text = [
            "\(transfer.title) \(transfer.item.title)", transfer.item.source, transfer.status.amount, transfer.status.outlook,
        ].compactMap(\.self).joined(separator: "\n")
        return contentShape(Rectangle())
            .help(text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .contextMenu {
                Button(L("取消接收", "Stop Receiving")) { SyncController.shared.cancelTransfer(of: transfer.item) }
            }
    }
}

extension SyncTransferStatus {
    var fraction: Double { Double(completed) / Double(max(summary.size, completed, 1)) }

    /// 例如「3.4 MB / 10.9 MB」。
    var amount: String { "\(SyncClipSummary.format(completed)) / \(SyncClipSummary.format(summary.size))" }

    /// 接下来还要多久。速度说不准时没有。
    var outlook: String? {
        if phase == .waiting { return L("对方上线后继续", "Resumes when it's back online") }
        guard let bytesPerSecond, bytesPerSecond > 0 else { return nil }
        let minutes = Double(summary.size - completed) / Double(bytesPerSecond) / 60
        if minutes < 1 { return L("还需不到 1 分钟", "Less than a minute left") }
        if minutes < 60 { return L("约还需 \(Int(minutes.rounded())) 分钟", "About \(Int(minutes.rounded())) min left") }
        if minutes < 24 * 60 { return L("约还需 \(Int((minutes / 60).rounded())) 小时", "About \(Int((minutes / 60).rounded())) hr left") }
        return L("还需一天以上", "More than a day left")
    }
}
