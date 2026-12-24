import PastePlusCore
import PastePlusSync
import SwiftUI

/// 右键菜单和多选操作条里的「发送到设备」。没有加入同步时什么都没有。
@MainActor
enum DeviceMenu {
    /// - Parameters:
    ///   - host: 从哪个面板发，设备栏出现在它上面。
    ///   - onSent: 发出以后，例如退出多选。
    static func entries(
        for records: [ClipboardRecord], from host: DeviceBar.Host, onSent: @escaping () -> Void = {}
    ) -> [HistoryMenuEntry] {
        let targets = SyncController.shared.deliveryTargets
        guard !targets.isEmpty, !records.isEmpty else { return [] }
        // 还没送完的先给取消，免得又发一遍。
        if records.count == 1, let delivery = OutgoingDeliveries.shared.active(for: records[0].id) {
            let name = SyncDeviceDirectory.shared.name(ofDevice: delivery.deviceID)
            return [.action(L("取消发送到“\(name)”", "Cancel Sending to “\(name)”"), symbol: "xmark.circle") {
                SyncController.shared.cancel(delivery)
            }]
        }
        func entry(_ device: SyncDeviceStatus, title: (String) -> String) -> HistoryMenuEntry {
            let name = SyncDeviceDirectory.shared.name(ofDevice: device.id)
            let reason = device.deliveryObstacle.map { L("（\($0)）", " (\($0))") } ?? ""
            return .action(title(name) + reason, symbol: symbol(device.platform), isEnabled: device.takesDeliveries) {
                DeviceBar.shared.send(records, to: device.id, from: host)
                onSent()
            }
        }
        if targets.count == 1 { return [entry(targets[0]) { L("发送到“\($0)”", "Send to “\($0)”") }] }
        return [.submenu(L("发送到设备", "Send to Device"), symbol: "laptopcomputer", targets.map { entry($0) { $0 } })]
    }

    private static func symbol(_ platform: SyncPlatform) -> String { platform == .mac ? "laptopcomputer" : "desktopcomputer" }
}

extension HistoryPanelViewModel {
    var multiSelectedInOrder: [ClipboardRecord] { multiSelection.compactMap { multiSelectedRecords[$0] } }

    /// 多选操作条的「发送到设备」，以及多选时在勾选的卡片上点右键。
    func deviceMenuEntriesFromMultiSelection() -> [HistoryMenuEntry] {
        DeviceMenu.entries(for: multiSelectedInOrder, from: deviceBarHost) { [weak self] in self?.exitMultiSelect() }
    }

    /// 只有一台设备时不用再选一次，点了就发。
    func sendMultiSelectionToDevice() {
        let entries = deviceMenuEntriesFromMultiSelection()
        if entries.count == 1, case let .action(perform) = entries[0].kind, entries[0].isEnabled {
            perform()
        } else if entries.count == 1, case let .submenu(devices) = entries[0].kind {
            HistoryMenuPopup.show(devices)
        } else {
            HistoryMenuPopup.show(entries)
        }
    }
}

/// 多选操作条上的按钮，加入同步以后才有。
struct MultiSelectDeviceButton: View {
    @ObservedObject var model: HistoryPanelViewModel

    @ObservedObject private var sync = SyncController.shared

    var body: some View {
        let targets = sync.deliveryTargets
        if !targets.isEmpty {
            let name = targets.count == 1 ? SyncDeviceDirectory.shared.name(ofDevice: targets[0].id) : nil
            Button(action: model.sendMultiSelectionToDevice) {
                Label(name.map { L("发送到“\($0)”", "Send to “\($0)”") } ?? L("发送到设备", "Send to Device"), appSymbol: "laptopcomputer")
                    .lineLimit(1)
            }
            .buttonStyle(CapsuleActionButtonStyle())
            .disabled(model.multiSelection.isEmpty || !targets.contains(where: \.takesDeliveries))
            .help(targets.contains(where: \.takesDeliveries) ? L("也可以直接把勾选的卡片拖到设备上", "You can also drag the selected cards onto a device") : targets[0].deliveryObstacle ?? "")
        }
    }
}
