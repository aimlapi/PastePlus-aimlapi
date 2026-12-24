import AppKit
import Carbon
import PastePlusCore
import Foundation

@MainActor
final class HotKeyManager {
    private enum HotKeyID: UInt32 {
        case history = 1
        case todo = 2
        case collage = 3
        case screenshot = 4
        case ocrScreenshot = 5
        case pinClickThroughToggle = 6
        case translateScreenshot = 7
        case recordScreenshot = 8
        case pasteQueueNext = 9
        case pastePlainText = 10
        case openSettings = 11

        var diagnosticName: String {
            switch self {
            case .history: "history"
            case .todo: "todo"
            case .collage: "collage"
            case .screenshot: "screenshot"
            case .ocrScreenshot: "ocrScreenshot"
            case .pinClickThroughToggle: "pinClickThroughToggle"
            case .translateScreenshot: "translateScreenshot"
            case .recordScreenshot: "recordScreenshot"
            case .pasteQueueNext: "pasteQueueNext"
            case .pastePlainText: "pastePlainText"
            case .openSettings: "openSettings"
            }
        }
    }

    /// 保存整份配置，注册失败时可一次恢复。
    private var assignments: HotKeyAssignmentSet
    private let onHistory: () -> Void
    private let onTodo: () -> Void
    private let onCollage: () -> Void
    private let onScreenshot: () -> Void
    private let onOCRScreenshot: () -> Void
    private let onTranslateScreenshot: () -> Void
    private let onRecordScreenshot: () -> Void
    private let onQuickAction: (QuickActionBinding) -> Void
    private let onScreenshotPreset: (ScreenshotQuickPreset) -> Void
    private let onPinClickThroughToggle: () -> Void
    private let onPasteQueueNext: () -> Void
    private let onPastePlainText: () -> Void
    private let onOpenSettings: () -> Void
    /// Carbon 动态 ID 对应规则，避免逐个增加固定枚举。
    private var quickActionIDs: [UInt32: UUID] = [:]
    /// Carbon 动态 ID 对应截图预设。
    private var screenshotPresetIDs: [UInt32: UUID] = [:]
    /// 每批使用新 ID，已排队的旧事件不会误触发删除后移位的规则。
    private var nextQuickActionID: UInt32 = 100
    private final class WeakMenuBox {
        weak var menu: NSMenu?
        init(_ menu: NSMenu) { self.menu = menu }
    }

    private struct UncheckedMenuTransfer: @unchecked Sendable {
        let menu: NSMenu?
        init(_ object: Any?) { self.menu = object as? NSMenu }
    }

    private nonisolated static let hotKeyEventComparator: EventComparatorUPP = { event, _ in
        guard let event else { return DarwinBoolean(false) }
        let matches = GetEventClass(event) == OSType(kEventClassKeyboard)
            && GetEventKind(event) == UInt32(kEventHotKeyPressed)
        return DarwinBoolean(matches)
    }

    /// 录制结束后重新注册失败时，通知设置界面。
    var onRegistrationFailure: ((String) -> Void)?
    private var eventHandler: EventHandlerRef?
    private var registeredHotKeys: [EventHotKeyRef] = []
    private var activeTrackingMenus: [WeakMenuBox] = []
    private var menuTrackingObservers: [NSObjectProtocol] = []
    private var menuHotKeyWatchdog: Timer?
    private var isSuspended = false

    init(
        assignments: HotKeyAssignmentSet,
        onHistory: @escaping () -> Void,
        onTodo: @escaping () -> Void,
        onCollage: @escaping () -> Void,
        onScreenshot: @escaping () -> Void,
        onOCRScreenshot: @escaping () -> Void,
        onTranslateScreenshot: @escaping () -> Void = {},
        onRecordScreenshot: @escaping () -> Void = {},
        onQuickAction: @escaping (QuickActionBinding) -> Void,
        onScreenshotPreset: @escaping (ScreenshotQuickPreset) -> Void = { _ in },
        onPinClickThroughToggle: @escaping () -> Void = {},
        onPasteQueueNext: @escaping () -> Void = {},
        onPastePlainText: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.assignments = assignments
        self.onHistory = onHistory
        self.onTodo = onTodo
        self.onCollage = onCollage
        self.onScreenshot = onScreenshot
        self.onOCRScreenshot = onOCRScreenshot
        self.onTranslateScreenshot = onTranslateScreenshot
        self.onRecordScreenshot = onRecordScreenshot
        self.onQuickAction = onQuickAction
        self.onScreenshotPreset = onScreenshotPreset
        self.onPinClickThroughToggle = onPinClickThroughToggle
        self.onPasteQueueNext = onPasteQueueNext
        self.onPastePlainText = onPastePlainText
        self.onOpenSettings = onOpenSettings
    }

    @discardableResult
    func start() -> Bool {
        installMenuTrackingObserversIfNeeded()
        guard installHandlerIfNeeded() else { return false }
        let registrations = registerAvailable()
        registeredHotKeys = registrations.refs
        DiagnosticLogger.info(.hotkey, "start registered=\(registrations.refs.count) failed=\(registrations.failed)")
        return true
    }

    /// 全部注册成功后采用新配置，失败则重新注册旧配置。
    @discardableResult
    func update(_ assignments: HotKeyAssignmentSet) -> Bool {
        let globalKeys = [assignments.history, assignments.todo, assignments.collage,
                          assignments.screenshot, assignments.ocrScreenshot,
                          assignments.translateScreenshot, assignments.recordScreenshot,
                          assignments.pinClickThroughToggle, assignments.pasteQueueNext,
                          assignments.pastePlainText, assignments.openSettings]
            + assignments.quickActions.map(\.hotKey)
            + assignments.screenshotQuickPresets.map(\.assignedHotKey)
        guard HotKeyConflictPolicy.areDistinct(globalKeys),
              assignments.quickActions.allSatisfy({ (1...5).contains($0.position) }),
              Set(assignments.quickActions.map(\.id)).count == assignments.quickActions.count,
              Set(assignments.screenshotQuickPresets.map(\.id)).count == assignments.screenshotQuickPresets.count else { return false }
        let previous = self.assignments
        self.assignments = assignments
        unregisterAll()
        let registrations = registerAvailable()
        guard !registrations.failed else {
            for ref in registrations.refs { UnregisterEventHotKey(ref) }
            self.assignments = previous
            quickActionIDs.removeAll()
            screenshotPresetIDs.removeAll()
            if !isSuspended { registeredHotKeys = registerAvailable().refs }
            DiagnosticLogger.error(.hotkey, "update rolled back after register failure")
            return false
        }
        // 录制期间也先验证占用，验证后立即注销，避免保存无法注册的组合。
        if isSuspended {
            for ref in registrations.refs { UnregisterEventHotKey(ref) }
            quickActionIDs.removeAll()
            screenshotPresetIDs.removeAll()
            return true
        }
        registeredHotKeys = registrations.refs
        DiagnosticLogger.info(.hotkey, "update applied registered=\(registeredHotKeys.count)")
        return true
    }

    /// Carbon swallows registered combos, so recording must unregister first.
    func setSuspended(_ suspended: Bool) {
        guard isSuspended != suspended else { return }
        isSuspended = suspended
        if suspended {
            unregisterAll()
            DiagnosticLogger.info(.hotkey, "suspended for shortcut recording")
            return
        }
        registeredHotKeys = registerAvailable().refs
        DiagnosticLogger.info(.hotkey, "resumed after shortcut recording registered=\(registeredHotKeys.count)")
    }

    private func installHandlerIfNeeded() -> Bool {
        guard eventHandler == nil else {
            return true
        }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let event, let userData else {
                return noErr
            }
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            // 应用事件目标的回调在主线程上同步触发，模态弹窗期间也一样。
            if Thread.isMainThread {
                MainActor.assumeIsolated { manager.endModalSessionIfNeeded(forHotKey: id) }
            }
            Task { @MainActor in
                manager.handleHotKey(id: id)
            }
            return noErr
        }, 1, &eventType, selfPointer, &eventHandler)
        if status != noErr {
            DiagnosticLogger.error(.hotkey, "handler install status=\(status)")
        } else {
            DiagnosticLogger.info(.hotkey, "handler install status=\(status)")
        }
        return status == noErr
    }

    /// 应用自己的模态弹窗（清空历史确认、存储/选择文件面板）或右键菜单运行时，主队列默认模式不会被处理：
    /// Carbon 回调或原生菜单循环期间派发到主队列的动作要等菜单/弹窗关掉才执行，看起来就是快捷键失效，
    /// 关掉后又一次性补发。按下全局快捷键说明用户要去做别的事，所以先结束当前菜单追踪或模态弹窗，
    /// 让排队的动作立即执行。更新相关的提示已改成不阻塞的 `NonModalAlert`，不会走到这里。
    private func endModalSessionIfNeeded(forHotKey id: UInt32) {
        guard !ShortcutRecordingState.shared.suppressesGlobalActions,
              HotKeyID(rawValue: id) != nil || quickActionIDs[id] != nil || screenshotPresetIDs[id] != nil else { return }
        let name = HotKeyID(rawValue: id)?.diagnosticName ?? (screenshotPresetIDs[id] != nil ? "screenshotPreset-\(id)" : "quickAction-\(id)")
        cancelActiveTrackingMenus(reason: "hotkey=\(name)")
        if let modalWindow = NSApp.modalWindow {
            DiagnosticLogger.info(.hotkey, "abort modal for id=\(name) window=\(type(of: modalWindow))")
            NSApp.abortModal()
        }
    }

    private func installMenuTrackingObserversIfNeeded() {
        guard menuTrackingObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let beginObserver = center.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard Thread.isMainThread else { return }
            let transfer = UncheckedMenuTransfer(notification.object)
            MainActor.assumeIsolated {
                guard let self, let menu = transfer.menu else { return }
                self.noteMenuDidBeginTracking(menu)
            }
        }
        let endObserver = center.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard Thread.isMainThread else { return }
            let transfer = UncheckedMenuTransfer(notification.object)
            MainActor.assumeIsolated {
                guard let self, let menu = transfer.menu else { return }
                self.noteMenuDidEndTracking(menu)
            }
        }
        menuTrackingObservers = [beginObserver, endObserver]
    }

    private func noteMenuDidBeginTracking(_ menu: NSMenu) {
        activeTrackingMenus.removeAll { $0.menu == nil || $0.menu === menu }
        activeTrackingMenus.append(WeakMenuBox(menu))
        startMenuHotKeyWatchdogIfNeeded()
    }

    private func noteMenuDidEndTracking(_ menu: NSMenu) {
        activeTrackingMenus.removeAll { $0.menu == nil || $0.menu === menu }
        if activeTrackingMenus.isEmpty {
            stopMenuHotKeyWatchdog()
        }
    }

    private func startMenuHotKeyWatchdogIfNeeded() {
        guard menuHotKeyWatchdog == nil else { return }
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                self?.pollPendingHotKeyWhileTrackingMenu()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        menuHotKeyWatchdog = timer
    }

    private func stopMenuHotKeyWatchdog() {
        menuHotKeyWatchdog?.invalidate()
        menuHotKeyWatchdog = nil
    }

    private func pollPendingHotKeyWhileTrackingMenu() {
        activeTrackingMenus.removeAll { $0.menu == nil }
        guard !activeTrackingMenus.isEmpty else {
            stopMenuHotKeyWatchdog()
            return
        }
        guard !ShortcutRecordingState.shared.suppressesGlobalActions else { return }
        if hasPendingHotKeyEvent() {
            cancelActiveTrackingMenus(reason: "queued-hotkey")
        }
    }

    private func hasPendingHotKeyEvent() -> Bool {
        if FindSpecificEventInQueue(GetMainEventQueue(), Self.hotKeyEventComparator, nil) != nil {
            return true
        }
        if let systemEvent = NSApp.nextEvent(
            matching: .systemDefined,
            until: .distantPast,
            inMode: .eventTracking,
            dequeue: false
        ), systemEvent.subtype.rawValue == 6 {
            return true
        }
        return false
    }

    private func cancelActiveTrackingMenus(reason: String) {
        let menus = activeTrackingMenus.compactMap(\.menu)
        activeTrackingMenus.removeAll()
        stopMenuHotKeyWatchdog()
        guard !menus.isEmpty else { return }
        DiagnosticLogger.info(.hotkey, "cancel menu tracking reason=\(reason) count=\(menus.count)")
        for menu in menus {
            menu.cancelTrackingWithoutAnimation()
        }
    }

    private func handleHotKey(id: UInt32) {
        let name = HotKeyID(rawValue: id)?.diagnosticName ?? (screenshotPresetIDs[id] != nil ? "screenshotPreset-\(id)" : "quickAction-\(id)")
        let suppressed = ShortcutRecordingState.shared.suppressesGlobalActions
        DiagnosticLogger.info(.hotkey, "pressed id=\(name) suppressed=\(suppressed)")
        guard !suppressed else { return }
        switch HotKeyID(rawValue: id) {
        case .history:
            onHistory()
        case .todo:
            onTodo()
        case .collage:
            onCollage()
        case .screenshot:
            onScreenshot()
        case .ocrScreenshot:
            onOCRScreenshot()
        case .translateScreenshot:
            onTranslateScreenshot()
        case .recordScreenshot:
            onRecordScreenshot()
        case .pinClickThroughToggle:
            onPinClickThroughToggle()
        case .pasteQueueNext:
            onPasteQueueNext()
        case .pastePlainText:
            onPastePlainText()
        case .openSettings:
            onOpenSettings()
        case nil:
            if let bindingID = quickActionIDs[id],
               let binding = assignments.quickActions.first(where: { $0.id == bindingID }) {
                onQuickAction(binding)
            } else if let presetID = screenshotPresetIDs[id],
                      let preset = assignments.screenshotQuickPresets.first(where: { $0.id == presetID }) {
                onScreenshotPreset(preset)
            }
        }
    }

    private struct RegistrationBatch {
        var refs: [EventHotKeyRef]
        var failed: Bool
    }

    /// 启动时独立注册每项；应用配置时由调用方整体回滚失败批次。
    private func registerAvailable() -> RegistrationBatch {
        quickActionIDs.removeAll()
        screenshotPresetIDs.removeAll()
        let primaries: [(HotKey, UInt32, String)] = [
            (assignments.history, HotKeyID.history.rawValue, L("历史", "History")),
            (assignments.todo, HotKeyID.todo.rawValue, L("待办", "Todos")),
            (assignments.collage, HotKeyID.collage.rawValue, L("拼图", "Collage")),
            (assignments.screenshot, HotKeyID.screenshot.rawValue, L("截图", "Screenshot")),
            (assignments.ocrScreenshot, HotKeyID.ocrScreenshot.rawValue, L("截图 OCR", "Screenshot OCR")),
            (assignments.translateScreenshot, HotKeyID.translateScreenshot.rawValue, L("截图翻译", "Screenshot Translate")),
            (assignments.recordScreenshot, HotKeyID.recordScreenshot.rawValue, L("区域录屏", "Screenshot Record")),
            (assignments.pinClickThroughToggle, HotKeyID.pinClickThroughToggle.rawValue, L("切换贴图穿透", "Toggle Pin Click-Through")),
            (assignments.pasteQueueNext, HotKeyID.pasteQueueNext.rawValue, L("顺序粘贴下一条", "Paste Next in Queue")),
            (assignments.pastePlainText, HotKeyID.pastePlainText.rawValue, L("粘贴为纯文本", "Paste as Plain Text")),
            (assignments.openSettings, HotKeyID.openSettings.rawValue, L("打开设置", "Open Settings"))
        ]
        let quickActions = assignments.quickActions.map { binding in
            let id = nextQuickActionID
            nextQuickActionID += 1
            quickActionIDs[id] = binding.id
            return (binding.hotKey, id, binding.title)
        }
        let screenshotPresets = assignments.screenshotQuickPresets.map { preset in
            let id = nextQuickActionID
            nextQuickActionID += 1
            screenshotPresetIDs[id] = preset.id
            return (preset.assignedHotKey, id, preset.displayTitle)
        }
        var refs: [EventHotKeyRef] = []
        var failures: [String] = []
        for (hotKey, id, title) in primaries + quickActions + screenshotPresets where hotKey.isAssigned {
            if let ref = register(hotKey: hotKey, id: id, name: title) {
                refs.append(ref)
            } else {
                failures.append(title)
            }
        }
        if !failures.isEmpty {
            let joined = failures.joined(separator: L("、", ", "))
            onRegistrationFailure?(L("\(joined)快捷键注册失败，可能被其他应用占用，请更换组合。", "Failed to register shortcut for \(joined); it may be in use by another app. Try another combination."))
        }
        return RegistrationBatch(refs: refs, failed: !failures.isEmpty)
    }

    private func register(hotKey: HotKey, id: UInt32, name: String) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let signature = OSType(UInt32(ascii: "CTDM"))
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        let status = RegisterEventHotKey(
            hotKey.keyCode,
            carbonModifiers(from: hotKey.modifierFlags),
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        if status == noErr {
            DiagnosticLogger.info(.hotkey, "register id=\(name) combo=\(hotKey.diagnosticToken) status=\(status)")
            return ref
        }
        DiagnosticLogger.error(.hotkey, "register id=\(name) combo=\(hotKey.diagnosticToken) status=\(status)")
        return nil
    }

    private func unregisterAll() {
        for hotKey in registeredHotKeys {
            UnregisterEventHotKey(hotKey)
        }
        registeredHotKeys.removeAll()
        quickActionIDs.removeAll()
        screenshotPresetIDs.removeAll()
    }

    private func carbonModifiers(from flags: UInt32) -> UInt32 {
        let modifiers = NSEvent.ModifierFlags(rawValue: UInt(flags))
        var carbon: UInt32 = 0
        if modifiers.contains(.command) { carbon |= UInt32(cmdKey) }
        if modifiers.contains(.option) { carbon |= UInt32(optionKey) }
        if modifiers.contains(.control) { carbon |= UInt32(controlKey) }
        if modifiers.contains(.shift) { carbon |= UInt32(shiftKey) }
        return carbon
    }
}

private extension UInt32 {
    init(ascii string: String) {
        self = string.utf8.reduce(0) { ($0 << 8) + UInt32($1) }
    }
}
