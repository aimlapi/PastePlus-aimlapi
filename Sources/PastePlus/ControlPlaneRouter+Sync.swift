#if PASTEPLUS_DEBUG_TOOLS
import AppKit
import CryptoKit
import PastePlusCore
import PastePlusSync

/// 由调试命令拎起来的卡片。
@MainActor private var debugLift: (DeviceBar.Host, RecordLift)?

/// 同步相关的调试命令：几个调试实例各用一块独立剪贴板，在一台电脑上互相同步。
extension ControlPlaneRouter {
    func handleSync(_ request: ControlRPCRequest) -> ControlRPCResponse {
        let sync = SyncController.shared
        let params = request.params ?? [:]
        func missing(_ name: String) -> ControlRPCResponse {
            .failure(id: request.id, code: ControlRPCError.invalidParams, message: "Missing or invalid '\(name)'.")
        }
        let endpoint = params["address"]?.stringValue.flatMap(SyncEndpoint.init(userInput:))

        switch request.method {
        case "sync.status":
            return .success(id: request.id, result: syncStatus())
        case "sync.create":
            sync.createSpace()
        case "sync.join":
            guard let code = params["code"]?.stringValue else { return missing("code") }
            do {
                try sync.joinSpace(recoveryCode: code, address: endpoint)
            } catch {
                return missing("code")
            }
        case "sync.leave":
            sync.leaveSpace()
        case "sync.host":
            sync.openPairingWindow()
        case "sync.pair":
            guard let endpoint else { return missing("address") }
            sync.pair(at: endpoint)
        case "sync.confirm":
            sync.confirmPairing(matches: params["matches"]?.boolValue ?? true)
        case "sync.cancelPairing":
            sync.cancelPairing()
        case "sync.connect":
            guard let endpoint else { return missing("address") }
            sync.connect(to: endpoint)
        case "sync.rename":
            guard let id = params["device"]?.stringValue, let name = params["name"]?.stringValue else { return missing("device/name") }
            sync.rename(device: id, to: name)
        case "sync.color":
            guard let id = params["device"]?.stringValue, let color = params["color"]?.intValue else { return missing("device/color") }
            sync.setColor(color, of: id)
        case "sync.page":
            // 代替点按，把设置页切到某个样子，用来截图。
            NotificationCenter.default.post(name: .debugSyncPage, object: nil, userInfo: [
                "joins": params["joins"]?.boolValue ?? false, "showsRecoveryCode": params["showsRecoveryCode"]?.boolValue ?? false,
                "edits": params["edits"]?.stringValue as Any, "name": params["name"]?.stringValue ?? ""
            ])
        case "sync.remove":
            guard let id = params["device"]?.stringValue else { return missing("device") }
            sync.remove(device: id)
        case "sync.settings":
            appState.updateSettings { settings in
                if let value = params["enabled"]?.boolValue { settings.sync.isEnabled = value }
                if let value = params["sends"]?.boolValue { settings.sync.sendsClipboard = value }
                if let value = params["receives"]?.boolValue { settings.sync.receivesClipboard = value }
                if let value = params["limitMB"]?.intValue { settings.sync.automaticLimitMB = value }
            }
        case "sync.presence":
            // 0 没有动静、1 在打字、2 在复制；没有这个参数时恢复成按真实的键盘鼠标判断。
            sync.debugPresence = params["value"]?.intValue.flatMap(SyncPresence.init(rawValue:))
        case "sync.offer":
            guard let offer = sync.hud.offers.first else { return missing("offer") }
            params["accept"]?.boolValue == false ? sync.hud.dismiss(offer) : sync.hud.accept(offer)
        case "sync.lift", "sync.hover", "sync.release", "sync.send", "sync.cancelSend", "sync.cardImage":
            guard let result = handleDeviceBar(request.method, params) else { return missing("panel/records/index") }
            return .success(id: request.id, result: result)
        case "sync.cancelTransfer":
            guard let transfer = sync.hud.transfers.first else { return missing("transfer") }
            sync.hud.onCancel(transfer.id)
        default:
            return .failure(id: request.id, code: ControlRPCError.methodNotFound, message: "Unknown method '\(request.method)'.")
        }
        return .success(id: request.id, result: .object(["ok": .bool(true)]))
    }

    /// 像别的应用那样写入和读取剪贴板。只对独立剪贴板开放，不碰用户正在用的。
    func handlePasteboard(_ request: ControlRPCRequest) -> ControlRPCResponse {
        let pasteboard = ClipboardCoordinator.shared.pasteboard
        guard DebugToolsSession.pasteboardName != nil, pasteboard.name != .general else {
            return .failure(id: request.id, code: ControlRPCError.forbidden, message: "Needs a private pasteboard: pass --pasteboard <name>.")
        }
        let params = request.params ?? [:]
        if request.method == "pasteboard.write" {
            if params["own"]?.boolValue == true, let text = params["text"]?.stringValue {
                // 像从历史粘贴那样，由 PastePlus 自己写。
                return .success(id: request.id, result: .object([
                    "ok": .bool(ClipboardCoordinator.shared.writeString(text)), "at": .double(Date().timeIntervalSince1970)
                ]))
            }
            var objects: [NSPasteboardWriting] = []
            if let paths = params["files"]?.arrayValue?.compactMap(\.stringValue), !paths.isEmpty {
                objects = paths.map { NSURL(fileURLWithPath: $0) }
            } else {
                let item = NSPasteboardItem()
                for (type, value) in params["types"]?.objectValue ?? [:] {
                    guard let base64 = value.stringValue, let data = Data(base64Encoded: base64) else { continue }
                    item.setData(data, forType: .init(type))
                }
                if let text = params["text"]?.stringValue { item.setString(text, forType: .string) }
                objects = [item]
            }
            ClipboardCoordinator.debugSource = params["application"]?.stringValue.map { ($0, params["applicationID"]?.stringValue) }
            pasteboard.clearContents()
            let ok = pasteboard.writeObjects(objects)
            return .success(id: request.id, result: .object([
                "ok": .bool(ok), "changeCount": .int(Int64(pasteboard.changeCount)), "at": .double(Date().timeIntervalSince1970)
            ]))
        }
        let types = (pasteboard.pasteboardItems ?? []).map { item in
            ControlJSONValue.object(Dictionary(uniqueKeysWithValues: item.types.map { type in
                let data = item.data(forType: type) ?? Data()
                let digest = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
                return (type.rawValue, .object(["size": .int(Int64(data.count)), "sha256": .string(digest)]))
            }))
        }
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return .success(id: request.id, result: .object([
            "changeCount": .int(Int64(pasteboard.changeCount)),
            "text": pasteboard.string(forType: .string).map { .string(String($0.prefix(4096))) } ?? .null,
            "files": .array(files.map { .string($0.path) }),
            "items": .array(types)
        ]))
    }

    /// 代替鼠标，把设备栏摆成拖拽中的某一步，用来截图和检查顺序。
    private func handleDeviceBar(_ method: String, _ params: [String: ControlJSONValue]) -> ControlJSONValue? {
        let bar = DeviceBar.shared
        let hosts: [String: DeviceBar.Host] = ["cards": .cards, "clothesline": .clothesline, "dropdown": .dropdown]
        let host = params["panel"]?.stringValue.flatMap { hosts[$0] } ?? .cards
        let count = params["count"]?.intValue ?? 1
        let records = Array(appState.records.dropFirst(params["skip"]?.intValue ?? 0).prefix(count))
        switch method {
        case "sync.lift":
            guard let state = RecordDragState.debugStates[host], let first = records.first, let window = bar.debugWindow(host) else { return nil }
            let card = DragSourceNSView.card(first.id, in: window)
            let picture = card?.view.snapshot()?.image ?? ClotheslineDragPayload.dragImage(for: first)
            let lift = RecordLift(records: records, image: RecordDragImage.lifted(picture, corner: card?.view.corner ?? 8, count: count))
            debugLift = (host, lift)
            state.begin(.record(first), lift)
        case "sync.hover":
            bar.debugHover(params["index"]?.intValue)
        case "sync.release":
            guard let (host, lift) = debugLift, let state = RecordDragState.debugStates[host] else { return nil }
            debugLift = nil
            let index = params["index"]?.intValue
            let isSent = index.map(bar.debugRelease) ?? false
            let point = index.flatMap(bar.debugPoint) ?? NSEvent.mouseLocation
            let landing = state.end(RecordDragEnd(
                liftID: lift.id, point: point, operation: isSent ? .copy : [], reason: index == nil ? .cancelledByUser : .rejectedByTarget,
                imageFrame: params["x"]?.doubleValue.flatMap { x in
                    params["y"]?.doubleValue.map { NSRect(x: x, y: $0, width: lift.image.size.width / 2, height: lift.image.size.height / 2) }
                }
            ))
            return .object(["ok": .bool(true), "landing": .string("\(landing.map { "\($0)" } ?? "stale")".prefix(12).description)])
        case "sync.send":
            guard let device = params["device"]?.stringValue, !records.isEmpty else { return nil }
            bar.send(records, to: device, from: params["panel"] == nil ? nil : host)
        case "sync.cancelSend":
            Set(OutgoingDeliveries.shared.byRecord.values.map(\.id)).forEach { id in
                OutgoingDeliveries.shared.byRecord.values.first { $0.id == id }.map(SyncController.shared.cancel)
            }
        case "sync.cardImage":
            // 拎起来的样子。
            guard let first = records.first, let window = bar.debugWindow(host), let card = DragSourceNSView.card(first.id, in: window),
                  let picture = card.view.snapshot(), let path = params["out"]?.stringValue else { return nil }
            let image = RecordDragImage.lifted(picture.image, corner: card.view.corner, count: count)
            guard let data = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) else { return nil }
            let file = AppPaths.supportDirectory.appendingPathComponent((path as NSString).lastPathComponent)
            try? data.write(to: file)
            return .object(["ok": .bool(true), "file": .string(file.path)])
        default: return nil
        }
        return .object(["ok": .bool(true), "bar": .string(bar.debugState), "window": .int(Int64(bar.debugPanel?.windowNumber ?? 0))])
    }

    private func syncStatus() -> ControlJSONValue {
        let sync = SyncController.shared
        let status = sync.status
        return .object([
            "configured": .bool(status.isConfigured),
            "running": .bool(status.isRunning),
            "live": .bool(sync.isLive),
            "deviceID": .string(status.deviceID),
            "deviceName": .string(status.deviceName),
            "deviceColor": .int(Int64(status.deviceColor)),
            "port": status.port.map { .int(Int64($0)) } ?? .null,
            "addresses": .array(status.addresses.map { .string($0) }),
            "issues": .array(status.issues.map { .string("\($0)") }),
            "devices": .array(status.devices.map { device in
                .object([
                    "id": .string(device.id), "name": .string(device.name), "platform": .string(device.platform.rawValue),
                    "connection": .string("\(device.connection)"), "color": .int(Int64(device.color)),
                    "direct": .string("\(device.direct)"), "takesDeliveries": .bool(device.takesDeliveries)
                ])
            }),
            "pairing": .string("\(sync.pairing)"),
            "recoveryCode": sync.recoveryCode.map { .string($0) } ?? .null,
            "failure": sync.failure.map { .string($0) } ?? .null,
            "offers": .array(sync.hud.offers.map { .string("\($0.origin.source.label): \($0.summary.line)") }),
            "transfers": .array(sync.hud.transfers.map { .string("\($0.origin.source.label): \($0.summary.line) \($0.completed) \($0.phase)") }),
            "messages": .array(sync.hud.messages.map { .string([$0.title, $0.detail].compactMap(\.self).joined(separator: " | ")) }),
            "deviceBar": .string(DeviceBar.shared.debugState),
            "deviceBarWindow": .int(Int64(DeviceBar.shared.debugPanel?.isVisible == true ? DeviceBar.shared.debugPanel?.windowNumber ?? 0 : 0)),
            "deviceBarFrame": .string(DeviceBar.shared.debugPanel.map { NSStringFromRect($0.frame) } ?? ""),
            "outgoing": .array(OutgoingDeliveries.shared.byRecord.map { .string("\($0.value.label) \($0.value.phase) \($0.value.fraction) cards=\($0.value.showsOnCards) hud=\($0.value.isInHUD)") }),
            "received": sync.receivedDirectory.map { .string($0.path) } ?? .null,
            "changedAt": .double(ClipboardCoordinator.shared.debugLastRemoteWrite?.timeIntervalSince1970 ?? 0)
        ])
    }
}
extension Notification.Name {
    static let debugSyncPage = Notification.Name("PastePlusDebugSyncPage")
}
#endif
