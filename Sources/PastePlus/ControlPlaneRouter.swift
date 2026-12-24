#if PASTEPLUS_DEBUG_TOOLS
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import PastePlusCore

/// 把控制通道的 JSON-RPC 请求分派到主线程上的 PastePlus 控制器。只在调试构建里存在，
/// 且调试版只在隔离数据目录里开放控制通道。
@MainActor
final class ControlPlaneRouter {
    private unowned let appDelegate: AppDelegate
    let appState: AppState
    private let launchOptions: LaunchOptions
    private let captureEngine = SelfCaptureEngine()

    init(
        appDelegate: AppDelegate,
        appState: AppState,
        launchOptions: LaunchOptions
    ) {
        self.appDelegate = appDelegate
        self.appState = appState
        self.launchOptions = launchOptions
    }

    func handle(_ request: ControlRPCRequest) async -> ControlRPCResponse {
        let params = request.params ?? [:]
        switch request.method {
        case "state.dump":
            return .success(id: request.id, result: dumpState())

        case "settings.patch":
            return patchSettings(id: request.id, params: params)

        case "backdrop.show":
            let screenKey = params["screen"]?.stringValue ?? "retina"
            let preset = params["preset"]?.stringValue ?? "light"
            let width = params["width"]?.doubleValue.map { CGFloat($0) }
            let height = params["height"]?.doubleValue.map { CGFloat($0) }
            guard let frame = captureEngine.showBackdrop(
                screenKey: screenKey,
                preset: preset,
                width: width,
                height: height
            ) else {
                return .failure(id: request.id, code: ControlRPCError.internalError, message: "Unable to show backdrop.")
            }
            return .success(id: request.id, result: .object([
                "ok": .bool(true),
                "windowNumber": .int(Int64(captureEngine.backdropWindowNumber ?? 0)),
                "frame": rectValue(frame)
            ]))

        case "backdrop.hide":
            captureEngine.hideBackdrop()
            return .success(id: request.id, result: .object(["ok": .bool(true)]))

        case "panel.show":
            return await showPanel(id: request.id, params: params)

        case "panel.hide":
            let panelName = params["panel"]?.stringValue ?? "all"
            appDelegate.debugHidePanel(named: panelName)
            return .success(id: request.id, result: .object(["ok": .bool(true)]))

        case "pin.create":
            return createPin(id: request.id, params: params)

        case "pin.clear":
            ScreenshotPinBoard.shared.removeAll()
            return .success(id: request.id, result: .object(["ok": .bool(true)]))

        case "screenshot.demo":
            return await startScreenshotDemo(id: request.id, params: params)

        case "screenshot.dismiss":
            appDelegate.debugDismissScreenshotDemo()
            return .success(id: request.id, result: .object(["ok": .bool(true)]))

        case "capture.self":
            return await captureSelf(id: request.id, params: params)

        case "clipboard.search":
            return await searchClipboard(id: request.id, params: params)

        case "todo.list":
            let items: [ControlJSONValue] = appState.todos.map { todo in
                .object([
                    "id": .string(todo.id.uuidString),
                    "title": .string(SecretRedactor.redact(todo.title).text),
                    "detail": .string(SecretRedactor.redact(todo.detail).text),
                    "category": .string(todo.categoryPath),
                    "isCompleted": .bool(todo.isCompleted),
                    "priority": .string(todo.priority.rawValue)
                ])
            }
            return .success(id: request.id, result: .object([
                "count": .int(Int64(items.count)),
                "items": .array(items)
            ]))

        case "todo.create":
            guard let title = params["title"]?.stringValue, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(id: request.id, code: ControlRPCError.invalidParams, message: "Missing 'title'.")
            }
            let detail = params["detail"]?.stringValue ?? ""
            let category = params["category"]?.stringValue ?? "最近待办"
            let priority = params["priority"]?.stringValue.flatMap(TodoPriority.init(rawValue:)) ?? .normal
            guard let todo = appState.createTodo(
                title: title,
                detail: detail,
                categoryPath: category,
                dueDate: nil,
                priority: priority
            ) else {
                return .failure(id: request.id, code: ControlRPCError.internalError, message: "Failed to create todo.")
            }
            return .success(id: request.id, result: .object([
                "id": .string(todo.id.uuidString),
                "title": .string(todo.title),
                "category": .string(todo.categoryPath)
            ]))

        case "seed.reset":
            guard DebugDataDirectory.isIsolated else {
                return .failure(id: request.id, code: ControlRPCError.forbidden, message: "seed.reset requires an isolated data directory.")
            }
            let profile = params["profile"]?.stringValue ?? launchOptions.demoSeedProfile ?? "showcase"
            do {
                // 先关掉数据库连接再删文件，否则旧连接会继续写已被删除的库。
                appState.flushPendingSave()
                appState.closePersistence()
                try DebugDataDirectory.resetContents()
                appState.load()
                try await DemoSeedBuilder.seed(profile: profile, into: appState)
                return .success(id: request.id, result: .object(["ok": .bool(true), "profile": .string(profile)]))
            } catch {
                return .failure(id: request.id, code: ControlRPCError.internalError, message: error.localizedDescription)
            }

        case "diag.tail":
            let linesCount = max(1, min(500, params["lines"]?.intValue ?? 80))
            let text = (try? String(contentsOf: DiagnosticLogger.currentLogURL, encoding: .utf8)) ?? ""
            let tail = text.split(separator: "\n").suffix(linesCount).map(String.init)
            return .success(id: request.id, result: .object([
                "lines": .array(tail.map { .string($0) })
            ]))

        case "pasteboard.write", "pasteboard.read":
            return handlePasteboard(request)

        case let method where method.hasPrefix("sync."):
            return handleSync(request)

        case "app.quit":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApp.terminate(nil)
            }
            return .success(id: request.id, result: .object(["ok": .bool(true)]))

        default:
            return .failure(
                id: request.id,
                code: ControlRPCError.methodNotFound,
                message: "Unknown method '\(request.method)'."
            )
        }
    }

    // MARK: - Method Implementations

    private func dumpState() -> ControlJSONValue {
        let screens: [ControlJSONValue] = NSScreen.screens.map { screen in
            .object([
                "name": .string(screen.localizedName),
                "scale": .double(Double(screen.backingScaleFactor)),
                "frame": rectValue(screen.frame),
                "visibleFrame": rectValue(screen.visibleFrame)
            ])
        }

        let windows: [ControlJSONValue] = appDelegate.debugWindowSnapshots(backdropWindowNumber: captureEngine.backdropWindowNumber, backdropFrame: captureEngine.backdropFrame).map { snap in
            .object([
                "key": .string(snap.key),
                "windowNumber": .int(Int64(snap.windowNumber)),
                "visible": .bool(snap.isVisible),
                "level": .int(Int64(snap.level)),
                "frame": rectValue(snap.frame)
            ])
        }

        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "dev"
        let build = (info?["CFBundleVersion"] as? String) ?? "0"

        return .object([
            "pid": .int(Int64(ProcessInfo.processInfo.processIdentifier)),
            "version": .string(version),
            "build": .string(build),
            "dataDir": .string(AppPaths.supportDirectory.path),
            "isolated": .bool(DebugDataDirectory.isIsolated),
            "instanceID": .string(launchOptions.instanceID),
            "theme": .string(appState.settings.theme.rawValue),
            "themeStyle": .string(appState.settings.themeStyle.rawValue),
            "themePalette": .string(PanelTheme.paletteID.rawValue),
            "themeColorSelection": .string(appState.settings.themeColorSelection.rawValue),
            "prefersNativeLiquidGlass": .bool(appState.settings.prefersNativeLiquidGlass),
            "usesNativeLiquidGlass": .bool(PanelTheme.usesNativeLiquidGlass),
            "clotheslineRailSoftness": .double(appState.settings.effectiveClotheslineRailSoftness),
            "language": .string(appState.settings.language.rawValue),
            "historyPanelStyle": .string(appState.settings.historyPanelStyle.rawValue),
            "historyTabs": .object([
                "order": .array(appState.settings.historyTabs.order.map { .string($0.rawValue) }),
                "hidden": .array(appState.settings.historyTabs.hidden.map { .string($0.rawValue) }),
                "visible": .array(appState.settings.historyTabs.visibleTabs.map { .string($0.rawValue) })
            ]),
            "openTodoInHistoryPanel": .bool(appState.settings.openTodoInHistoryPanel),
            "accessibilityGranted": .bool(AXIsProcessTrusted()),
            "screenCaptureGranted": .bool(CGPreflightScreenCaptureAccess()),
            "counts": .object([
                "records": .int(Int64(appState.historyTotalCount)),
                "loadedRecords": .int(Int64(appState.records.count)),
                "groups": .int(Int64(appState.groups.count)),
                "todos": .int(Int64(appState.todos.count)),
                "qrCodes": .int(Int64(appState.qrCodes.count)),
                "pins": .int(Int64(ScreenshotPinBoard.shared.windowNumbers.count))
            ]),
            "screens": .array(screens),
            "windows": .array(windows)
        ])
    }

    private func patchSettings(id: ControlJSONValue?, params: [String: ControlJSONValue]) -> ControlRPCResponse {
        appState.updateSettings { settings in
            if let raw = params["theme"]?.stringValue, let theme = AppTheme(rawValue: raw) {
                settings.theme = theme
            }
            if let raw = params["themeStyle"]?.stringValue, let style = ThemeStyle(rawValueOrAlias: raw) {
                settings.themeStyle = style
            }
            if let raw = params["themeColor"]?.stringValue ?? params["themePalette"]?.stringValue,
               let selection = ThemeColorSelection(rawValue: raw)
            {
                settings.themeColorSelection = selection
            }
            if let raw = params["language"]?.stringValue, let lang = AppLanguage(rawValue: raw) {
                settings.language = lang
            }
            if let raw = params["historyPanelStyle"]?.stringValue, let style = HistoryPanelStyle(rawValue: raw) {
                settings.historyPanelStyle = style
            }
            if let raw = params["historyPanelPlacement"]?.stringValue, let placement = HistoryPanelPlacement(rawValue: raw) {
                settings.historyPanelPlacement = placement
            }
            if let raw = params["todoPanelPlacement"]?.stringValue, let placement = TodoPanelPlacement(rawValue: raw) {
                settings.todoPanelPlacement = placement
            }
            if let rawOrder = params["historyTabOrder"]?.arrayValue?.compactMap(\.stringValue) {
                settings.historyTabs.order = rawOrder.compactMap(HistoryFilter.init(rawValue:))
            }
            if let rawHidden = params["hiddenHistoryTabs"]?.arrayValue?.compactMap(\.stringValue) {
                settings.historyTabs.hidden = rawHidden.compactMap(HistoryFilter.init(rawValue:))
            }
            if let val = params["openTodoInHistoryPanel"]?.boolValue {
                settings.openTodoInHistoryPanel = val
            }
            if let autoHide = params["autoHideEnabled"]?.boolValue {
                settings.autoHidePanels = autoHide
            }
            if let opacity = params["glassOpacity"]?.doubleValue {
                settings.surfaceSolidity = opacity
            }
            if let opacityValue = params["surfaceOpacity"] {
                if case .null = opacityValue {
                    settings.themeStyleSurfaceOpacity.removeValue(forKey: settings.themeStyle)
                } else if let opacity = opacityValue.doubleValue {
                    settings.surfaceOpacity = opacity
                }
            }
            if let nativeGlass = params["prefersNativeLiquidGlass"]?.boolValue {
                settings.prefersNativeLiquidGlass = nativeGlass
            }
            if let softnessValue = params["clotheslineRailSoftness"] {
                if case .null = softnessValue {
                    settings.clotheslineRailSoftness = nil
                } else if let softness = softnessValue.doubleValue {
                    settings.clotheslineRailSoftness = ClotheslineRailSoftness.clamped(softness)
                }
            }
            if let raw = params["recordingFormat"]?.stringValue, let fmt = ScreenRecordFileFormat(rawValue: raw) {
                settings.screenRecordSettings.exportFormat = fmt
            }
            if let fps = params["recordingFrameRate"]?.intValue {
                settings.screenRecordSettings.framesPerSecond = fps
            }
            if let dur = params["recordingDurationSeconds"]?.intValue {
                settings.screenRecordSettings.durationSeconds = Double(dur)
            }
            if let val = params["recordingShowCursor"]?.boolValue {
                settings.screenRecordSettings.showsCursor = val
            }
            if let val = params["recordingShowClickEffects"]?.boolValue {
                settings.screenRecordSettings.showClickEffects = val
            }
            if let val = params["recordingShowKeystrokes"]?.boolValue {
                settings.screenRecordSettings.showKeyHUD = val
            }
            if let val = params["recordingSystemAudioEnabled"]?.boolValue {
                settings.screenRecordSettings.recordSystemAudio = val
            }
            if let val = params["recordingMicrophoneEnabled"]?.boolValue {
                settings.screenRecordSettings.recordMicrophone = val
            }
            if let val = params["recordingAutoZoomEnabled"]?.boolValue {
                settings.screenRecordSettings.autoZoomEnabled = val
            }
            if let raw = params["recordingAutoZoomLens"]?.stringValue, let lens = ScreenRecordAutoZoomIntensity(rawValue: raw) {
                settings.screenRecordSettings.autoZoomIntensity = lens
            }
            if let raw = params["recordingAutoZoomSensitivity"]?.stringValue, let sens = ScreenRecordAutoZoomSensitivity(rawValue: raw) {
                settings.screenRecordSettings.autoZoomSensitivity = sens
            }
        }
        return .success(id: id, result: .object(["ok": .bool(true)]))
    }

    private func showPanel(id: ControlJSONValue?, params: [String: ControlJSONValue]) async -> ControlRPCResponse {
        guard let panelName = params["panel"]?.stringValue else {
            return .failure(id: id, code: ControlRPCError.invalidParams, message: "Missing 'panel'.")
        }
        let screen = captureEngine.resolveScreen(params["screen"]?.stringValue ?? "retina")
        let autoHide = params["autoHide"]?.boolValue ?? false

        switch panelName.lowercased() {
        case "history":
            appDelegate.debugShowHistoryPanel(on: screen, autoHide: autoHide)
            let filter: HistoryFilter? = params["filter"]?.stringValue.flatMap { raw in
                switch raw.lowercased() {
                case "all": return .all
                case "favorites": return .favorites
                case "text": return .text
                case "link": return .link
                case "image": return .image
                case "todo", "todos": return .todos
                case "qrcode", "qrcodes": return .qrCodes
                default: return nil
                }
            }
            let multiSelect = params["multiSelect"]?.boolValue
            let multiSelectCount = params["multiSelectCount"]?.intValue
            let openFolderName = params["openFolderName"]?.stringValue
            let closeFolder = params["closeFolder"]?.boolValue ?? false
            if filter != nil || multiSelect != nil || openFolderName != nil || closeFolder {
                // Allow `prepareHistoryPresentation()` / `.onChange(of: historyPresentationID)` to settle first.
                try? await Task.sleep(nanoseconds: 250_000_000)
                appState.debugUIControl.sendHistoryCommand(
                    filter: filter,
                    enterMultiSelect: multiSelect,
                    multiSelectCount: multiSelectCount,
                    openFolderName: openFolderName,
                    closeFolder: closeFolder
                )
            }
            if let x = params["x"]?.doubleValue, let y = params["y"]?.doubleValue {
                appDelegate.debugMovePanel(named: "history", origin: NSPoint(x: x, y: y))
            }

        case "todo":
            appDelegate.debugShowTodoPanel(on: screen, autoHide: autoHide)
            if let tab = params["tab"]?.stringValue {
                appState.debugUIControl.selectTodoTab(tab)
            }
            if let x = params["x"]?.doubleValue, let y = params["y"]?.doubleValue {
                appDelegate.debugMovePanel(named: "todo", origin: NSPoint(x: x, y: y))
            }

        case "settings":
            let width = params["width"]?.doubleValue.map { CGFloat($0) }
            let height = params["height"]?.doubleValue.map { CGFloat($0) }
            appDelegate.debugShowSettingsPanel(on: screen, width: width, height: height)
            if let section = params["section"]?.stringValue {
                appState.debugUIControl.selectSettingsSection(section)
            }
            if let x = params["x"]?.doubleValue, let y = params["y"]?.doubleValue {
                appDelegate.debugMovePanel(named: "settings", origin: NSPoint(x: x, y: y))
            }

        case "collage":
            let width = params["width"]?.doubleValue.map { CGFloat($0) }
            let height = params["height"]?.doubleValue.map { CGFloat($0) }
            appDelegate.debugShowCollagePanel(on: screen, width: width, height: height)
            let aspectID = params["aspect"]?.stringValue
            let templateID = params["template"]?.stringValue
            let stylePresetID = params["style"]?.stringValue
            let autoFill = params["autoFill"]?.boolValue ?? false
            if aspectID != nil || templateID != nil || stylePresetID != nil || autoFill {
                appState.debugUIControl.sendCollageCommand(
                    aspectID: aspectID,
                    templateID: templateID,
                    stylePresetID: stylePresetID,
                    autoFill: autoFill
                )
            }
            if let x = params["x"]?.doubleValue, let y = params["y"]?.doubleValue {
                appDelegate.debugMovePanel(named: "collage", origin: NSPoint(x: x, y: y))
            }

        case "dropdown":
            let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
            let screenRect = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
            let x = params["x"]?.doubleValue.map { CGFloat($0) } ?? (screenRect.maxX - 380)
            let y = params["y"]?.doubleValue.map { CGFloat($0) } ?? (screenRect.maxY - 60)
            appDelegate.debugShowDropdown(at: NSPoint(x: x, y: y), autoHide: autoHide)
            if let tab = params["tab"]?.stringValue {
                appState.debugUIControl.selectDropdownTab(tab)
            }

        default:
            return .failure(id: id, code: ControlRPCError.invalidParams, message: "Unknown panel '\(panelName)'.")
        }

        return .success(id: id, result: .object(["ok": .bool(true)]))
    }

    private func createPin(id: ControlJSONValue?, params: [String: ControlJSONValue]) -> ControlRPCResponse {
        let screen = captureEngine.resolveScreen(params["screen"]?.stringValue ?? "retina")
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let centerX = params["x"]?.doubleValue.map { CGFloat($0) } ?? visible.midX
        let centerY = params["y"]?.doubleValue.map { CGFloat($0) } ?? visible.midY
        let center = NSPoint(x: centerX, y: centerY)

        if let imagePath = params["imagePath"]?.stringValue {
            // 只贴数据目录里的图片：调试版也有录屏等系统授权，不能借它读出任意位置的文件再截下来。
            guard DebugDataDirectory.contains(imagePath) else {
                return .failure(id: id, code: ControlRPCError.forbidden, message: "'imagePath' must be inside the debug data directory.")
            }
            guard let image = NSImage(contentsOfFile: imagePath) else {
                return .failure(id: id, code: ControlRPCError.invalidParams, message: "Unable to load image at 'imagePath'.")
            }
            let w = params["width"]?.doubleValue.map { CGFloat($0) } ?? min(480, image.size.width)
            let h = params["height"]?.doubleValue.map { CGFloat($0) } ?? (w * (image.size.height / max(1, image.size.width)))
            let ok = ScreenshotPinBoard.shared.pin(
                image: image,
                displaySize: NSSize(width: w, height: h),
                anchorCenter: center,
                preferredScreen: screen
            )
            return .success(id: id, result: .object(["ok": .bool(ok)]))
        }

        if let recordIndex = params["recordIndex"]?.intValue,
           recordIndex >= 0, recordIndex < appState.records.count {
            let record = appState.records[recordIndex]
            let ok = HistoryPinSupport.pin(record, anchorCenter: center, preferredScreen: screen)
            return .success(id: id, result: .object(["ok": .bool(ok)]))
        }

        if let text = params["text"]?.stringValue, !text.isEmpty {
            let record = ClipboardRecord(
                kind: .text,
                preview: text,
                text: text,
                contentHash: UUID().uuidString,
                createdAt: Date()
            )
            let ok = HistoryPinSupport.pin(record, anchorCenter: center, preferredScreen: screen)
            return .success(id: id, result: .object(["ok": .bool(ok)]))
        }

        return .failure(id: id, code: ControlRPCError.invalidParams, message: "Provide 'imagePath', 'recordIndex', or 'text'.")
    }

    private func startScreenshotDemo(id: ControlJSONValue?, params: [String: ControlJSONValue]) async -> ControlRPCResponse {
        guard !appDelegate.debugIsRealCaptureSessionActive else {
            return .failure(id: id, code: ControlRPCError.forbidden, message: "A real screenshot or recording session is active.")
        }
        let screen = captureEngine.resolveScreen(params["screen"]?.stringValue ?? "retina")
        let mode = params["mode"]?.stringValue ?? "annotate"
        let ok = await appDelegate.debugStartScreenshotDemo(on: screen, mode: mode)
        return .success(id: id, result: .object(["ok": .bool(ok), "mode": .string(mode)]))
    }

    private func captureSelf(id: ControlJSONValue?, params: [String: ControlJSONValue]) async -> ControlRPCResponse {
        guard let outPath = params["out"]?.stringValue, !outPath.isEmpty else {
            return .failure(id: id, code: ControlRPCError.invalidParams, message: "Missing 'out' path.")
        }
        // 真实截图进行中时遮罩窗口里是整屏画面，不允许借自截图拿到。
        guard !appDelegate.debugIsRealCaptureSessionActive else {
            return .failure(id: id, code: ControlRPCError.forbidden, message: "A real screenshot or recording session is active.")
        }
        let screenKey = params["screen"]?.stringValue ?? "retina"
        let includeBackdrop = params["includeBackdrop"]?.boolValue ?? true
        let includeOwnedPopovers = params["includeOwnedPopovers"]?.boolValue ?? true
        let explicitWindowIDs = params["windowIDs"]?.arrayValue?.compactMap(\.intValue)
        let outputWidth = params["outputWidth"]?.intValue
        let outputHeight = params["outputHeight"]?.intValue

        var cropRect: NSRect?
        if let rectObj = params["cropRect"]?.objectValue,
           let x = rectObj["x"]?.doubleValue,
           let y = rectObj["y"]?.doubleValue,
           let w = rectObj["width"]?.doubleValue,
           let h = rectObj["height"]?.doubleValue {
            cropRect = NSRect(x: x, y: y, width: w, height: h)
        }

        do {
            let res = try await captureEngine.captureSelf(
                screenKey: screenKey,
                explicitWindowIDs: explicitWindowIDs,
                includeBackdrop: includeBackdrop,
                includeOwnedPopovers: includeOwnedPopovers,
                cropRect: cropRect,
                outputWidth: outputWidth,
                outputHeight: outputHeight,
                outPath: outPath
            )
            return .success(id: id, result: .object([
                "path": .string(res.path),
                "width": .int(Int64(res.width)),
                "height": .int(Int64(res.height)),
                "scale": .double(res.scale),
                "windowIDs": .array(res.windowIDs.map { .int(Int64($0)) })
            ]))
        } catch {
            return .failure(id: id, code: ControlRPCError.internalError, message: error.localizedDescription)
        }
    }

    private func searchClipboard(id: ControlJSONValue?, params: [String: ControlJSONValue]) async -> ControlRPCResponse {
        let queryText = params["query"]?.stringValue ?? ""
        let limit = max(1, min(50, params["limit"]?.intValue ?? 10))
        let favoritesOnly = params["favoritesOnly"]?.boolValue ?? false
        do {
            var items: [ControlJSONValue] = []
            var cursor: HistoryCursor? = nil
            var pagesFetched = 0
            let maxPages = 10
            while items.count < limit, pagesFetched < maxPages {
                let page = try await appState.historyPage(HistoryQuery(
                    query: queryText,
                    kind: .all,
                    favoritesOnly: favoritesOnly,
                    limit: limit,
                    cursor: cursor
                ))
                pagesFetched += 1
                for record in page.records {
                    guard let preview = SecretRedactor.searchResultPreview(
                        fullText: record.text ?? record.urlString ?? record.preview,
                        query: queryText,
                        sourceApplicationName: record.source.label
                    ) else {
                        continue
                    }
                    items.append(.object([
                        "id": .string(record.id.uuidString),
                        "kind": .string(record.kind.rawValue),
                        "preview": .string(preview.text),
                        "redacted": .bool(preview.didRedact),
                        "sourceApp": .string(record.sourceApplicationName ?? ""),
                        "sourceBundle": .string(record.sourceApplicationBundleIdentifier ?? ""),
                        "sourceDevice": .string(record.sourceDevice?.name ?? ""),
                        "isFavorite": .bool(record.isFavorite)
                    ]))
                    if items.count >= limit {
                        break
                    }
                }
                guard page.hasMore, let nextCursor = page.nextCursor, nextCursor != cursor else {
                    break
                }
                cursor = nextCursor
            }
            return .success(id: id, result: .object([
                "count": .int(Int64(items.count)),
                "items": .array(items)
            ]))
        } catch {
            return .failure(id: id, code: ControlRPCError.internalError, message: error.localizedDescription)
        }
    }

    private func rectValue(_ rect: NSRect) -> ControlJSONValue {
        .object([
            "x": .double(Double(rect.origin.x)),
            "y": .double(Double(rect.origin.y)),
            "width": .double(Double(rect.size.width)),
            "height": .double(Double(rect.size.height))
        ])
    }
}
#endif
