import PastePlusCore
import PastePlusSync
import SwiftUI

/// 一份内容正在两台设备之间走，画成沿着连线移动的一个点。
struct SyncPulse {
    let deviceID: String
    let isOutgoing: Bool
}

/// 「我的设备」：左边是这台电脑，右边是其他设备，中间的线就是它们之间的连接。
struct SyncDeviceMap: View {
    @ObservedObject var sync: SyncController
    let isEnabled: Bool
    let editedDevice: String?
    let onEdit: (_ id: String, _ name: String) -> Void
    let onRemove: (SyncDeviceStatus) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isPanelVisible) private var isPanelVisible
    @State private var pulses: [Pulse] = []
    /// 连线画到了，或者有内容送到，数字就加一，图标随之荡开一圈。
    @State private var arrivals: [String: Int] = [:]

    private struct Pulse: Identifiable {
        let id = UUID()
        let content: SyncPulse
    }

    /// 还没有其他设备时，右边留一个空位。
    private static let vacancy = "vacancy"

    private var status: SyncStatus { sync.status }

    var body: some View {
        HStack(spacing: 84) {
            own.frame(width: 118)
            VStack(alignment: .leading, spacing: 16) {
                ForEach(status.devices) { device in
                    other(device).transition(.opacity)
                }
                if status.devices.isEmpty { vacancy.transition(.opacity) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 18)
        .backgroundPreferenceValue(SyncTileBounds.self) { tiles in
            GeometryReader { proxy in
                if let own = tiles[status.deviceID].map({ proxy[$0] }) {
                    ForEach(status.devices) { device in
                        if let tile = tiles[device.id].map({ proxy[$0] }) {
                            let curve = SyncCurve(from: own, to: tile)
                            SyncLinkLine(
                                curve: curve, width: proxy.size.width, state: device.connection, isMoving: isPanelVisible && !reduceMotion,
                                colors: [color(status.deviceColor), color(device.color)]
                            ) { arrivals[device.id, default: 0] += 1 }
                            ForEach(pulses.filter { $0.content.deviceID == device.id }) { pulse in
                                SyncPulseDot(
                                    curve: curve, isOutgoing: pulse.content.isOutgoing,
                                    color: color(pulse.content.isOutgoing ? status.deviceColor : device.color)
                                ) { finish(pulse) }
                            }
                        }
                    }
                    if status.devices.isEmpty, let tile = tiles[Self.vacancy].map({ proxy[$0] }) {
                        SyncLinkLine(
                            curve: SyncCurve(from: own, to: tile), width: proxy.size.width, state: isWaiting ? .connecting : .offline,
                            isMoving: isPanelVisible && !reduceMotion, colors: []
                        ) {}
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .onReceive(sync.pulses) { pulse in
            guard isPanelVisible, !reduceMotion else { return }
            pulses.append(Pulse(content: pulse))
        }
        .onChange(of: isPanelVisible) { _, isVisible in
            if !isVisible { pulses = [] }
        }
    }

    private func finish(_ pulse: Pulse) {
        pulses.removeAll { $0.id == pulse.id }
        arrivals[pulse.content.isOutgoing ? pulse.content.deviceID : status.deviceID, default: 0] += 1
    }

    private func color(_ index: Int) -> Color { ClipboardGroupColors.color(index) }

    /// 正等着另一台电脑来连，或者用恢复码加入后还在找。
    private var isWaiting: Bool {
        if case .hosting = sync.pairing { return true }
        return isEnabled && status.isLookingForDevices
    }

    private var own: some View {
        VStack(spacing: 7) {
            SyncDeviceTile(
                platform: .mac, color: color(status.deviceColor), light: isEnabled ? .on : .off,
                size: 44, arrivals: arrivals[status.deviceID] ?? 0
            )
            .anchorPreference(key: SyncTileBounds.self, value: .bounds) { [status.deviceID: $0] }
            VStack(spacing: 1) {
                Text(status.deviceName)
                    .font(PanelDesign.bodyFont.weight(.medium))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .truncationMode(.middle)
                    .help(status.deviceName)
                Text(L("这台电脑", "This computer"))
                    .font(PanelDesign.captionFont)
                    .foregroundStyle(PanelDesign.textMuted)
            }
            .lineLimit(1)
            editButton(status.deviceID, name: status.deviceName)
        }
    }

    private func other(_ device: SyncDeviceStatus) -> some View {
        HStack(spacing: 12) {
            SyncDeviceTile(
                platform: device.platform, color: color(device.color), light: .init(device.connection),
                size: 38, arrivals: arrivals[device.id] ?? 0
            )
            .anchorPreference(key: SyncTileBounds.self, value: .bounds) { [device.id: $0] }
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(PanelDesign.bodyFont.weight(.medium))
                    .foregroundStyle(PanelDesign.textPrimary)
                    .lineLimit(1)
                    .help(device.name)
                // 「刚刚还连着」「5 分钟前」会随时间变化。
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(isEnabled ? Self.describe(device, now: context.date) : L("没有连接", "Not connected"))
                        .contentTransition(.opacity)
                }
                .font(PanelDesign.captionFont)
                .foregroundStyle(PanelDesign.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                editButton(device.id, name: device.name)
                PanelToolbarIconButton(systemName: "trash", helpText: L("移除", "Remove")) { onRemove(device) }
                    .disabled(!isEnabled)
            }
        }
        .frame(minHeight: 44)
    }

    private func editButton(_ id: String, name: String) -> some View {
        PanelToolbarIconButton(
            systemName: "pencil", helpText: L("改名、换颜色", "Rename or Change Color"),
            foreground: editedDevice == id ? PanelDesign.accent : nil
        ) { onEdit(id, name) }
    }

    private var vacancy: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(PanelDesign.textDim.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                .frame(width: 38, height: 38)
                .overlay { Image(appSymbol: "laptopcomputer", pointSize: 16).foregroundStyle(PanelDesign.textDim) }
                .anchorPreference(key: SyncTileBounds.self, value: .bounds) { [Self.vacancy: $0] }
            VStack(alignment: .leading, spacing: 2) {
                Text(isWaiting ? L("正在等另一台电脑", "Waiting for another computer") : L("还没有其他设备", "No other devices yet"))
                    .font(PanelDesign.bodyFont.weight(.medium))
                    .foregroundStyle(PanelDesign.textSecondary)
                if !isWaiting {
                    Text(L("点“添加设备”，再到另一台电脑上加入", "Click Add Device, then join from the other computer"))
                        .font(PanelDesign.captionFont)
                        .foregroundStyle(PanelDesign.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(minHeight: 44)
    }

    static func describe(_ device: SyncDeviceStatus, now: Date) -> String {
        switch device.connection {
        case .lan: return L("已连接 · 局域网", "Connected · Local network")
        case .tailscale: return L("已连接 · 通过 Tailscale", "Connected · Through Tailscale")
        case .other: return L("已连接", "Connected")
        case .connecting: return L("正在连接…", "Connecting…")
        case .stopped: return L("那边关了同步，或者退出了 PastePlus", "Sync is off there, or PastePlus isn't running")
        case .offline:
            guard let lastSeen = device.lastSeen else { return L("还没有连上过", "Not connected yet") }
            guard now.timeIntervalSince(lastSeen) > 60 else { return L("离线 · 刚刚还连着", "Offline · Connected moments ago") }
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = AppLocalization.locale
            let ago = formatter.localizedString(for: lastSeen, relativeTo: now)
            return L("离线 · 上次连接：\(ago)", "Offline · Last connected \(ago)")
        }
    }
}

private struct SyncTileBounds: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// 一台设备的图标：底色是它的颜色，右下角的灯表示有没有连着。
struct SyncDeviceTile: View {
    enum Light {
        case on, waiting, off

        init(_ connection: SyncDeviceStatus.Connection) {
            self = connection.isConnected ? .on : connection == .connecting ? .waiting : .off
        }

        @MainActor var color: Color {
            switch self {
            case .on: PanelDesign.success
            case .waiting: PanelDesign.warning
            case .off: PanelDesign.textDim
            }
        }
    }

    let platform: SyncPlatform
    let color: Color
    let light: Light
    var size: CGFloat = 38
    var arrivals = 0

    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = theme.revision
        AppIcon(
            systemName: platform == .mac ? "laptopcomputer" : "desktopcomputer",
            size: .custom(pointSize: size * 0.45, containerSize: size, corner: size * 0.29), style: .badge(color)
        )
        .saturation(light == .off ? 0.25 : 1)
        .opacity(light == .off ? 0.7 : 1)
        .overlay { SyncRipple(color: color, corner: size * 0.29, trigger: arrivals, isEnabled: light == .on) }
        .overlay(alignment: .bottomTrailing) {
            Circle()
                .fill(light.color)
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(PanelDesign.settingsGroup, lineWidth: 1.5))
                .offset(x: 2.5, y: 2.5)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: light)
        .accessibilityHidden(true)
    }
}

/// 图标外面荡开的一圈，表示有东西到了。
struct SyncRipple: View {
    let color: Color
    let corner: CGFloat
    var scale = 1.42
    let trigger: Int
    var isEnabled = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Ripple {
        var scale = 1.0
        var opacity = 0.0
    }

    var body: some View {
        if !reduceMotion {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(color, lineWidth: 1.5)
                .keyframeAnimator(initialValue: Ripple(), trigger: trigger) { view, ripple in
                    view.scaleEffect(ripple.scale).opacity(ripple.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(1, duration: 0.01)
                        LinearKeyframe(scale, duration: 0.6, timingCurve: .easeOut)
                        LinearKeyframe(1, duration: 0.01)
                    }
                    KeyframeTrack(\.opacity) {
                        LinearKeyframe(isEnabled ? 0.65 : 0, duration: 0.01)
                        LinearKeyframe(0, duration: 0.6, timingCurve: .easeOut)
                    }
                }
        }
    }
}

/// 两台设备之间的连线，两头都是水平的。
private struct SyncCurve: Shape {
    var start: CGPoint
    var end: CGPoint

    init(from own: CGRect, to other: CGRect) {
        start = CGPoint(x: own.maxX + 9, y: own.midY)
        end = CGPoint(x: other.minX - 9, y: other.midY)
    }

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(start.animatableData, end.animatableData) }
        set { (start.animatableData, end.animatableData) = (newValue.first, newValue.second) }
    }

    private var middle: CGFloat { (start.x + end.x) / 2 }

    func path(in _: CGRect) -> Path {
        Path { path in
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
        }
    }

    func point(at progress: CGFloat) -> CGPoint {
        let (t, u) = (progress, 1 - progress)
        let (a, b, c, d) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
        return CGPoint(x: a * start.x + (b + c) * middle + d * end.x, y: (a + b) * start.y + (c + d) * end.y)
    }
}

/// 没连上时是虚线，正在连接时虚线往前走，连上后从这台电脑画过去变成实线。
private struct SyncLinkLine: View {
    let curve: SyncCurve
    /// 整块图的宽度，用来把渐变的两头对准连线的两头。
    let width: CGFloat
    let state: SyncDeviceStatus.Connection
    let isMoving: Bool
    let colors: [Color]
    /// 画到了另一台。
    let onDrawn: () -> Void

    @State private var drawn: CGFloat = 0

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !(isMoving && state == .connecting))) { context in
                curve.stroke(
                    state == .connecting ? PanelDesign.warning : PanelDesign.textDim.opacity(0.7),
                    style: StrokeStyle(
                        lineWidth: 1.5, lineCap: .round, dash: [1.5, 6],
                        dashPhase: state == .connecting ? -context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7.5) * 15 : 0
                    )
                )
            }
            .opacity(state.isConnected ? 0 : 1)
            curve
                .trim(from: 0, to: drawn)
                .stroke(
                    LinearGradient(
                        colors: colors, startPoint: UnitPoint(x: curve.start.x / width, y: 0), endPoint: UnitPoint(x: curve.end.x / width, y: 0)
                    ),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .opacity(state.isConnected ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.3), value: state)
        .onChange(of: state.isConnected, initial: true) { _, isConnected in
            guard isConnected else { return }
            guard isMoving else { return drawn = 1 }
            drawn = 0
            withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: 0.6)) { drawn = 1 } completion: { onDrawn() }
        }
    }
}

/// 沿着连线走一趟的点。
private struct SyncPulseDot: View {
    let curve: SyncCurve
    let isOutgoing: Bool
    let color: Color
    let onArrive: () -> Void

    @State private var progress: CGFloat = 0

    private struct Dot: Shape {
        let curve: SyncCurve
        var progress: CGFloat
        var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        func path(in _: CGRect) -> Path {
            let center = curve.point(at: progress)
            return Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
        }
    }

    var body: some View {
        Dot(curve: curve, progress: isOutgoing ? progress : 1 - progress)
            .fill(color)
            .shadow(color: color.opacity(0.7), radius: 4)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7)) { progress = 1 } completion: { onArrive() }
            }
    }
}

/// 改名字、换颜色的一条，出现在设备图下面。颜色点了就生效，名字按「完成」才改。
struct SyncDeviceEditor: View {
    @Binding var name: String
    let color: Int
    let onColor: (Int) -> Void
    let onDone: () -> Void
    let onCancel: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 14) {
            TextField(L("设备名称", "Device Name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(onDone)
                .onExitCommand(perform: onCancel)
                .frame(minWidth: 110, maxWidth: 210)
            HStack(spacing: 9) {
                ForEach(0..<SyncDeviceColor.count, id: \.self) { index in
                    PaletteSwatch(index: index, isSelected: index == color) { onColor(index) }
                }
            }
            Spacer(minLength: 0)
            Button(L("完成", "Done"), action: onDone)
                .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .onAppear { isFocused = true }
    }
}
