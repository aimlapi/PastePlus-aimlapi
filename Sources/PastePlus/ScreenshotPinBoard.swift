import AppKit
import ImageIO
import PastePlusCore
import SwiftUI
import UniformTypeIdentifiers

struct PinEditablePayload: @unchecked Sendable {
    let baseCGImage: CGImage
    let selectionWidthPoints: Double
    var annotations: [ScreenshotAnnotation]
    var style: ScreenshotStyle
}

/// Keeps multiple screenshot pins floating above other windows (including fullscreen apps).
@MainActor
final class ScreenshotPinBoard: ObservableObject {
    static let shared = ScreenshotPinBoard()

    @Published private(set) var hasClickThroughPins = false
    @Published private(set) var hasRecentlyClosedPins = false

    var onEditPinRequested: ((UUID, PinEditablePayload, NSRect, NSScreen?) -> Void)?
    var onPinBoardStateChanged: (() -> Void)?

    private weak var appState: AppState?
    private var pins: [PinnedScreenshotWindow] = []
    /// 屏幕上是否还有贴图；自动更新重启会丢掉它们。
    var hasPins: Bool { !pins.isEmpty }
    #if PASTEPLUS_DEBUG_TOOLS
    var windowNumbers: [Int] { pins.compactMap { $0.isVisible ? $0.windowNumber : nil } }
    var windowFrames: [(windowNumber: Int, frame: NSRect, level: Int)] {
        pins.compactMap { pin in
            guard pin.isVisible else { return nil }
            return (pin.windowNumber, pin.frame, pin.level.rawValue)
        }
    }
    #endif
    private var pinCosts: [ObjectIdentifier: Int64] = [:]
    private var totalImageCost: Int64 = 0
    private var localKeyMonitor: Any?
    private var localGestureMonitor: Any?
    private var clickThroughModifierLocalMonitor: Any?
    private var clickThroughModifierGlobalMonitor: Any?
    private var isRestoringLaunchPins = false
    private var modalSuspensionDepth = 0
    private var newCollectionController: PinNewCollectionWindowController?
    private let maximumPinCount = 12
    private let maximumImageCost: Int64 = 256 * 1024 * 1024
    private let baseLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 20
    )

    private init() {}

    func configure(appState: AppState) {
        self.appState = appState
        InstalledAgentMenuCache.shared.refreshIfNeeded(custom: appState.settings.customAgentDescriptors)
    }

    /// Pre-flight capacity check so screenshot pinning does not insert a history item when the board is full.
    func canPin(
        image: NSImage,
        displaySize: NSSize,
        anchorCenter: NSPoint,
        preferredScreen: NSScreen?
    ) -> Bool {
        guard pins.count < maximumPinCount else { return false }
        let cost = estimatedDisplayCost(
            image: image,
            displaySize: displaySize,
            anchorCenter: anchorCenter,
            preferredScreen: preferredScreen
        )
        return totalImageCost + cost <= maximumImageCost
    }

    /// - Parameter displaySize: window size in **screen points** (matches capture selection).
    @discardableResult
    func pin(
        image: NSImage,
        displaySize: NSSize,
        anchorCenter: NSPoint,
        preferredScreen: NSScreen?,
        recordID: UUID? = nil,
        isImageContent: Bool = true,
        fallbackPNGData: Data? = nil,
        pinID: UUID = UUID(),
        opacity: CGFloat = 1.0,
        zoom: CGFloat = 1.0,
        editablePayload: PinEditablePayload? = nil,
        persistToStore: Bool = true
    ) -> Bool {
        let prepared = prepareDisplayImage(
            image: image,
            displaySize: displaySize,
            anchorCenter: anchorCenter,
            preferredScreen: preferredScreen
        )
        guard pins.count < maximumPinCount,
              totalImageCost + prepared.cost <= maximumImageCost else {
            return false
        }
        // Point size = window size; bitmap keeps native pixels for sharpness.
        let imageForWindow = Self.independentDisplayImage(prepared.displayImage, source: image, size: prepared.size)

        let clampedZoom = CGFloat(PersistedPinRecord.clampedZoom(Double(zoom)))
        let zoomedOuterWidth = prepared.size.width * clampedZoom + 20
        let zoomedOuterHeight = prepared.size.height * clampedZoom + 20
        var origin = NSPoint(
            x: anchorCenter.x - prepared.size.width / 2,
            y: anchorCenter.y - prepared.size.height / 2
        )
        if let screen = prepared.screen {
            origin = clampOrigin(origin, size: prepared.size, to: screen.visibleFrame)
        }
        let clampedRect = ScreenshotMultiDisplayGeometry.clampPinOrigin(
            originX: Double(origin.x),
            originY: Double(origin.y),
            width: Double(zoomedOuterWidth),
            height: Double(zoomedOuterHeight),
            visibleFrames: Self.currentVisibleFrames()
        )
        origin = NSPoint(x: clampedRect.x, y: clampedRect.y)

        // Only keep raw PNG fallback in RAM when not backed by a persisted history record.
        let unlinkedFallback = recordID == nil ? fallbackPNGData : nil
        let initialLevel: NSWindow.Level = modalSuspensionDepth > 0
            ? .normal
            : NSWindow.Level(rawValue: baseLevel.rawValue + pins.count)

        let pin = PinnedScreenshotWindow(
            pinID: pinID,
            image: imageForWindow,
            contentSize: prepared.size,
            origin: origin,
            level: initialLevel,
            appState: appState,
            recordID: recordID,
            isImageContent: isImageContent,
            fallbackPNGData: unlinkedFallback,
            initialOpacity: CGFloat(PersistedPinRecord.clampedOpacity(Double(opacity))),
            initialZoom: clampedZoom,
            editablePayload: editablePayload
        )
        pin.onActivated = { [weak self, weak pin] in
            guard let self, let pin else { return }
            self.bringToFront(pin)
        }
        pin.onClose = { [weak self, weak pin] permanent in
            guard let self, let pin else { return }
            self.remove(pin, permanent: permanent)
        }
        pin.onBeginModal = { [weak self] in
            self?.beginModalPresentation()
        }
        pin.onEndModal = { [weak self] in
            self?.endModalPresentation()
        }
        pin.onPresentNewCollection = { [weak self, weak pin] targetRecordID, defaultName in
            guard let self, let pin else { return }
            self.presentNewCollection(for: targetRecordID, defaultName: defaultName, from: pin)
        }
        pin.onClickThroughChanged = { [weak self] in
            self?.refreshClickThroughState()
        }
        pin.onEditRequested = { [weak self, weak pin] payload in
            guard let self, let pin else { return }
            self.onEditPinRequested?(pin.pinID, payload, pin.imageScreenFrame, pin.screen)
        }
        pin.onReopenClosedRequested = { [weak self] in
            self?.reopenMostRecentClosedPin()
        }
        pin.onPersistenceChanged = { [weak self, weak pin] in
            guard let self, let pin else { return }
            self.persistUpdatedOpenPin(pin)
        }
        pins.append(pin)
        pinCosts[ObjectIdentifier(pin)] = prepared.cost
        totalImageCost += prepared.cost
        installKeyMonitorIfNeeded()
        pin.show()
        bringToFront(pin)
        if persistToStore, let record = pin.makePersistedRecord() {
            PinPersistenceStore.shared.upsertOpenPin(
                record: record,
                baseImage: editablePayload?.baseCGImage
            )
        }
        refreshClickThroughState()
        return true
    }

    func removeAll() {
        newCollectionController?.dismiss()
        newCollectionController = nil
        for pin in pins {
            pin.prepareForClose()
            pin.close()
        }
        pins.removeAll()
        pinCosts.removeAll()
        totalImageCost = 0
        modalSuspensionDepth = 0
        removeKeyMonitorIfNeeded()
        refreshClickThroughState()
    }

    func disableAllClickThrough() {
        var changed = false
        for pin in pins where pin.isClickThrough {
            pin.setClickThrough(false, showFeedback: true)
            changed = true
        }
        if changed {
            refreshClickThroughState()
        }
    }

    func toggleAllClickThrough() {
        guard !pins.isEmpty else { return }
        if hasClickThroughPins {
            disableAllClickThrough()
        } else {
            for pin in pins {
                pin.setClickThrough(true, showFeedback: true)
            }
            refreshClickThroughState()
        }
    }

    func setPinHiddenForEdit(_ pinID: UUID, hidden: Bool) {
        guard let pin = pins.first(where: { $0.pinID == pinID }) else { return }
        if hidden {
            pin.orderOut(nil)
        } else {
            pin.orderFrontRegardless()
        }
    }

    func updateEditedPin(
        id: UUID,
        image: NSImage,
        payload: PinEditablePayload,
        fallbackPNGData: Data?
    ) {
        guard let pin = pins.first(where: { $0.pinID == id }) else { return }
        let previousCost = pinCosts[ObjectIdentifier(pin)] ?? 0
        let prepared = prepareDisplayImage(
            image: image,
            displaySize: pin.baseContentSize,
            anchorCenter: NSPoint(x: pin.frame.midX, y: pin.frame.midY),
            preferredScreen: pin.screen
        )
        let imageForWindow = Self.independentDisplayImage(
            prepared.displayImage,
            source: image,
            size: pin.baseContentSize
        )
        pin.applyEditedContent(
            image: imageForWindow,
            payload: payload,
            fallbackPNGData: fallbackPNGData
        )
        pinCosts[ObjectIdentifier(pin)] = prepared.cost
        totalImageCost = max(0, totalImageCost - previousCost + prepared.cost)
        pin.orderFrontRegardless()
        pin.makeKey()
        bringToFront(pin)
        pin.showHUD(L("已更新标注", "Annotations updated"))
        if let record = pin.makePersistedRecord() {
            PinPersistenceStore.shared.upsertOpenPin(record: record, baseImage: nil)
        }
    }

    func restorePersistedPinsOnLaunch() {
        guard !isRestoringLaunchPins else { return }
        isRestoringLaunchPins = true
        Task { @MainActor [weak self] in
            defer { self?.isRestoringLaunchPins = false }
            let result = await PinPersistenceStore.shared.loadOpenPinsForRestore()
            guard let self else { return }
            self.setHasRecentlyClosedPins(result.hasRecentlyClosed)
            guard self.appState?.settings.restorePinsOnLaunch ?? true else { return }

            let visibleFrames = Self.currentVisibleFrames()
            for loaded in result.openPins {
                guard !self.pins.contains(where: { $0.pinID == loaded.record.id }) else { continue }
                // Always restore click-through = false on startup so pins never wake up permanently unclickable.
                let didPin = await self.restorePin(
                    loaded,
                    visibleFrames: visibleFrames,
                    persistToStore: false
                )
                if !didPin {
                    break
                }
            }
        }
    }

    func refreshRecentlyClosedState() {
        Task { @MainActor [weak self] in
            let hasClosed = await PinPersistenceStore.shared.peekHasRecentlyClosed()
            self?.setHasRecentlyClosedPins(hasClosed)
        }
    }

    func reopenMostRecentClosedPin() {
        Task { @MainActor [weak self] in
            let popped = await PinPersistenceStore.shared.popMostRecentClosed()
            guard let self else { return }
            self.setHasRecentlyClosedPins(popped.hasMoreClosed)
            guard let loaded = popped.loaded else { return }
            _ = await self.restorePin(
                loaded,
                visibleFrames: Self.currentVisibleFrames(),
                persistToStore: true
            )
        }
    }

    private func restorePin(
        _ loaded: PinPersistenceStore.LoadedPin,
        visibleFrames: [ScreenshotRect],
        persistToStore: Bool
    ) async -> Bool {
        let rec = loaded.record
        let baseImage = loaded.baseImage
        let selectionRect = ScreenshotRect(
            x: 0,
            y: 0,
            width: rec.selectionWidthPoints,
            height: rec.selectionWidthPoints * Double(baseImage.height) / Double(max(1, baseImage.width))
        )
        var pinStyle = rec.style
        pinStyle.contentPadding = 0
        pinStyle.shadowEnabled = false
        pinStyle.backdropPreset = .none
        pinStyle.windowChrome = .none
        pinStyle.cardBorderEnabled = false
        pinStyle.backdropAspectRatio = .adaptive
        let renderStyle = pinStyle
        let annotations = rec.annotations
        let pngData = await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                ScreenshotRenderer.renderCropped(
                    cropped: baseImage,
                    selection: selectionRect,
                    annotations: annotations,
                    style: renderStyle,
                    format: .png
                )
            }
        }.value
        guard let pngData, let displayImage = NSImage(data: pngData) else { return false }
        let clampedOrigin = ScreenshotMultiDisplayGeometry.clampPinOrigin(
            originX: rec.frameOriginX,
            originY: rec.frameOriginY,
            width: rec.displayWidth,
            height: rec.displayHeight,
            visibleFrames: visibleFrames
        )
        let size = NSSize(width: rec.displayWidth, height: rec.displayHeight)
        let anchor = NSPoint(
            x: clampedOrigin.x + size.width / 2,
            y: clampedOrigin.y + size.height / 2
        )
        let preferredScreen = NSScreen.screens.first { $0.frame.contains(anchor) }
        let payload = PinEditablePayload(
            baseCGImage: baseImage,
            selectionWidthPoints: rec.selectionWidthPoints,
            annotations: rec.annotations,
            style: pinStyle
        )
        return pin(
            image: displayImage,
            displaySize: size,
            anchorCenter: anchor,
            preferredScreen: preferredScreen,
            recordID: rec.recordID,
            isImageContent: true,
            fallbackPNGData: rec.recordID == nil ? pngData : nil,
            pinID: rec.id,
            opacity: CGFloat(rec.opacity),
            zoom: CGFloat(rec.zoom),
            editablePayload: payload,
            persistToStore: persistToStore
        )
    }

    private static func currentVisibleFrames() -> [ScreenshotRect] {
        NSScreen.screens.map {
            ScreenshotRect(
                x: Double($0.visibleFrame.minX),
                y: Double($0.visibleFrame.minY),
                width: Double($0.visibleFrame.width),
                height: Double($0.visibleFrame.height)
            )
        }
    }

    private static func independentDisplayImage(
        _ displayImage: NSImage,
        source: NSImage,
        size: NSSize
    ) -> NSImage {
        if displayImage !== source {
            displayImage.size = size
            return displayImage
        }
        if let cgImage = displayImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return NSImage(cgImage: cgImage, size: size)
        }
        let copy = (displayImage.copy() as? NSImage) ?? displayImage
        copy.size = size
        return copy
    }

    private func estimatedDisplayCost(
        image: NSImage,
        displaySize: NSSize,
        anchorCenter: NSPoint,
        preferredScreen: NSScreen?
    ) -> Int64 {
        let size = NSSize(
            width: max(40, displaySize.width),
            height: max(40, displaySize.height)
        )
        let screen = preferredScreen
            ?? NSScreen.screens.first(where: { $0.frame.contains(anchorCenter) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let targetPixels = max(32, Int((max(size.width, size.height) * (screen?.backingScaleFactor ?? 2)).rounded()))
        let rawPixels: (width: Int, height: Int)
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            rawPixels = (max(1, cgImage.width), max(1, cgImage.height))
        } else if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
            rawPixels = (max(1, rep.pixelsWide), max(1, rep.pixelsHigh))
        } else {
            rawPixels = (max(1, Int(image.size.width)), max(1, Int(image.size.height)))
        }
        guard rawPixels.width > targetPixels || rawPixels.height > targetPixels else {
            return Int64(rawPixels.width) * Int64(rawPixels.height) * 4
        }
        let scale = min(
            Double(targetPixels) / Double(rawPixels.width),
            Double(targetPixels) / Double(rawPixels.height)
        )
        let w = max(1, Int((Double(rawPixels.width) * scale).rounded()))
        let h = max(1, Int((Double(rawPixels.height) * scale).rounded()))
        return Int64(w) * Int64(h) * 4
    }

    private func prepareDisplayImage(
        image: NSImage,
        displaySize: NSSize,
        anchorCenter: NSPoint,
        preferredScreen: NSScreen?
    ) -> (displayImage: NSImage, size: NSSize, cost: Int64, screen: NSScreen?) {
        let size = NSSize(
            width: max(40, displaySize.width),
            height: max(40, displaySize.height)
        )
        let screen = preferredScreen
            ?? NSScreen.screens.first(where: { $0.frame.contains(anchorCenter) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let targetPixels = Int((max(size.width, size.height) * (screen?.backingScaleFactor ?? 2)).rounded())
        let displayImage = ImagePreviewCache.downsample(image, maxPixelSize: targetPixels) ?? image
        let cost = imageCost(displayImage)
        return (displayImage, size, cost, screen)
    }

    private func beginModalPresentation() {
        modalSuspensionDepth += 1
        if modalSuspensionDepth == 1 {
            for pin in pins {
                pin.level = .normal
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func endModalPresentation() {
        guard modalSuspensionDepth > 0 else { return }
        modalSuspensionDepth -= 1
        guard modalSuspensionDepth == 0 else { return }
        restorePinWindowLevels(bringToFront: true)
    }

    private func restorePinWindowLevels(bringToFront: Bool) {
        for (i, item) in pins.enumerated() {
            item.level = NSWindow.Level(rawValue: baseLevel.rawValue + i)
            if bringToFront {
                item.orderFrontRegardless()
            }
        }
    }

    private func presentNewCollection(
        for recordID: UUID,
        defaultName: String,
        from pin: PinnedScreenshotWindow
    ) {
        guard let appState else { return }
        newCollectionController?.dismiss()
        beginModalPresentation()

        let controller = PinNewCollectionWindowController(
            appState: appState,
            recordID: recordID,
            defaultName: defaultName,
            anchorFrame: pin.frame,
            preferredScreen: pin.screen,
            onResult: { [weak pin] message in
                pin?.showHUD(message)
            },
            onFinished: { [weak self] in
                self?.newCollectionController = nil
                self?.endModalPresentation()
            }
        )
        newCollectionController = controller
        controller.show()
    }

    private func bringToFront(_ pin: PinnedScreenshotWindow) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.remove(at: index)
        pins.append(pin)
        if modalSuspensionDepth == 0 {
            for (i, item) in pins.enumerated() {
                item.level = NSWindow.Level(rawValue: baseLevel.rawValue + i)
            }
            pin.orderFrontRegardless()
        }
    }

    private func remove(_ pin: PinnedScreenshotWindow, permanent: Bool = false) {
        pins.removeAll { $0 === pin }
        totalImageCost -= pinCosts.removeValue(forKey: ObjectIdentifier(pin)) ?? 0
        totalImageCost = max(0, totalImageCost)
        let hadEditablePersistence = pin.editablePayload != nil
        pin.prepareForClose()
        pin.close()
        if hadEditablePersistence {
            if permanent {
                PinPersistenceStore.shared.removePinCompletely(id: pin.pinID)
            } else {
                PinPersistenceStore.shared.closePin(id: pin.pinID)
                setHasRecentlyClosedPins(true)
            }
        }
        if modalSuspensionDepth == 0 {
            for (i, item) in pins.enumerated() {
                item.level = NSWindow.Level(rawValue: baseLevel.rawValue + i)
            }
        }
        if pins.isEmpty {
            removeKeyMonitorIfNeeded()
        }
        refreshClickThroughState()
    }

    private func persistUpdatedOpenPin(_ pin: PinnedScreenshotWindow) {
        guard let record = pin.makePersistedRecord() else { return }
        PinPersistenceStore.shared.updateOpenPinGeometryOrState(record)
    }

    private func setHasRecentlyClosedPins(_ value: Bool) {
        guard hasRecentlyClosedPins != value else { return }
        hasRecentlyClosedPins = value
        onPinBoardStateChanged?()
    }

    private func refreshClickThroughState() {
        let anyClickThrough = pins.contains(where: \.isClickThrough)
        let changed = hasClickThroughPins != anyClickThrough
        hasClickThroughPins = anyClickThrough
        if anyClickThrough {
            installClickThroughModifierMonitorIfNeeded()
            let unlocked = Self.isTemporaryUnlockModifierHeld(NSEvent.modifierFlags)
            for pin in pins {
                pin.setTemporaryClickThroughUnlock(unlocked)
            }
        } else {
            removeClickThroughModifierMonitorIfNeeded()
            for pin in pins {
                pin.setTemporaryClickThroughUnlock(false)
            }
        }
        if changed {
            onPinBoardStateChanged?()
        }
    }

    private static func isTemporaryUnlockModifierHeld(_ flags: NSEvent.ModifierFlags) -> Bool {
        let relevant = flags.intersection([.option, .command])
        return relevant == [.option, .command]
    }

    private func installClickThroughModifierMonitorIfNeeded() {
        guard clickThroughModifierLocalMonitor == nil else { return }
        clickThroughModifierLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleClickThroughFlagsChanged(event.modifierFlags)
            return event
        }
        clickThroughModifierGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleClickThroughFlagsChanged(event.modifierFlags)
            }
        }
    }

    private func removeClickThroughModifierMonitorIfNeeded() {
        if let local = clickThroughModifierLocalMonitor {
            NSEvent.removeMonitor(local)
            clickThroughModifierLocalMonitor = nil
        }
        if let global = clickThroughModifierGlobalMonitor {
            NSEvent.removeMonitor(global)
            clickThroughModifierGlobalMonitor = nil
        }
    }

    private func handleClickThroughFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        let unlocked = Self.isTemporaryUnlockModifierHeld(flags)
        for pin in pins where pin.isClickThrough {
            pin.setTemporaryClickThroughUnlock(unlocked)
        }
    }

    private func imageCost(_ image: NSImage) -> Int64 {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return Int64(max(1, cgImage.width)) * Int64(max(1, cgImage.height)) * 4
        }
        if let representation = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
            return Int64(max(1, representation.pixelsWide))
                * Int64(max(1, representation.pixelsHigh)) * 4
        }
        return Int64(max(1, Int(image.size.width)))
            * Int64(max(1, Int(image.size.height))) * 4
    }

    private func installKeyMonitorIfNeeded() {
        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self,
                      event.keyCode == 53,
                      let active = NSApp.keyWindow as? PinnedScreenshotWindow,
                      PanelEventRouting.accepts(event, in: active),
                      self.pins.contains(where: { $0 === active }) else {
                    return event
                }
                self.remove(active)
                return nil
            }
        }
        if localGestureMonitor == nil {
            localGestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify]) { [weak self] event in
                guard let self, let pin = self.pinForGestureEvent(event) else {
                    return event
                }
                let handled: Bool = switch event.type {
                case .magnify:
                    pin.handleMagnify(event)
                case .smartMagnify:
                    pin.handleSmartMagnify(event)
                default:
                    false
                }
                return handled ? nil : event
            }
        }
    }

    private func pinForGestureEvent(_ event: NSEvent) -> PinnedScreenshotWindow? {
        if let target = event.window as? PinnedScreenshotWindow,
           pins.contains(where: { $0 === target }) {
            return target
        }
        let mouseLocation = NSEvent.mouseLocation
        return pins.reversed().first { pin in
            pin.isVisible && !pin.ignoresMouseEvents && pin.imageScreenFrame.contains(mouseLocation)
        }
    }

    private func removeKeyMonitorIfNeeded() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localGestureMonitor {
            NSEvent.removeMonitor(localGestureMonitor)
            self.localGestureMonitor = nil
        }
    }

    private func clampOrigin(_ origin: NSPoint, size: NSSize, to visible: NSRect) -> NSPoint {
        var o = origin
        o.x = min(max(o.x, visible.minX), visible.maxX - size.width)
        o.y = min(max(o.y, visible.minY), visible.maxY - size.height)
        return o
    }
}

// MARK: - Pin window

@MainActor
final class PinnedScreenshotWindow: NSPanel {
    var onActivated: (() -> Void)?
    var onClose: ((Bool) -> Void)?
    var onBeginModal: (() -> Void)?
    var onEndModal: (() -> Void)?
    var onPresentNewCollection: ((UUID, String) -> Void)?
    var onClickThroughChanged: (() -> Void)?
    var onEditRequested: ((PinEditablePayload) -> Void)?
    var onReopenClosedRequested: (() -> Void)?
    var onPersistenceChanged: (() -> Void)?

    let pinID: UUID
    private weak var appState: AppState?
    private var recordID: UUID?
    private let isImageContent: Bool
    private var fallbackPNGData: Data?
    private(set) var editablePayload: PinEditablePayload?
    private(set) var pinOpacity: CGFloat = 1.0
    private(set) var isClickThrough = false
    private var isTemporarilyUnlocked = false

    private let imageView: NonHitTestImageView
    private let borderView: PinnedBorderView
    private let closeButton: NSButton
    private let hudView: PinFeedbackHUDView
    let baseContentSize: NSSize
    private let shadowPad: CGFloat = 10
    private var zoomScale: CGFloat = 1
    private var isDragging = false
    private var isContextMenuOpen = false
    private var dragStartedWhileClickThrough = false
    private var didMoveDuringDrag = false
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var localDragMonitor: Any?
    private var globalDragMonitor: Any?
    private var activeSavePanel: NSSavePanel?
    private var ocrTask: Task<Void, Never>?
    private var hudDismissTask: Task<Void, Never>?
    private var persistenceDebounceTask: Task<Void, Never>?
    private var zoomSettleTask: Task<Void, Never>?
    private var zoomAnimationTimer: Timer?
    private var activeZoomAnimation: ZoomAnimationState?
    private var lastShadowBounds: CGRect = .null

    private struct ZoomAnimationState {
        let startTime: TimeInterval
        let duration: TimeInterval
        let startScale: CGFloat
        let targetScale: CGFloat
        let startOrigin: NSPoint
        let targetOrigin: NSPoint
        let onComplete: (() -> Void)?
    }

    private let closeSize: CGFloat = 20
    private let closeInset: CGFloat = 4
    private let minZoom: CGFloat = 0.35
    private let maxZoom: CGFloat = 4.0
    private let minOpacity: CGFloat = 0.2
    private let maxOpacity: CGFloat = 1.0

    var imageScreenFrame: NSRect {
        let content = imageContentFrame
        return NSRect(
            x: frame.origin.x + content.origin.x,
            y: frame.origin.y + content.origin.y,
            width: content.width,
            height: content.height
        )
    }

    init(
        pinID: UUID = UUID(),
        image: NSImage,
        contentSize: NSSize,
        origin: NSPoint,
        level: NSWindow.Level,
        appState: AppState? = nil,
        recordID: UUID? = nil,
        isImageContent: Bool = true,
        fallbackPNGData: Data? = nil,
        initialOpacity: CGFloat = 1.0,
        initialZoom: CGFloat = 1.0,
        editablePayload: PinEditablePayload? = nil
    ) {
        self.pinID = pinID
        self.appState = appState
        self.recordID = recordID
        self.isImageContent = isImageContent
        self.fallbackPNGData = recordID == nil ? fallbackPNGData : nil
        self.editablePayload = editablePayload
        self.pinOpacity = min(max(initialOpacity, 0.2), 1.0)
        self.zoomScale = min(max(initialZoom, 0.35), 4.0)

        // Leave room for the active-theme drop shadow outside the image bounds.
        baseContentSize = NSSize(
            width: max(40, contentSize.width),
            height: max(40, contentSize.height)
        )
        let zoomedSize = NSSize(
            width: baseContentSize.width * zoomScale,
            height: baseContentSize.height * zoomScale
        )
        let outerSize = NSSize(
            width: zoomedSize.width + shadowPad * 2,
            height: zoomedSize.height + shadowPad * 2
        )
        let imageFrame = NSRect(
            x: shadowPad,
            y: shadowPad,
            width: zoomedSize.width,
            height: zoomedSize.height
        )

        imageView = NonHitTestImageView(frame: imageFrame)
        imageView.image = image
        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageAlignment = .alignCenter
        imageView.imageFrameStyle = .none
        imageView.isEditable = false
        imageView.animates = false
        imageView.alphaValue = pinOpacity
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = NSColor.clear.cgColor
        // masksToBounds must be false so the layer shadow is visible outside the image.
        imageView.layer?.masksToBounds = false

        borderView = PinnedBorderView(frame: imageFrame)
        borderView.isHidden = true

        // Frame is assigned in layoutContentViews(); placeholder avoids zero-size init edge cases.
        closeButton = PinCloseButton(frame: .zero)
        hudView = PinFeedbackHUDView(frame: .zero)

        super.init(
            contentRect: NSRect(origin: origin.offsetting(by: -shadowPad), size: outerSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        self.level = level
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .transient
        ]
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true

        let container = PinnedScreenshotContentView(frame: NSRect(origin: .zero, size: outerSize))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        // Hit-test only on the image rect so transparent shadow padding is not draggable dead zone.
        container.interactiveBoundsProvider = { [weak self] in
            self?.imageContentFrame ?? imageFrame
        }
        container.closeButtonFrameProvider = { [weak self] in self?.closeButton.frame }
        container.onMouseDown = { [weak self] event in
            self?.beginDrag(with: event)
        }
        container.onRightMouseDown = { [weak self] event in
            self?.showContextMenu(event)
        }
        container.onHoverChanged = { [weak self] hovering in
            self?.setHovering(hovering)
        }
        container.onScrollWheel = { [weak self] event in
            self?.handleScrollZoom(event) ?? false
        }
        container.onMagnify = { [weak self] event in
            self?.handleMagnify(event) ?? false
        }
        container.onSmartMagnify = { [weak self] event in
            self?.handleSmartMagnify(event) ?? false
        }

        // Manual layout during zoom; autoresizing would drift the close button after setFrame.
        imageView.autoresizingMask = []
        borderView.autoresizingMask = []
        closeButton.autoresizingMask = []
        hudView.autoresizingMask = []
        container.addSubview(imageView)
        container.addSubview(borderView)

        closeButton.bezelStyle = .circular
        closeButton.isBordered = false
        closeButton.wantsLayer = true
        closeButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        closeButton.layer?.cornerRadius = closeSize / 2
        closeButton.layer?.borderWidth = 1
        closeButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        closeButton.contentTintColor = .white
        closeButton.image = AppSymbols.image(for: "xmark", pointSize: 8)
        closeButton.setAccessibilityLabel(L("关闭", "Close"))
        closeButton.imagePosition = .imageOnly
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.alphaValue = 0
        container.addSubview(closeButton)
        container.addSubview(hudView)

        contentView = container
        setFrame(NSRect(origin: origin.offsetting(by: -shadowPad), size: outerSize), display: true)
        layoutContentViews()
        // After the view is in the hierarchy, layer bounds are valid for shadow path.
        imageView.layoutSubtreeIfNeeded()
        applyAccentShadow(to: imageView.layer, elevated: false)
    }

    private var imageContentFrame: NSRect {
        NSRect(
            x: shadowPad,
            y: shadowPad,
            width: baseContentSize.width * zoomScale,
            height: baseContentSize.height * zoomScale
        )
    }

    /// Place image, border, close button, and feedback HUD from the current zoom.
    /// Call only after the window/contentView size already matches `imageContentFrame` + shadow padding.
    private func layoutContentViews() {
        let content = imageContentFrame
        imageView.frame = content
        borderView.frame = content
        // AppKit y grows upward: maxY is the visual top-right of the image.
        closeButton.frame = NSRect(
            x: content.maxX - closeSize - closeInset,
            y: content.maxY - closeSize - closeInset,
            width: closeSize,
            height: closeSize
        )
        layoutHUDView()
        contentView?.updateTrackingAreas()
    }

    private func layoutHUDView() {
        guard !hudView.isHidden else { return }
        let content = imageContentFrame
        let maxWidth = max(44, content.width - 16)
        let size = hudView.preferredSize(maxWidth: maxWidth)
        let insetY: CGFloat = min(12, max(4, (content.height - size.height) * 0.25))
        hudView.frame = NSRect(
            x: content.midX - size.width / 2,
            y: content.minY + insetY,
            width: size.width,
            height: size.height
        )
    }

    func showHUD(_ message: String, autoDismiss: Bool = true) {
        hudDismissTask?.cancel()
        hudDismissTask = nil
        hudView.setMessage(message)
        hudView.isHidden = false
        layoutHUDView()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            hudView.animator().alphaValue = 1
        }
        guard autoDismiss else { return }
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            guard let self, !Task.isCancelled else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                self.hudView.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.hudView.alphaValue <= 0.01 else { return }
                    self.hudView.isHidden = true
                }
            }
        }
    }

    private func canReceivePointerGesture() -> Bool {
        guard !isDragging, (!isClickThrough || isTemporarilyUnlocked) else { return false }
        let isHovering = (contentView as? PinnedScreenshotContentView)?.isHovering ?? false
        return isKeyWindow || isHovering || imageScreenFrame.contains(NSEvent.mouseLocation)
    }

    private func applyZoomScale(_ nextScale: CGFloat, anchor: NSPoint?, showFeedback: Bool) {
        cancelZoomAnimations()
        let clamped = min(max(nextScale, minZoom), maxZoom)
        let resolvedAnchor = anchor ?? NSPoint(x: frame.midX, y: frame.midY)
        if abs(clamped - zoomScale) > 0.000_5 {
            let currentRect = currentImageScreenshotRect()
            zoomScale = clamped
            let targetOrigin = anchoredWindowOrigin(
                from: currentRect,
                targetScale: zoomScale,
                anchor: resolvedAnchor,
                referencePoint: resolvedAnchor
            )
            applyZoomLayout(origin: targetOrigin)
        }
        if showFeedback {
            let pct = Int((zoomScale * 100).rounded())
            showHUD(L("缩放 \(pct)%", "Zoom \(pct)%"))
        }
    }

    @discardableResult
    func handleMagnify(_ event: NSEvent) -> Bool {
        guard canReceivePointerGesture() else { return false }
        let pointer = NSEvent.mouseLocation
        let nextScale = CGFloat(
            PinZoomPolicy.scaleAfterMagnification(
                current: Double(zoomScale),
                magnification: Double(event.magnification)
            )
        )
        applyZoomScale(nextScale, anchor: pointer, showFeedback: true)
        if event.phase == .ended || event.phase == .cancelled {
            settlePositionIntoVisibleScreen(referencePoint: pointer)
        } else {
            scheduleDebouncedPersistence()
        }
        return true
    }

    @discardableResult
    func handleSmartMagnify(_ event: NSEvent) -> Bool {
        guard canReceivePointerGesture() else { return false }
        let pointer = NSEvent.mouseLocation
        let nextScale = CGFloat(PinZoomPolicy.scaleAfterSmartMagnify(current: Double(zoomScale)))
        animateZoomToScale(nextScale, anchor: pointer, showFeedback: true)
        return true
    }

    /// Scroll or trackpad two-finger swipe when this pin is focused/hovered; hold Option (⌥) for opacity.
    @discardableResult
    private func handleScrollZoom(_ event: NSEvent) -> Bool {
        guard canReceivePointerGesture() else { return false }
        let rawDelta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY

        if event.modifierFlags.contains(.option) {
            if event.hasPreciseScrollingDeltas && !event.momentumPhase.isEmpty {
                return true
            }
            guard abs(rawDelta) > 0.01 else { return false }
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let stepDelta = rawDelta * direction * 0.015
            let clampedDelta = min(max(stepDelta, -0.10), 0.10)
            let nextOpacity = min(max(pinOpacity + clampedDelta, minOpacity), maxOpacity)
            if abs(nextOpacity - pinOpacity) > 0.001 {
                setOpacity(nextOpacity, showFeedback: true)
            }
            return true
        }

        if event.hasPreciseScrollingDeltas && !event.momentumPhase.isEmpty {
            return true
        }
        guard let nextScale = PinZoomPolicy.scaleAfterScroll(
            current: Double(zoomScale),
            deltaY: Double(rawDelta),
            deltaX: Double(event.scrollingDeltaX),
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isMomentum: !event.momentumPhase.isEmpty
        ) else {
            return false
        }
        let pointer = NSEvent.mouseLocation
        applyZoomScale(CGFloat(nextScale), anchor: pointer, showFeedback: false)
        scheduleZoomSettle(referencePoint: pointer)
        return true
    }

    private func resetZoomToActualSize() {
        let pointer = NSEvent.mouseLocation
        let anchor = imageScreenFrame.contains(pointer)
            ? pointer
            : NSPoint(x: frame.midX, y: frame.midY)
        animateZoomToScale(1, anchor: anchor, showFeedback: true)
    }

    private func animateZoomToScale(_ targetScale: CGFloat, anchor: NSPoint, showFeedback: Bool) {
        let clamped = min(max(targetScale, minZoom), maxZoom)
        let currentRect = currentImageScreenshotRect()
        let anchoredRect = anchoredImageScreenshotRect(from: currentRect, targetScale: clamped, anchor: anchor)
        let settledOrigin = settledWindowOrigin(forImageRect: anchoredRect, referencePoint: anchor)
        if showFeedback {
            let pct = Int((clamped * 100).rounded())
            showHUD(L("缩放 \(pct)%", "Zoom \(pct)%"))
        }
        animateZoom(toScale: clamped, targetOrigin: settledOrigin, duration: 0.22) { [weak self] in
            self?.flushDebouncedPersistence()
        }
    }

    func setOpacity(_ value: CGFloat, showFeedback: Bool = true) {
        let clamped = min(max(value, minOpacity), maxOpacity)
        pinOpacity = clamped
        imageView.alphaValue = clamped
        applyAccentShadow(to: imageView.layer, elevated: borderView.emphasized)
        if showFeedback {
            let pct = Int((clamped * 100).rounded())
            showHUD(L("不透明度 \(pct)%", "Opacity \(pct)%"))
        }
        scheduleDebouncedPersistence()
    }

    func setClickThrough(_ enabled: Bool, showFeedback: Bool = true) {
        guard isClickThrough != enabled else { return }
        isClickThrough = enabled
        if !enabled {
            isTemporarilyUnlocked = false
        }
        updateMouseInteractivity()
        updateBorderVisualState(hovering: (contentView as? PinnedScreenshotContentView)?.isHovering ?? false)
        if showFeedback {
            let toggleKey = appState?.settings.pinClickThroughToggleHotKey
            let enabledHint: String = if let toggleKey, toggleKey.isAssigned {
                L(
                    "已开启鼠标穿透（按 \(toggleKey.displayString) 或 ⌥⌘+点击 恢复）",
                    "Click-Through On (Press \(toggleKey.displayString) or ⌥⌘+Click to restore)"
                )
            } else if appState?.settings.showMenuBarIcon == false {
                L("已开启鼠标穿透（⌥⌘+点击 恢复）", "Click-Through On (⌥⌘+Click to restore)")
            } else {
                L(
                    "已开启鼠标穿透（⌥⌘+点击 或从菜单栏恢复）",
                    "Click-Through On (⌥⌘+Click or Menu Bar to restore)"
                )
            }
            showHUD(enabled ? enabledHint : L("已取消鼠标穿透", "Click-Through Off"))
        }
        onClickThroughChanged?()
    }

    func setTemporaryClickThroughUnlock(_ unlocked: Bool) {
        guard isTemporarilyUnlocked != unlocked else { return }
        isTemporarilyUnlocked = unlocked
        updateMouseInteractivity()
        updateBorderVisualState(hovering: (contentView as? PinnedScreenshotContentView)?.isHovering ?? false)
    }

    private func updateMouseInteractivity() {
        let shouldIgnore = isClickThrough && !isTemporarilyUnlocked && !isDragging && !isContextMenuOpen
        ignoresMouseEvents = shouldIgnore
    }

    func applyEditedContent(
        image: NSImage,
        payload: PinEditablePayload,
        fallbackPNGData: Data?
    ) {
        imageView.image = image
        editablePayload = payload
        if recordID == nil {
            self.fallbackPNGData = fallbackPNGData
        }
    }

    func makePersistedRecord() -> PersistedPinRecord? {
        guard let payload = editablePayload else { return nil }
        return PersistedPinRecord(
            id: pinID,
            imageFileName: "\(pinID.uuidString).png",
            selectionWidthPoints: payload.selectionWidthPoints,
            annotations: payload.annotations,
            style: payload.style,
            frameOriginX: Double(frame.origin.x + shadowPad),
            frameOriginY: Double(frame.origin.y + shadowPad),
            displayWidth: Double(baseContentSize.width),
            displayHeight: Double(baseContentSize.height),
            zoom: Double(zoomScale),
            opacity: Double(pinOpacity),
            recordID: recordID,
            isOpen: true,
            closedAt: nil
        )
    }

    private func currentImageScreenshotRect() -> ScreenshotRect {
        let rect = imageScreenFrame
        return ScreenshotRect(
            x: Double(rect.minX),
            y: Double(rect.minY),
            width: Double(rect.width),
            height: Double(rect.height)
        )
    }

    private func anchoredImageScreenshotRect(
        from currentRect: ScreenshotRect,
        targetScale: CGFloat,
        anchor: NSPoint
    ) -> ScreenshotRect {
        let newWidth = Double(baseContentSize.width * targetScale)
        let newHeight = Double(baseContentSize.height * targetScale)
        let origin = PinZoomPolicy.zoomedImageOrigin(
            currentImageRect: currentRect,
            newWidth: newWidth,
            newHeight: newHeight,
            anchorX: Double(anchor.x),
            anchorY: Double(anchor.y)
        )
        return ScreenshotRect(x: origin.x, y: origin.y, width: newWidth, height: newHeight)
    }

    private func anchoredWindowOrigin(
        from currentRect: ScreenshotRect,
        targetScale: CGFloat,
        anchor: NSPoint,
        referencePoint: NSPoint
    ) -> NSPoint {
        let nextImageRect = anchoredImageScreenshotRect(from: currentRect, targetScale: targetScale, anchor: anchor)
        let outerSize = NSSize(
            width: nextImageRect.width + shadowPad * 2,
            height: nextImageRect.height + shadowPad * 2
        )
        var origin = NSPoint(
            x: nextImageRect.minX - Double(shadowPad),
            y: nextImageRect.minY - Double(shadowPad)
        )
        if let visible = resolvedVisibleFrame(for: referencePoint) {
            origin = clampPinOrigin(origin, size: outerSize, to: visible)
        }
        return origin
    }

    private func resolvedVisibleFrame(for referencePoint: NSPoint) -> NSRect? {
        (NSScreen.screens.first(where: { $0.frame.contains(referencePoint) })
            ?? screen
            ?? NSScreen.screens.first(where: { $0.frame.intersects(frame) })
            ?? NSScreen.main)?.visibleFrame
    }

    private func settledWindowOrigin(forImageRect rect: ScreenshotRect, referencePoint: NSPoint) -> NSPoint {
        let rawOrigin = NSPoint(x: rect.minX - Double(shadowPad), y: rect.minY - Double(shadowPad))
        guard let visible = resolvedVisibleFrame(for: referencePoint) else {
            return rawOrigin
        }
        let visibleRect = ScreenshotRect(
            x: Double(visible.minX),
            y: Double(visible.minY),
            width: Double(visible.width),
            height: Double(visible.height)
        )
        let settled = PinZoomPolicy.settledImageOrigin(for: rect, in: visibleRect)
        return NSPoint(x: settled.x - Double(shadowPad), y: settled.y - Double(shadowPad))
    }

    private func applyZoomLayout(origin: NSPoint) {
        let content = imageContentFrame
        let outerSize = NSSize(
            width: content.width + shadowPad * 2,
            height: content.height + shadowPad * 2
        )

        // Resize window first, then place subviews. Doing it the other way lets autoresizing
        // (or a residual layout pass) move the close button off the image corner.
        setFrame(NSRect(origin: origin, size: outerSize), display: true)
        layoutContentViews()
        imageView.layoutSubtreeIfNeeded()
        applyAccentShadow(to: imageView.layer, elevated: !(borderView.isHidden))
    }

    private func cancelZoomAnimations() {
        zoomSettleTask?.cancel()
        zoomSettleTask = nil
        zoomAnimationTimer?.invalidate()
        zoomAnimationTimer = nil
        activeZoomAnimation = nil
    }

    private func animateZoom(
        toScale targetScale: CGFloat,
        targetOrigin: NSPoint,
        duration: TimeInterval = 0.22,
        onComplete: (() -> Void)? = nil
    ) {
        cancelZoomAnimations()
        let startScale = zoomScale
        let startOrigin = frame.origin
        let scaleChanged = abs(targetScale - startScale) > 0.000_5
        let originChanged = hypot(targetOrigin.x - startOrigin.x, targetOrigin.y - startOrigin.y) > 0.5
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || duration <= 0.001
            || (!scaleChanged && !originChanged) {
            if scaleChanged {
                zoomScale = targetScale
                applyZoomLayout(origin: targetOrigin)
            } else if originChanged {
                setFrameOrigin(targetOrigin)
            }
            onComplete?()
            return
        }

        activeZoomAnimation = ZoomAnimationState(
            startTime: ProcessInfo.processInfo.systemUptime,
            duration: duration,
            startScale: startScale,
            targetScale: targetScale,
            startOrigin: startOrigin,
            targetOrigin: targetOrigin,
            onComplete: onComplete
        )
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                self?.stepZoomAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        zoomAnimationTimer = timer
    }

    private func stepZoomAnimation() {
        guard let anim = activeZoomAnimation else {
            cancelZoomAnimations()
            return
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - anim.startTime
        let t = min(max(elapsed / anim.duration, 0), 1)
        let eased = CGFloat(1 - pow(1 - t, 3))

        if t >= 1 {
            zoomAnimationTimer?.invalidate()
            zoomAnimationTimer = nil
            activeZoomAnimation = nil
            if abs(anim.targetScale - zoomScale) > 0.000_5 {
                zoomScale = anim.targetScale
                applyZoomLayout(origin: anim.targetOrigin)
            } else {
                setFrameOrigin(anim.targetOrigin)
            }
            anim.onComplete?()
            return
        }

        let currentOrigin = NSPoint(
            x: anim.startOrigin.x + (anim.targetOrigin.x - anim.startOrigin.x) * eased,
            y: anim.startOrigin.y + (anim.targetOrigin.y - anim.startOrigin.y) * eased
        )
        if abs(anim.targetScale - anim.startScale) <= 0.000_5 {
            setFrameOrigin(currentOrigin)
        } else {
            zoomScale = anim.startScale + (anim.targetScale - anim.startScale) * eased
            applyZoomLayout(origin: currentOrigin)
        }
    }

    private func settlePositionIntoVisibleScreen(referencePoint: NSPoint) {
        let targetOrigin = settledWindowOrigin(forImageRect: currentImageScreenshotRect(), referencePoint: referencePoint)
        if hypot(targetOrigin.x - frame.origin.x, targetOrigin.y - frame.origin.y) > 1.0 {
            animateZoom(toScale: zoomScale, targetOrigin: targetOrigin, duration: 0.22) { [weak self] in
                self?.flushDebouncedPersistence()
            }
        } else {
            flushDebouncedPersistence()
        }
    }

    private func scheduleZoomSettle(referencePoint: NSPoint) {
        zoomSettleTask?.cancel()
        zoomSettleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard let self, !Task.isCancelled else { return }
            self.zoomSettleTask = nil
            self.settlePositionIntoVisibleScreen(referencePoint: referencePoint)
        }
    }

    private func clampPinOrigin(_ origin: NSPoint, size: NSSize, to visible: NSRect) -> NSPoint {
        var o = origin
        // Keep at least a sliver of the pin on-screen while allowing large zooms.
        let minVisible: CGFloat = 40
        o.x = min(max(o.x, visible.minX + minVisible - size.width), visible.maxX - minVisible)
        o.y = min(max(o.y, visible.minY + minVisible - size.height), visible.maxY - minVisible)
        return o
    }

    private func scheduleDebouncedPersistence() {
        persistenceDebounceTask?.cancel()
        persistenceDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, !Task.isCancelled else { return }
            self.persistenceDebounceTask = nil
            self.onPersistenceChanged?()
        }
    }

    private func flushDebouncedPersistence() {
        persistenceDebounceTask?.cancel()
        persistenceDebounceTask = nil
        onPersistenceChanged?()
    }

    private func applyAccentShadow(to layer: CALayer?, elevated: Bool) {
        guard let layer else { return }
        let baseOpacity: Float = elevated ? 0.55 : 0.40
        layer.shadowColor = PanelDesign.nsAccent.cgColor
        layer.shadowOpacity = baseOpacity * Float(pinOpacity)
        layer.shadowRadius = elevated ? 7 : 5
        layer.shadowOffset = CGSize(width: 0, height: elevated ? -1.5 : -1)
        let bounds = layer.bounds.isEmpty ? imageView.bounds : layer.bounds
        if bounds != lastShadowBounds {
            lastShadowBounds = bounds
            layer.shadowPath = CGPath(
                roundedRect: bounds,
                cornerWidth: 4,
                cornerHeight: 4,
                transform: nil
            )
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    func show() {
        orderFrontRegardless()
    }

    /// Call before destroying the window so drag monitors and async tasks are torn down.
    func prepareForClose() {
        stopDragMonitors()
        cancelZoomAnimations()
        persistenceDebounceTask?.cancel()
        persistenceDebounceTask = nil
        ocrTask?.cancel()
        ocrTask = nil
        hudDismissTask?.cancel()
        hudDismissTask = nil
        if let panel = activeSavePanel {
            activeSavePanel = nil
            panel.cancel(nil)
        }
    }

    @objc private func closeClicked() {
        prepareForClose()
        onClose?(false)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isKeyWindow else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            switch event.keyCode {
            case 33: // ⌘[
                setOpacity(pinOpacity - 0.10)
                return true
            case 30: // ⌘]
                setOpacity(pinOpacity + 0.10)
                return true
            case 29, 82: // ⌘0
                resetZoomToActualSize()
                return true
            case 14: // ⌘E
                if let payload = editablePayload, isImageContent {
                    onEditRequested?(payload)
                    return true
                }
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            closeClicked()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.shift), !flags.contains(.command) {
            if event.charactersIgnoringModifiers == "+" || event.keyCode == 24 || event.keyCode == 69 {
                setOpacity(pinOpacity + 0.10)
                return
            }
            if event.charactersIgnoringModifiers == "_" || event.charactersIgnoringModifiers == "-" || event.keyCode == 27 || event.keyCode == 78 {
                setOpacity(pinOpacity - 0.10)
                return
            }
        }
        super.keyDown(with: event)
    }

    /// Press-and-drag in one gesture via local+global mouse monitors.
    /// Works on the first click even when another pin (or app) currently holds key focus —
    /// content view returns `true` from `acceptsFirstMouse`.
    private func beginDrag(with event: NSEvent) {
        guard !isDragging else { return }
        cancelZoomAnimations()
        onActivated?()
        // Prefer orderFront so drag starts without waiting for key-window transition;
        // still become key so Esc closes this pin.
        orderFrontRegardless()
        makeKey()

        // 可编辑图片贴图双击打开标注编辑器；其余贴图双击恢复原始尺寸。
        if event.clickCount == 2 {
            if let payload = editablePayload, isImageContent {
                onEditRequested?(payload)
            } else {
                resetZoomToActualSize()
            }
            return
        }

        isDragging = true
        dragStartedWhileClickThrough = isClickThrough
        didMoveDuringDrag = false
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = frame.origin
        updateBorderVisualState(hovering: true)
        closeButton.alphaValue = 0
        closeButton.isHidden = true
        NSCursor.closedHand.set()

        stopDragMonitors()

        localDragMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handleDragEvent(event)
            return nil
        }
        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            Task { @MainActor in
                self?.handleDragEvent(event)
            }
        }
    }

    private func handleDragEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            guard let startMouse = dragStartMouse, let startOrigin = dragStartOrigin else { return }
            let current = NSEvent.mouseLocation
            if !didMoveDuringDrag, hypot(current.x - startMouse.x, current.y - startMouse.y) >= 4 {
                didMoveDuringDrag = true
            }
            setFrameOrigin(
                NSPoint(
                    x: startOrigin.x + (current.x - startMouse.x),
                    y: startOrigin.y + (current.y - startMouse.y)
                )
            )
        case .leftMouseUp:
            endDrag()
        default:
            break
        }
    }

    private func endDrag() {
        stopDragMonitors()
        let shouldRestoreClickThrough = dragStartedWhileClickThrough && !didMoveDuringDrag
        dragStartedWhileClickThrough = false
        didMoveDuringDrag = false
        isDragging = false
        dragStartMouse = nil
        dragStartOrigin = nil
        if shouldRestoreClickThrough {
            setClickThrough(false, showFeedback: true)
        } else {
            updateMouseInteractivity()
        }
        if let content = contentView as? PinnedScreenshotContentView, content.isHovering {
            setHovering(true)
        } else {
            setHovering(false)
        }
        flushDebouncedPersistence()
    }

    private func stopDragMonitors() {
        if let localDragMonitor {
            NSEvent.removeMonitor(localDragMonitor)
            self.localDragMonitor = nil
        }
        if let globalDragMonitor {
            NSEvent.removeMonitor(globalDragMonitor)
            self.globalDragMonitor = nil
        }
    }

    private func updateBorderVisualState(hovering: Bool) {
        let active = hovering || isDragging
        borderView.emphasized = active
        borderView.isClickThrough = isClickThrough
        borderView.isHidden = !(active || isClickThrough)
    }

    private func setHovering(_ hovering: Bool) {
        if isDragging { return }
        updateBorderVisualState(hovering: hovering)
        applyAccentShadow(to: imageView.layer, elevated: hovering)
        if hovering {
            NSCursor.openHand.set()
            closeButton.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                closeButton.animator().alphaValue = 1
            }
        } else {
            NSCursor.arrow.set()
            closeButton.alphaValue = 0
            closeButton.isHidden = true
        }
    }

    // MARK: - Dynamic Context Menu

    private func resolveLiveRecord() -> ClipboardRecord? {
        guard let recordID, let appState else { return nil }
        return appState.fetchRecord(id: recordID)
    }

    private func showContextMenu(_ event: NSEvent) {
        onActivated?()
        isContextMenuOpen = true
        updateMouseInteractivity()
        defer {
            isContextMenuOpen = false
            updateMouseInteractivity()
        }
        let liveRecord = resolveLiveRecord()
        let entries = buildMenuEntries(liveRecord: liveRecord)
        let menu = NSMenu()
        HistoryMenuActionTarget().menuItems(entries).forEach { menu.addItem($0) }
        NSMenu.popUpContextMenu(menu, with: event, for: contentView ?? imageView)
    }

    private func buildMenuEntries(liveRecord: ClipboardRecord?) -> [HistoryMenuEntry] {
        // Group 1 — Content actions
        var entries: [HistoryMenuEntry] = [
            .action(L("复制", "Copy"), symbol: "doc.on.doc") { [weak self] in
                self?.performCopy(liveRecord: liveRecord)
            },
            .action(L("下载", "Download"), symbol: "arrow.down.circle") { [weak self] in
                self?.performDirectDownload(liveRecord: liveRecord)
            },
            .action(L("另存为…", "Save As…"), symbol: "square.and.arrow.down") { [weak self] in
                self?.performSaveAs(liveRecord: liveRecord)
            }
        ]

        if isImageContent && ScreenshotOCRService.isSupported {
            entries.append(.action(L("识别文字", "Recognize Text (OCR)"), symbol: "text.viewfinder") { [weak self] in
                self?.performOCR(liveRecord: liveRecord)
            })
        }

        if let urlString = liveRecord?.urlString, let url = URL(string: urlString) {
            entries.append(.action(L("打开链接", "Open Link"), symbol: "arrow.up.right") {
                NSWorkspace.shared.open(url)
            })
        }

        // Group 2 — History management (only when linked & record still exists in DB)
        if let record = liveRecord, let appState {
            entries.append(.separator)
            let folders = (appState.groupMembership[record.id] ?? []).compactMap(appState.group(id:))
            let favoriteTitle: String = if record.isFavorite {
                folders.isEmpty
                    ? L("取消收藏", "Unfavorite")
                    : L("取消收藏（移出 \(folders.count) 个收藏夹）", "Unfavorite (removes from \(folders.count) collections)")
            } else {
                L("收藏", "Favorite")
            }
            entries.append(.action(
                favoriteTitle,
                symbol: record.isFavorite ? "star.slash" : "star"
            ) { [weak self] in
                self?.performToggleFavorite(record)
            })

            entries.append(.submenu(
                L("收藏到", "Add to Collection"),
                symbol: "folder",
                FavoriteFolderMenu.addEntries(
                    appState: appState,
                    recordIDs: [record.id],
                    setMembership: { [weak self] groupID, isMember in
                        self?.performSetMembership(recordID: record.id, groupID: groupID, isMember: isMember)
                    },
                    newFolder: { [weak self] in
                        self?.onPresentNewCollection?(
                            record.id,
                            ClipboardGroupPalette.defaultName(for: record)
                        )
                    }
                )
            ))
        }

        // Group 3 — Pin view controls (Edit, Opacity, Click-Through, Zoom, Reopen Closed)
        entries.append(.separator)
        if let payload = editablePayload, isImageContent {
            entries.append(.action(L("编辑标注", "Edit Annotations"), symbol: "square.and.pencil") { [weak self] in
                self?.onEditRequested?(payload)
            })
        }
        let opacityPresets: [(percent: Int, value: CGFloat)] = [
            (100, 1.0), (80, 0.8), (60, 0.6), (40, 0.4), (20, 0.2)
        ]
        entries.append(.submenu(
            L("不透明度", "Opacity"),
            symbol: "circle.lefthalf.filled",
            opacityPresets.map { preset in
                let isCurrent = abs(pinOpacity - preset.value) < 0.03
                return .action("\(preset.percent)%", isChecked: isCurrent) { [weak self] in
                    self?.setOpacity(preset.value, showFeedback: true)
                }
            }
        ))
        entries.append(.action(
            L("鼠标穿透", "Click-Through"),
            symbol: isClickThrough ? "hand.raised.slash.fill" : "hand.raised.slash",
            isChecked: isClickThrough
        ) { [weak self] in
            guard let self else { return }
            self.setClickThrough(!self.isClickThrough, showFeedback: true)
        })
        if abs(zoomScale - 1) > 0.01 {
            entries.append(.action(L("恢复原始尺寸 (100%)", "Actual Size (100%)"), symbol: "1.magnifyingglass") { [weak self] in
                self?.resetZoomToActualSize()
            })
        }
        if ScreenshotPinBoard.shared.hasRecentlyClosedPins {
            entries.append(.action(L("恢复最近关闭的贴图", "Reopen Closed Pin"), symbol: "arrow.uturn.backward.circle") { [weak self] in
                self?.onReopenClosedRequested?()
            })
        }

        if let pinAgentMenu = buildPinAgentSubmenu(liveRecord: liveRecord) {
            entries.append(pinAgentMenu)
        }

        // Group 4 — Close / Delete
        entries.append(.separator)
        if let record = liveRecord, appState != nil {
            entries.append(.action(
                L("从历史中删除并关闭", "Delete from History & Close"),
                symbol: "trash",
                isDestructive: true
            ) { [weak self] in
                self?.performDeleteFromHistoryAndClose(record)
            })
        }
        entries.append(.action(L("关闭图钉", "Close Pin"), symbol: "xmark") { [weak self] in
            self?.closeClicked()
        })

        return entries
    }

    // MARK: - Menu Actions

    private func buildPinAgentSubmenu(liveRecord: ClipboardRecord?) -> HistoryMenuEntry? {
        guard let appState else { return nil }
        let custom = appState.settings.customAgentDescriptors
        let preferredID = appState.settings.preferredOutboundAgentID
        let cachedAgents = InstalledAgentMenuCache.shared.snapshot(custom: custom)
        let installedIDs = Set(cachedAgents.desktopAgents.map(\.id)).union(cachedAgents.cliAgents.map(\.descriptor.id))
        var subEntries: [HistoryMenuEntry] = []

        if let preferred = AgentRegistry.descriptor(id: preferredID, custom: custom) {
            let isInstalled = installedIDs.contains(preferred.id)
            let title = isInstalled
                ? L("发送到默认（\(preferred.displayName)）", "Send to Default (\(preferred.displayName))")
                : L("发送到默认（\(preferred.displayName) · 未安装）", "Send to Default (\(preferred.displayName) · Not Installed)")
            subEntries.append(.action(title, symbol: "paperplane", isEnabled: isInstalled) { [weak self] in
                self?.sendPinToAgent(preferred.id, liveRecord: liveRecord)
            })
        }
        let desktops = cachedAgents.desktopAgents.filter { $0.id != preferredID }
        for agent in desktops {
            subEntries.append(.action(L("发送到 \(agent.displayName)", "Send to \(agent.displayName)"), symbol: "sparkles") { [weak self] in
                self?.sendPinToAgent(agent.id, liveRecord: liveRecord)
            })
        }

        let cliTargets = cachedAgents.cliAgents
        if !cliTargets.isEmpty {
            if !subEntries.isEmpty {
                subEntries.append(.separator)
            }
            for (agent, _) in cliTargets {
                subEntries.append(.action(L("复制 \(agent.displayName) 引用 (@path)", "Copy \(agent.displayName) Reference (@path)"), symbol: "terminal") { [weak self] in
                    self?.copyPinCLIReference(agent.id, liveRecord: liveRecord)
                })
            }
        }
        if installedIDs.isEmpty {
            if !subEntries.isEmpty {
                subEntries.append(.separator)
            }
            subEntries.append(.action(L("配置 AI 目标…", "Configure AI Targets…"), symbol: "gearshape") {
                NotificationCenter.default.post(name: Notification.Name("pasteplus.openAgentSettings"), object: nil)
            })
        }
        return .submenu(L("发送到 AI", "Send to AI"), symbol: "sparkles", subEntries)
    }

    private func resolvePinPNGDataAsync(completion: @escaping @MainActor (Data?) -> Void) {
        if let fallbackPNGData {
            completion(fallbackPNGData)
            return
        }
        guard let cg = displayCGImage() else {
            completion(nil)
            return
        }
        struct SendableCGImage: @unchecked Sendable { let image: CGImage }
        let wrapped = SendableCGImage(image: cg)
        Task.detached(priority: .userInitiated) {
            let encoded = ImageExportEncoder.encode(wrapped.image, format: .png)
            await MainActor.run {
                completion(encoded)
            }
        }
    }

    private func sendPinToAgent(_ agentID: String, liveRecord: ClipboardRecord?) {
        guard let appState else { return }
        if let liveRecord {
            AgentOutboundService.sendRecord(liveRecord, to: agentID, appState: appState) { [weak self] result in
                switch result {
                case let .success(msg): self?.showHUD(msg)
                case let .failure(err): self?.showHUD(err.localizedDescription)
                }
            }
            return
        }
        resolvePinPNGDataAsync { [weak self] pngData in
            guard let self, let appState = self.appState else { return }
            guard let pngData else {
                self.showHUD(L("无法导出贴图内容。", "Unable to export pin content."))
                return
            }
            AgentOutboundService.sendImageData(pngData, to: agentID, appState: appState) { [weak self] result in
                switch result {
                case let .success(msg): self?.showHUD(msg)
                case let .failure(err): self?.showHUD(err.localizedDescription)
                }
            }
        }
    }

    private func copyPinCLIReference(_ agentID: String, liveRecord: ClipboardRecord?) {
        guard let appState else { return }
        if let liveRecord {
            AgentOutboundService.copyCLIReferenceAsync(for: liveRecord, agentID: agentID, appState: appState) { [weak self] result in
                switch result {
                case let .success(msg): self?.showHUD(msg)
                case let .failure(err): self?.showHUD(err.localizedDescription)
                }
            }
            return
        }
        resolvePinPNGDataAsync { [weak self] pngData in
            guard let self, let appState = self.appState else { return }
            guard let pngData else {
                self.showHUD(L("无法导出贴图内容。", "Unable to export pin content."))
                return
            }
            AgentOutboundService.copyCLIReferenceAsync(forImageData: pngData, agentID: agentID, appState: appState) { [weak self] result in
                switch result {
                case let .success(msg): self?.showHUD(msg)
                case let .failure(err): self?.showHUD(err.localizedDescription)
                }
            }
        }
    }

    private func performCopy(liveRecord: ClipboardRecord?) {
        if let record = liveRecord,
           ClipboardCoordinator.shared.writeRecord(record, policy: .share) {
            showHUD(L("已复制", "Copied"))
            return
        }
        if let data = fallbackPNGData,
           ClipboardCoordinator.shared.writePNG(data, policy: .share) {
            showHUD(L("已复制", "Copied"))
            return
        }
        if let image = imageView.image,
           ClipboardCoordinator.shared.writeImage(image, policy: .share) {
            showHUD(L("已复制", "Copied"))
            return
        }
        showHUD(L("复制失败", "Copy failed"))
    }

    private func performDirectDownload(liveRecord: ClipboardRecord?) {
        let configuredPath = appState?.settings.exportDirectoryPath ?? ""
        let exportFormat = appState?.settings.imageExportFormat ?? .png
        let fallbackData = fallbackPNGData
        let displayCGImage = fallbackData == nil ? displayCGImage() : nil
        let isImagePin = isImageContent
        let timestamp = Self.exportTimestamp()

        Task { @MainActor [weak self] in
            do {
                let destination = try await Task.detached(priority: .userInitiated) {
                    if let record = liveRecord {
                        if record.kind == .image,
                           let path = record.imagePath,
                           FileManager.default.fileExists(atPath: path) {
                            return try ClipboardRecordExport.save(
                                record,
                                configuredPath: configuredPath,
                                imageFormat: exportFormat
                            )
                        }
                        if record.kind == .file,
                           isImagePin,
                           let firstPath = record.filePaths.first,
                           FileManager.default.fileExists(atPath: firstPath) {
                            let fileURL = URL(fileURLWithPath: firstPath)
                            if exportFormat.matches(fileExtension: fileURL.pathExtension) {
                                let data = try Data(contentsOf: fileURL)
                                let ext = fileURL.pathExtension.isEmpty ? exportFormat.pathExtension : fileURL.pathExtension
                                return try ClipboardRecordExport.saveImageData(
                                    data,
                                    pathExtension: ext,
                                    baseName: "PastePlus-\(record.id.uuidString)",
                                    configuredPath: configuredPath
                                )
                            } else {
                                let encoded = try ImageExportEncoder.transcode(from: fileURL, format: exportFormat)
                                return try ClipboardRecordExport.saveImageData(
                                    encoded,
                                    pathExtension: exportFormat.pathExtension,
                                    baseName: "PastePlus-\(record.id.uuidString)",
                                    configuredPath: configuredPath
                                )
                            }
                        }
                        if record.kind != .image {
                            return try ClipboardRecordExport.save(
                                record,
                                configuredPath: configuredPath,
                                imageFormat: exportFormat
                            )
                        }
                    }
                    let outputData: Data
                    if let data = fallbackData {
                        if exportFormat == .png {
                            outputData = data
                        } else {
                            guard let encoded = ImageExportEncoder.encode(imageData: data, format: exportFormat) else {
                                throw CocoaError(.fileWriteUnknown)
                            }
                            outputData = encoded
                        }
                    } else if let displayCGImage,
                              let encoded = ImageExportEncoder.encode(displayCGImage, format: exportFormat) {
                        outputData = encoded
                    } else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let baseName = liveRecord.map { "PastePlus-\($0.id.uuidString)" } ?? "pasteplus-\(timestamp)"
                    return try ClipboardRecordExport.saveImageData(
                        outputData,
                        pathExtension: exportFormat.pathExtension,
                        baseName: baseName,
                        configuredPath: configuredPath
                    )
                }.value
                let folder = destination.deletingLastPathComponent().lastPathComponent
                self?.showHUD(L("已下载到「\(folder)」", "Saved to \(folder)"))
                SoundFeedbackManager.shared.play(.screenshotComplete)
            } catch {
                self?.showHUD(L("下载失败", "Download failed"))
            }
        }
    }

    private func performSaveAs(liveRecord: ClipboardRecord?) {
        guard activeSavePanel == nil else { return }

        let exportFormat = appState?.settings.imageExportFormat ?? .png
        let spec = saveAsSpec(for: liveRecord, imageFormat: exportFormat)
        let savePanel = NSSavePanel()
        activeSavePanel = savePanel
        savePanel.allowedContentTypes = [spec.contentType]
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        savePanel.nameFieldStringValue = ScreenRecordExporter.exportFileName(
            timestamp: Self.exportTimestamp(),
            pathExtension: spec.pathExtension
        )
        savePanel.directoryURL = ClipboardRecordExport.resolvedDirectory(
            configuredPath: appState?.settings.exportDirectoryPath ?? ""
        )
        savePanel.message = spec.panelMessage

        onBeginModal?()
        let endModal = onEndModal
        var didEndModal = false
        let finishModal: @MainActor () -> Void = {
            guard !didEndModal else { return }
            didEndModal = true
            endModal?()
        }

        savePanel.begin { [weak self] response in
            Task { @MainActor in
                defer { finishModal() }
                if let self, self.activeSavePanel === savePanel {
                    self.activeSavePanel = nil
                }
                guard response == .OK, let destination = savePanel.url else { return }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        switch spec.payload {
                        case let .fileCopy(sourceURL):
                            let data = try Data(contentsOf: sourceURL)
                            try data.write(to: destination, options: [.atomic])
                        case let .transcodedFile(sourceURL, format):
                            let data = try ImageExportEncoder.transcode(from: sourceURL, format: format)
                            try data.write(to: destination, options: [.atomic])
                        case let .data(data):
                            try data.write(to: destination, options: [.atomic])
                        case let .imageData(data, format):
                            let output: Data
                            if format == .png {
                                output = data
                            } else {
                                guard let encoded = ImageExportEncoder.encode(imageData: data, format: format) else {
                                    throw CocoaError(.fileWriteUnknown)
                                }
                                output = encoded
                            }
                            try output.write(to: destination, options: [.atomic])
                        case let .cgImage(cgImage, format):
                            guard let output = ImageExportEncoder.encode(cgImage, format: format) else {
                                throw CocoaError(.fileWriteUnknown)
                            }
                            try output.write(to: destination, options: [.atomic])
                        }
                    }.value
                    self?.showHUD(L("已保存", "Saved"))
                    SoundFeedbackManager.shared.play(.screenshotComplete)
                } catch {
                    self?.showHUD(L("保存失败", "Save failed"))
                }
            }
        }
    }

    private func performOCR(liveRecord: ClipboardRecord?) {
        guard isImageContent && ScreenshotOCRService.isSupported else { return }
        ocrTask?.cancel()
        showHUD(L("正在识别文字…", "Recognizing text…"), autoDismiss: false)

        let sourcePath = fullResolutionImagePath(for: liveRecord)
        let fallbackData = fallbackPNGData
        let fallbackCGImage = imageView.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let preferredLocales = ScreenshotOCRService.defaultPreferredLocales

        ocrTask = Task { @MainActor [weak self] in
            let loadedImage: CGImage? = await Task.detached(priority: .userInitiated) {
                if let sourcePath,
                   FileManager.default.fileExists(atPath: sourcePath),
                   let cg = Self.loadCGImage(from: URL(fileURLWithPath: sourcePath)) {
                    return cg
                }
                if let fallbackData,
                   let cg = Self.loadCGImage(from: fallbackData) {
                    return cg
                }
                return fallbackCGImage
            }.value

            guard let self, !Task.isCancelled else { return }
            guard let cgImage = loadedImage else {
                self.ocrTask = nil
                self.showHUD(L("文字识别失败", "OCR failed"))
                return
            }

            do {
                let result = try await ScreenshotOCRService.recognize(
                    cgImage,
                    preferredLocales: preferredLocales
                )
                guard !Task.isCancelled else { return }
                self.ocrTask = nil
                if result.transcript.isEmpty {
                    self.showHUD(L("未识别到文字", "No text found"))
                } else if ClipboardCoordinator.shared.writeString(
                    result.transcript,
                    policy: .ingestOnce(.text(result.transcript))
                ) {
                    self.showHUD(L("已识别并复制文字", "Text recognized and copied"))
                } else {
                    self.showHUD(L("复制识别文字失败", "Failed to copy recognized text"))
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.ocrTask = nil
                self.showHUD(L("文字识别失败", "OCR failed"))
            }
        }
    }

    private func performToggleFavorite(_ record: ClipboardRecord) {
        guard let appState else { return }
        let willFavorite = !record.isFavorite
        Task { @MainActor [weak self] in
            let ok = await appState.toggleFavorite(record)
            guard let self else { return }
            if ok {
                self.showHUD(willFavorite ? L("已收藏", "Favorited") : L("已取消收藏", "Unfavorited"))
            } else {
                self.showHUD(L("收藏保存失败", "Failed to save favorite"))
            }
        }
    }

    private func performSetMembership(recordID: UUID, groupID: UUID, isMember: Bool) {
        guard let appState else { return }
        Task { @MainActor [weak self] in
            let ok = await appState.setGroupMembership([recordID], groupID: groupID, isMember: isMember)
            guard let self else { return }
            if ok {
                let name = appState.group(id: groupID)?.name ?? L("收藏夹", "Collection")
                self.showHUD(
                    isMember
                        ? L("已加入「\(name)」", "Added to \"\(name)\"")
                        : L("已移出「\(name)」", "Removed from \"\(name)\"")
                )
            } else {
                self.showHUD(L("收藏夹保存失败", "Failed to update collection"))
            }
        }
    }

    private func performDeleteFromHistoryAndClose(_ record: ClipboardRecord) {
        guard let appState else { return }
        if appState.deleteRecord(record) {
            prepareForClose()
            onClose?(true)
        } else {
            showHUD(L("删除失败", "Delete failed"))
        }
    }

    // MARK: - Export Helpers

    private enum SaveAsPayload: @unchecked Sendable {
        case fileCopy(URL)
        case transcodedFile(URL, ImageExportFormat)
        case data(Data)
        case imageData(Data, ImageExportFormat)
        case cgImage(CGImage, ImageExportFormat)
    }

    private struct SaveAsSpec {
        let contentType: UTType
        let pathExtension: String
        let panelMessage: String
        let payload: SaveAsPayload
    }

    private func saveAsSpec(
        for liveRecord: ClipboardRecord?,
        imageFormat: ImageExportFormat
    ) -> SaveAsSpec {
        if let path = fullResolutionImagePath(for: liveRecord),
           FileManager.default.fileExists(atPath: path) {
            let sourceURL = URL(fileURLWithPath: path)
            let ext = sourceURL.pathExtension.lowercased()
            if imageFormat.matches(fileExtension: ext) {
                let (type, normalizedExt): (UTType, String) = if !ext.isEmpty,
                    let resolved = UTType(filenameExtension: ext) {
                    (resolved, ext)
                } else {
                    (imageFormat.contentType, imageFormat.pathExtension)
                }
                return SaveAsSpec(
                    contentType: type,
                    pathExtension: normalizedExt,
                    panelMessage: L("另存图片为 \(normalizedExt.uppercased())", "Save image as \(normalizedExt.uppercased())"),
                    payload: .fileCopy(sourceURL)
                )
            }
            return SaveAsSpec(
                contentType: imageFormat.contentType,
                pathExtension: imageFormat.pathExtension,
                panelMessage: L("另存图片为 \(imageFormat.displayName)", "Save image as \(imageFormat.displayName)"),
                payload: .transcodedFile(sourceURL, imageFormat)
            )
        }
        if let record = liveRecord,
           record.kind != .image,
           let text = record.text ?? record.urlString {
            return SaveAsSpec(
                contentType: .plainText,
                pathExtension: "txt",
                panelMessage: L("另存文本为 TXT", "Save text as TXT"),
                payload: .data(Data(text.utf8))
            )
        }
        if let pngData = fallbackPNGData {
            return SaveAsSpec(
                contentType: imageFormat.contentType,
                pathExtension: imageFormat.pathExtension,
                panelMessage: L("将贴图保存为 \(imageFormat.displayName)", "Save pinned image as \(imageFormat.displayName)"),
                payload: .imageData(pngData, imageFormat)
            )
        }
        if let cgImage = displayCGImage() {
            return SaveAsSpec(
                contentType: imageFormat.contentType,
                pathExtension: imageFormat.pathExtension,
                panelMessage: L("将贴图保存为 \(imageFormat.displayName)", "Save pinned image as \(imageFormat.displayName)"),
                payload: .cgImage(cgImage, imageFormat)
            )
        }
        return SaveAsSpec(
            contentType: imageFormat.contentType,
            pathExtension: imageFormat.pathExtension,
            panelMessage: L("将贴图保存为 \(imageFormat.displayName)", "Save pinned image as \(imageFormat.displayName)"),
            payload: .imageData(Data(), imageFormat)
        )
    }

    private func fullResolutionImagePath(for liveRecord: ClipboardRecord?) -> String? {
        guard let record = liveRecord else { return nil }
        switch record.kind {
        case .image:
            return record.imagePath
        case .file where isImageContent:
            let paths = record.filePaths
            return paths.count == 1 ? paths[0] : nil
        case .file, .text, .link:
            return nil
        }
    }

    private func displayCGImage() -> CGImage? {
        imageView.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private nonisolated static func loadCGImage(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private nonisolated static func loadCGImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static let exportTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private static func exportTimestamp() -> String {
        exportTimestampFormatter.string(from: Date())
    }
}

// MARK: - New Collection Floating Panel

@MainActor
private final class PinNewCollectionWindowController: NSObject, NSWindowDelegate {
    private let panel: PinDialogPanel
    private let onFinished: () -> Void
    private var didFinish = false

    init(
        appState: AppState,
        recordID: UUID,
        defaultName: String,
        anchorFrame: NSRect,
        preferredScreen: NSScreen?,
        onResult: @escaping (String) -> Void,
        onFinished: @escaping () -> Void
    ) {
        self.onFinished = onFinished

        let size = NSSize(width: 400, height: 184)
        let screen = preferredScreen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchorFrame.midX, y: anchorFrame.midY)) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        var origin = NSPoint(
            x: anchorFrame.midX - size.width / 2,
            y: anchorFrame.midY - size.height / 2
        )
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 12), visible.maxX - size.width - 12)
            origin.y = min(max(origin.y, visible.minY + 12), visible.maxY - size.height - 12)
        }

        panel = PinDialogPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onCancel = { [weak self] in
            self?.dismiss()
        }

        let rootView = PinNewCollectionSheetView(
            appState: appState,
            recordID: recordID,
            initialName: defaultName,
            initialColorIndex: appState.nextGroupColorIndex,
            onCompleted: { [weak self] message in
                self?.dismiss()
                onResult(message)
            },
            onCancel: { [weak self] in
                self?.dismiss()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        panel.orderOut(nil)
        panel.close()
        finishIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        finishIfNeeded()
    }

    private func finishIfNeeded() {
        guard !didFinish else { return }
        didFinish = true
        onFinished()
    }
}

@MainActor
private final class PinDialogPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }
}

private struct PinNewCollectionSheetView: View {
    @ObservedObject var appState: AppState
    let recordID: UUID
    let onCompleted: (String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var colorIndex: Int
    @State private var collects = false
    @State private var isSubmitting = false

    init(
        appState: AppState,
        recordID: UUID,
        initialName: String,
        initialColorIndex: Int,
        onCompleted: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.appState = appState
        self.recordID = recordID
        self.onCompleted = onCompleted
        self.onCancel = onCancel
        _name = State(initialValue: initialName)
        _colorIndex = State(initialValue: initialColorIndex)
    }

    var body: some View {
        GroupEditorForm(
            isNew: true,
            recordCount: 1,
            name: $name,
            colorIndex: $colorIndex,
            collects: $collects,
            onConfirm: submit,
            onCancel: onCancel
        )
        .disabled(isSubmitting)
        .clipShape(PanelChromeShape(role: .card, corner: PanelDesign.cardRadius))
        .overlay(
            PanelChromeShape(role: .card, corner: PanelDesign.cardRadius)
                .strokeBorder(PanelDesign.hairline, lineWidth: 1)
        )
        .appColorScheme()
    }

    private func submit() {
        guard !isSubmitting else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSubmitting = true
        let selectedColor = colorIndex
        let shouldCollect = collects
        Task { @MainActor in
            if let group = await appState.createGroup(
                name: trimmed,
                colorIndex: selectedColor,
                recordIDs: [recordID],
                startCollecting: shouldCollect
            ) {
                onCompleted(L("已加入「\(group.name)」", "Added to \"\(group.name)\""))
            } else {
                isSubmitting = false
                onCompleted(L("收藏夹保存失败", "Failed to save collection"))
            }
        }
    }
}

// MARK: - Views

@MainActor
private final class PinFeedbackHUDView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let horizontalPadding: CGFloat = 12
    private let verticalPadding: CGFloat = 5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        isHidden = true
        alphaValue = 0

        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    func setMessage(_ text: String) {
        label.stringValue = text
    }

    func preferredSize(maxWidth: CGFloat) -> NSSize {
        let textSize = label.intrinsicContentSize
        let width = min(maxWidth, ceil(textSize.width) + horizontalPadding * 2)
        let height = ceil(textSize.height) + verticalPadding * 2
        return NSSize(width: max(44, width), height: max(22, height))
    }
}

@MainActor
private final class NonHitTestImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One-click close without first activating the pin window.
@MainActor
private final class PinCloseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class PinnedBorderView: NSView {
    var emphasized = false {
        didSet {
            guard oldValue != emphasized else { return }
            needsDisplay = true
        }
    }
    var isClickThrough = false {
        didSet {
            guard oldValue != isClickThrough else { return }
            needsDisplay = true
        }
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let accent = PanelDesign.nsAccent
        if emphasized {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            path.lineWidth = 2
            if isClickThrough {
                path.setLineDash([6, 4], count: 2, phase: 0)
            }
            accent.setStroke()
            path.stroke()
            let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            outer.lineWidth = 3
            accent.withAlphaComponent(0.28).setStroke()
            outer.stroke()
        } else if isClickThrough {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            path.lineWidth = 1.5
            path.setLineDash([5, 4], count: 2, phase: 0)
            accent.withAlphaComponent(0.65).setStroke()
            path.stroke()
        }
    }
}

@MainActor
private final class PinnedScreenshotContentView: NSView {
    var onMouseDown: ((NSEvent) -> Void)?
    var onRightMouseDown: ((NSEvent) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    /// Return `true` when the scroll event was consumed (e.g. zoom).
    var onScrollWheel: ((NSEvent) -> Bool)?
    /// Return `true` when the pinch/magnify gesture was consumed.
    var onMagnify: ((NSEvent) -> Bool)?
    /// Return `true` when the two-finger double-tap smart magnify gesture was consumed.
    var onSmartMagnify: ((NSEvent) -> Bool)?
    var closeButtonFrameProvider: (() -> NSRect?)?
    /// Image rect inside the padded container (excludes shadow gutter).
    var interactiveBoundsProvider: (() -> NSRect)?
    private(set) var isHovering = false
    private var tracking: NSTrackingArea?
    private var lastTrackingRect: NSRect = .null

    override var isOpaque: Bool { false }

    private var interactiveBounds: NSRect {
        interactiveBoundsProvider?() ?? bounds
    }

    /// Inactive / non-key pins must receive the first press so drag starts immediately
    /// (otherwise AppKit only activates the window and discards the mouse-down).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let closeFrame = closeButtonFrameProvider?(),
           closeFrame.contains(point),
           let close = subviews.first(where: { $0 is NSButton && !$0.isHidden }) {
            return close
        }
        return interactiveBounds.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        let rect = interactiveBounds
        if tracking != nil, rect == lastTrackingRect {
            return
        }
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: rect,
            options: [.activeAlways, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
        lastTrackingRect = rect
    }

    override func cursorUpdate(with event: NSEvent) {
        if isHovering { NSCursor.openHand.set() }
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightMouseDown?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScrollWheel?(event) == true {
            return
        }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if onMagnify?(event) == true {
            return
        }
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        if onSmartMagnify?(event) == true {
            return
        }
        super.smartMagnify(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        onHoverChanged?(true)
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        onHoverChanged?(false)
        NSCursor.arrow.set()
    }

    override var mouseDownCanMoveWindow: Bool { false }
}

private extension NSPoint {
    func offsetting(by delta: CGFloat) -> NSPoint {
        NSPoint(x: x + delta, y: y + delta)
    }
}
