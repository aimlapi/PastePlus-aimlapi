import PastePlusCore
import PastePlusSync
import SwiftUI

/// 各台设备现在的名字和颜色。单独放在这里：连接状态一直在变，卡片只在改名、换颜色时才需要重绘。
@MainActor
final class SyncDeviceDirectory: ObservableObject {
    static let shared = SyncDeviceDirectory()

    struct Entry: Equatable {
        let name: String
        let color: Int
    }

    @Published private(set) var entries: [String: Entry] = [:]

    func update(_ status: SyncStatus) {
        var entries = Dictionary(status.devices.map { ($0.id, Entry(name: $0.name, color: $0.color)) }) { first, _ in first }
        entries[status.deviceID] = Entry(name: status.deviceName, color: status.deviceColor)
        if entries != self.entries { self.entries = entries }
    }

    func name(of device: ClipboardSource.Device) -> String { entries[device.id]?.name ?? device.name }

    /// 已经不在名单里的设备是灰色。
    func color(of device: ClipboardSource.Device) -> Color { ClipboardGroupColors.color(entries[device.id]?.color ?? -1) }

    func name(ofDevice id: String) -> String { entries[id]?.name ?? L("另一台设备", "The other device") }

    func color(ofDevice id: String) -> Color { ClipboardGroupColors.color(entries[id]?.color ?? -1) }

    /// 「设备名 · 应用名」，设备用现在的名字。
    func label(for source: ClipboardSource) -> String {
        var source = source
        if let device = source.device { source.device?.name = name(of: device) }
        return source.label
    }
}

/// 代表一台设备的小圆点。
struct SyncDeviceDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            // 卡片本身可能就是这种颜色（复制的是颜色值时），描一圈才看得见。
            .overlay { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 0.75) }
            .frame(width: size, height: size)
    }
}

extension SyncClipOrigin {
    /// 历史里记录来源的写法。
    var source: ClipboardSource {
        ClipboardSource(
            applicationName: application, applicationBundleIdentifier: applicationID, device: .init(id: deviceID, name: deviceName)
        )
    }
}
