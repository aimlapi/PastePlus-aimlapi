import AppKit
import ApplicationServices
import PastePlusCore
import CoreGraphics
import CoreVideo
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

enum CaptureInteractionState {
    case idle
    case selecting
    case annotating
    case scrollingCapture
    case exporting
}

private struct ScreenshotDisplaySnapshot: @unchecked Sendable {
    let displayID: CGDirectDisplayID
    let displayUUID: String?
    let frame: CGRect
    let backingScaleFactor: CGFloat
    let cgImage: CGImage
    let previewImage: NSImage
    var mosaicPreviewImage: NSImage?
}

private struct ScreenshotRenderSnapshot: @unchecked Sendable {
    let source: CGImage
    let screenFrame: CGRect
    let displaySources: [ScreenshotRenderer.DisplaySource]
    let selection: ScreenshotRect
    let annotations: [ScreenshotAnnotation]
    let style: ScreenshotStyle
}

private struct ScreenshotStoredImage: @unchecked Sendable {
    let image: CGImage?
}

private struct PinRenderResult: @unchecked Sendable {
    let data: Data
    let baseImage: CGImage
}

private struct ScreenshotWindowCandidate: Sendable {
    let windowID: CGWindowID
    let rect: ScreenshotRect
    let unclippedRect: ScreenshotRect
    let processID: pid_t
}

private struct SendableSCWindow: @unchecked Sendable {
    let window: SCWindow
}

private struct CapturedOccludedWindowSlice: @unchecked Sendable {
    let displayID: CGDirectDisplayID
    let cgImage: CGImage
    let appKitRect: ScreenshotRect
}

private struct CapturedOccludedWindowImage: @unchecked Sendable {
    let windowID: CGWindowID
    let slices: [CapturedOccludedWindowSlice]
}

struct ScreenshotOccludedWindowPreview: @unchecked Sendable, Equatable {
    struct Slice: @unchecked Sendable, Equatable {
        let displayID: CGDirectDisplayID
        let cgImage: CGImage
        let previewImage: NSImage
        let appKitRect: ScreenshotRect

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.displayID == rhs.displayID
                && lhs.cgImage === rhs.cgImage
                && lhs.appKitRect == rhs.appKitRect
        }
    }

    let windowID: CGWindowID
    let slicesByDisplayID: [CGDirectDisplayID: Slice]

    func slice(for displayID: CGDirectDisplayID) -> Slice? {
        slicesByDisplayID[displayID]
    }
}

/// Isolated hover presentation state for the `.selecting` phase so 60–120 Hz
/// snap updates and spring morphs never invalidate `ScreenshotOverlayView`'s
/// full-screen background `Image` or annotation chrome.
@MainActor
final class ScreenshotHoverState: ObservableObject {
    private var morph = ScreenshotSnapMorph()
    private var settleFallbackTask: Task<Void, Never>?
    private var reduceMotion = false

    @Published private(set) var snapTarget: ScreenshotHoverTarget?
    @Published private(set) var snapLevelHint: String?
    @Published private(set) var occludedPreview: ScreenshotOccludedWindowPreview?
    @Published private(set) var isAnimating = false

    func setReduceMotion(_ value: Bool) {
        guard reduceMotion != value else { return }
        reduceMotion = value
        if value, let target = snapTarget {
            settleFallbackTask?.cancel()
            settleFallbackTask = nil
            morph.setTarget(target, at: ProcessInfo.processInfo.systemUptime, reduceMotion: true)
            if isAnimating {
                isAnimating = false
            }
        }
    }

    func setSnapTarget(_ target: ScreenshotHoverTarget?) {
        guard snapTarget != target else { return }
        snapTarget = target
        settleFallbackTask?.cancel()
        settleFallbackTask = nil

        guard let target else {
            morph.reset()
            if isAnimating {
                isAnimating = false
            }
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        morph.setTarget(target, at: now, reduceMotion: reduceMotion)
        if morph.evaluate(at: now)?.settled ?? true {
            if isAnimating {
                isAnimating = false
            }
            return
        }

        if !isAnimating {
            isAnimating = true
        }
        let fallbackDelay = UInt64((ScreenshotSnapMorph.maximumSettleDuration + 0.02) * 1_000_000_000)
        settleFallbackTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: fallbackDelay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.settleFallbackTask = nil
            if self.isAnimating {
                self.isAnimating = false
            }
        }
    }

    func setSnapLevelHint(_ hint: String?) {
        guard snapLevelHint != hint else { return }
        snapLevelHint = hint
    }

    func setOccludedPreview(_ preview: ScreenshotOccludedWindowPreview?) {
        guard occludedPreview != preview else { return }
        occludedPreview = preview
    }

    func sample() -> ScreenshotSnapMorph.Sample? {
        morph.evaluate(at: ProcessInfo.processInfo.systemUptime)
    }

    /// Stops `TimelineView(.animation)` on the next MainActor turn as soon as
    /// `morph.evaluate` reports `settled == true`.
    func notifySettledIfNeeded() {
        guard isAnimating else { return }
        settleFallbackTask?.cancel()
        settleFallbackTask = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.isAnimating,
               self.morph.evaluate(at: ProcessInfo.processInfo.systemUptime)?.settled ?? true {
                self.isAnimating = false
            }
        }
    }

    func reset() {
        settleFallbackTask?.cancel()
        settleFallbackTask = nil
        morph.reset()
        if snapTarget != nil {
            snapTarget = nil
        }
        if snapLevelHint != nil {
            snapLevelHint = nil
        }
        if occludedPreview != nil {
            occludedPreview = nil
        }
        if isAnimating {
            isAnimating = false
        }
    }
}

/// Isolated drag-selection state so 60–120 Hz marquee drags do not invalidate
/// `ScreenshotOverlayView`'s full-screen background `Image`.
@MainActor
final class ScreenshotSelectionDragState: ObservableObject {
    @Published var draftSelection: ScreenshotRect?
}

/// Isolated annotation interaction state so 60–120 Hz hover target updates and
/// live stroke drags do not invalidate `ScreenshotOverlayView`'s toolbar, shadow, or background `Image`.
@MainActor
final class ScreenshotAnnotationInteractionState: ObservableObject {
    @Published var hoverTarget: ScreenshotCaptureController.HoverTarget = .none
    @Published var draftAnnotation: ScreenshotAnnotation?
    @Published var isToolbarDimmedForInteraction = false
}

/// Isolated eyedropper state so 60–120 Hz loupe updates only re-render the color-pick HUD.
@MainActor
final class ScreenshotColorPickerState: ObservableObject {
    @Published var pickedPreview: PickedColor?
    @Published var pickedFormat: PickedColorFormat = .hex
    @Published var pickPointerLocation: CGPoint = .zero
    @Published var pickLoupePixels: [PickedColor] = []
}

@MainActor
final class ScreenshotCaptureController: ObservableObject {
    typealias Phase = CaptureInteractionState

    enum HoverTarget: Equatable {
        case none
        case selection
        case resize(ScreenshotResizeHandle)
        case annotation(UUID)
    }

    private enum DragSession {
        case selectingRegion(start: (x: Double, y: Double))
        case drawingAnnotation(start: (x: Double, y: Double))
        /// 画笔笔迹，点存在 `penStroke` 里。
        case drawingPen
        /// 荧光笔自由手绘笔迹（支持 Shift 吸附为水平/竖直条）。
        case drawingHighlighterFreehand(start: (x: Double, y: Double))
        /// 单击放置步骤序号圆章。
        case placingStepStamp
        /// 矢量橡皮擦连续拖动：整个过程只产生一次撤销记录。
        case erasingVector(
            snapshotBefore: [ScreenshotAnnotation],
            lastScreenPoint: (x: Double, y: Double),
            didMutate: Bool
        )
        /// 还原涂抹橡皮擦：笔迹作为 `.eraser` 图层存入 `annotations`。
        case drawingRestoreMask
        case movingSelection(origin: ScreenshotRect, start: (x: Double, y: Double))
        case resizingSelection(
            origin: ScreenshotRect,
            annotations: [ScreenshotAnnotation],
            handle: ScreenshotResizeHandle
        )
        case movingAnnotation(id: UUID, origin: ScreenshotAnnotation, start: (x: Double, y: Double))
    }

    /// 文字草稿只在提交时写回；编辑取消时保留原标注。
    struct TextDraft: Equatable {
        let id = UUID()
        var annotationID: UUID?
        var anchorX: Double
        var anchorY: Double
        var text: String
        var color: ScreenshotAnnotationColor = .default
        var sequenceNumber: Int?
        var fontSizeNormalized: Double = ScreenshotStyle.defaultTextFontNormalized
    }

    #if PASTEPLUS_DEBUG_TOOLS
    /// 调试版 `--allow-self-snap`：允许窗口吸附到 PastePlus 自己的面板，方便截产品界面。
    var allowSelfSnap = false
    /// 控制通道打开的演示会话；真实截图会换新的 `captureSessionID`，两者不再相等。
    private var demoCaptureSessionID: UUID?
    var isDemoSessionActive: Bool {
        demoCaptureSessionID != nil && demoCaptureSessionID == captureSessionID
    }
    #else
    private var allowSelfSnap: Bool { false }
    #endif

    @Published private(set) var phase: Phase = .idle
    /// 覆盖层出现的时刻，仅用于会话结束日志里的时长。
    private var sessionBeganAt: CFAbsoluteTime?
    /// 工具栏及 AI 浮窗实际屏幕区域，避免边缘布局被误判为截图画布。
    var annotationToolbarFrame: CGRect = .zero
    var annotationToolbarDragHandleFrame: CGRect = .zero
    var framingPopoverFrame: CGRect = .zero
    var agentQuickBubbleFrame: CGRect = .zero
    var agentDockFrame: CGRect = .zero
    var agentWorkingBadgeFrame: CGRect = .zero
    @Published var toolbarManualCenter: CGPoint?
    private(set) var isDraggingToolbar = false
    @Published var annotationTool: ScreenshotAnnotationKind = .rectangle
    /// 用户上次手动选择的工具，随截图样式持久化。双击文字进入编辑等临时切换不算。
    private var rememberedAnnotationTool: ScreenshotAnnotationKind = .rectangle
    /// Continuous stroke width (normalized to selection short side). Slider-driven.
    @Published var strokeWidthNormalized: Double = ScreenshotStyle.defaultStrokeWidthNormalized
    /// Continuous text font size (normalized to selection short side).
    @Published var textFontNormalized: Double = ScreenshotStyle.defaultTextFontNormalized
    /// Shared mosaic block size for the current screenshot, in screen points.
    @Published var mosaicBlockSize: Double = ScreenshotStyle.defaultMosaicBlockSize
    @Published private(set) var mosaicPreviewImage: NSImage?
    @Published private(set) var screenPreviewImage: NSImage?
    /// Active stroke / text color for new annotations.
    @Published var annotationColor: ScreenshotAnnotationColor = .default
    /// 最近一次在色盘里选的颜色，作为色板最后一格保留。
    @Published private(set) var customAnnotationColor: ScreenshotAnnotationColor?

    /// 色板：6 个预设色 + 色盘选过的颜色（只留最后一次）。
    var annotationColorSwatches: [ScreenshotAnnotationColor] {
        ScreenshotAnnotationColor.presets + [customAnnotationColor].compactMap { $0 }.filter { !$0.isPreset }
    }
    /// 新建文字是否带编号，随截图样式持久化。
    @Published var numberedTextEnabled = false
    /// 新建箭头是否带弧度，随截图样式持久化。
    @Published var arrowCurved = false
    /// 新建直线的线型，随截图样式持久化。
    @Published var lineStyle: ScreenshotLineStyle = .solid
    /// 新建矩形的圆角（屏幕点），随截图样式持久化。
    @Published var rectangleCornerRadius: Double = 0
    /// 荧光笔绘制模式（手绘 / 矩形）。
    @Published var highlighterStyle: ScreenshotHighlighterStyle = .freehand
    /// 荧光笔不透明度（0.2…0.7）。
    @Published var highlighterOpacity: Double = ScreenshotStyle.defaultHighlighterOpacity
    /// 橡皮擦模式（整条擦除 / 还原涂抹）。
    @Published var eraserMode: ScreenshotEraserMode = .vector
    @Published var annotations: [ScreenshotAnnotation] = [] {
        didSet {
            if let selectedAnnotationID, !annotations.contains(where: { $0.id == selectedAnnotationID }) {
                self.selectedAnnotationID = nil
            }
        }
    }
    /// 当前可用删除键操作的标注，新建和单击均可选中。
    @Published private(set) var selectedAnnotationID: UUID? {
        didSet { annotationSelectionFeedbackID = nil }
    }
    /// 仅单击已有标注时刷新，避免新建或提交文字触发呼吸。
    @Published private(set) var annotationSelectionFeedbackID: UUID?
    /// Isolated observable state for `.selecting` hover highlight & morph.
    let hoverState = ScreenshotHoverState()
    /// Isolated observable state for drag-selection marquee.
    let selectionDragState = ScreenshotSelectionDragState()
    /// Isolated observable state for `.annotating` hover & live draft strokes.
    let annotationInteractionState = ScreenshotAnnotationInteractionState()
    /// Isolated observable state for eyedropper loupe & HUD.
    let colorPickerState = ScreenshotColorPickerState()
    var hoverWindow: ScreenshotRect?
    /// Accessibility element under the pointer while choosing a region.
    var hoverUIElement: ScreenshotRect?
    /// Active hover snap target (element → window → fullScreen) shown in the overlay.
    var hoverSnapTarget: ScreenshotHoverTarget? {
        get { hoverState.snapTarget }
        set {
            hoverState.setSnapTarget(newValue)
            syncOccludedHoverPreview(for: newValue)
        }
    }
    /// Transient pill label shown while stepping snap hierarchy via scroll wheel.
    var hoverSnapLevelHint: String? {
        get { hoverState.snapLevelHint }
        set { hoverState.setSnapLevelHint(newValue) }
    }
    @Published var selection: ScreenshotRect?
    var draftSelection: ScreenshotRect? {
        get { selectionDragState.draftSelection }
        set { selectionDragState.draftSelection = newValue }
    }
    var draftAnnotation: ScreenshotAnnotation? {
        get { annotationInteractionState.draftAnnotation }
        set { annotationInteractionState.draftAnnotation = newValue }
    }
    @Published var textDraft: TextDraft?
    var hoverTarget: HoverTarget {
        get { annotationInteractionState.hoverTarget }
        set {
            if annotationInteractionState.hoverTarget != newValue {
                annotationInteractionState.hoverTarget = newValue
            }
        }
    }
    @Published var isDraggingMove = false
    @Published private(set) var isDragging = false
    @Published var statusMessage: String?

    enum ScreenshotTranslationDisplayMode: Equatable {
        case text
        case inPlaceImage
    }

    // OCR / Live Text
    @Published private(set) var isOCRPresented = false
    @Published var isAgentDockPresented = false
    /// 用户手动拖动 ⌘K 助手浮窗后的左上角位置（画布局部坐标）；新一轮截图时重置。
    @Published var agentDockManualOrigin: CGPoint?
    /// 当前截图会话共享的 AI 助手状态（悬停快捷指令与对话浮窗共用同一运行态与历史）。
    let agentSession = ScreenshotAgentSessionState()
    @Published private(set) var ocrState: ScreenshotOCRState = .idle
    @Published private(set) var ocrResult: ScreenshotOCRResult?
    @Published private(set) var translationRequest: ScreenshotTranslationRequest?
    @Published private(set) var translationResult: ScreenshotTranslationResult?
    @Published private(set) var translationState: ScreenshotTranslationState = .idle
    @Published private(set) var shouldAutoTranslateAfterOCR = false
    @Published var translationDisplayMode: ScreenshotTranslationDisplayMode = .text
    @Published private(set) var translatedOverlayImage: NSImage?
    @Published private(set) var translatedOverlayPNGData: Data?
    @Published private(set) var isRenderingTranslatedOverlay = false
    @Published private(set) var hasStructuredOCRTable = false

    // Live export style fields (published individually so slider edits cannot desync nested structs).
    @Published var liveCornerRadius: Double = 0
    @Published var liveShadowEnabled: Bool = false
    @Published var liveShadowBlur: Double = 18
    @Published var liveContentPadding: Double = 24
    @Published var liveBackdropPreset: ScreenshotBackdropPreset = .none
    @Published var liveWindowChrome: ScreenshotWindowChrome = .none
    @Published var liveCardBorderEnabled: Bool = false
    @Published var liveBackdropAspectRatio: ScreenshotBackdropAspectRatio = .adaptive
    @Published var isFramingPopoverPresented: Bool = false
    @Published private(set) var liveAutoBackdropStops: ScreenshotBackdropGradientStops?
    @Published private(set) var framingDefaultSavedFeedback: Bool = false
    private var autoBackdropTask: Task<Void, Never>?
    private var framingSavedFeedbackTask: Task<Void, Never>?

    // Eyedropper
    @Published var isPickingColor = false
    var pickedPreview: PickedColor? {
        get { colorPickerState.pickedPreview }
        set { colorPickerState.pickedPreview = newValue }
    }
    var pickedFormat: PickedColorFormat {
        get { colorPickerState.pickedFormat }
        set { colorPickerState.pickedFormat = newValue }
    }
    /// Screen-point location of the pointer while picking (for HUD placement).
    var pickPointerLocation: CGPoint {
        get { colorPickerState.pickPointerLocation }
        set { colorPickerState.pickPointerLocation = newValue }
    }
    /// Row-major `(2 * pickLoupeRadius + 1)^2` neighborhood around the sampled pixel.
    var pickLoupePixels: [PickedColor] {
        get { colorPickerState.pickLoupePixels }
        set { colorPickerState.pickLoupePixels = newValue }
    }
    static let pickLoupeRadius = 4
    var pickLoupeSide: Int { Self.pickLoupeRadius * 2 + 1 }

    // Region recording setup (active recording runs independently in `ScreenRecordController`).
    @Published var showRecordPopover = false
    @Published var recordDraft = ScreenRecordSettings.default
    @Published private(set) var isRecordingActive = false

    private var isScreenshotPhaseBlockingGlobalActions: Bool {
        switch phase {
        case .exporting, .scrollingCapture:
            return true
        case .idle, .selecting, .annotating:
            return false
        }
    }

    /// Global panels & new screenshots stay available throughout active screen recording;
    /// they are blocked only during scrolling capture, screenshot export, or an open save dialog.
    var blocksGlobalPanelActions: Bool {
        ScreenRecordConcurrencyPolicy.blocksGlobalPanelActions(
            screenshotPhaseIsBlocking: isScreenshotPhaseBlockingGlobalActions,
            hasScreenshotSavePanel: activeSavePanel != nil,
            hasRecordingSavePanel: screenRecordController?.hasActiveSavePanel == true
        )
    }

    var blocksScreenshotStart: Bool {
        ScreenRecordConcurrencyPolicy.blocksScreenshotStart(
            screenshotPhaseIsBlocking: isScreenshotPhaseBlockingGlobalActions,
            hasScreenshotSavePanel: activeSavePanel != nil,
            hasRecordingSavePanel: screenRecordController?.hasActiveSavePanel == true
        )
    }

    /// After a successful long-capture, the session source is a stitched image (not a live screen freeze).
    @Published private(set) var isLongImageSession = false
    /// When re-editing an existing pin's vector annotations.
    @Published private(set) var isEditingPin = false
    @Published private(set) var editingBasePreviewImage: NSImage?
    private var editingPinID: UUID?
    private var editingBaseCGImage: CGImage?
    @Published private(set) var scrollStripCount = 0
    @Published private(set) var scrollEstimatedHeight = 0
    @Published private(set) var scrollStatusHint: String?
    /// Complete stitched image at thumbnail resolution; its height grows with captured content.
    @Published private(set) var scrollComposePreviewImage: NSImage?

    @Published private(set) var displaySnapshotRevision: UInt64 = 0
    private(set) var screenImage: CGImage?
    private(set) var screenFrame: CGRect = .zero
    private var displaySnapshots: [ScreenshotDisplaySnapshot] = []
    private var baselineDisplaySnapshots: [ScreenshotDisplaySnapshot] = []
    private var occludedWindowCache: [CGWindowID: ScreenshotOccludedWindowPreview] = [:]
    private var occludedWindowTasks: [CGWindowID: Task<CapturedOccludedWindowImage?, Never>] = [:]
    private var shareableWindowsTask: Task<SendableShareableSnapshot, Never>?
    private var lockedOccludedWindowID: CGWindowID?
    private(set) var windows: [ScreenshotRect] = []
    private var baselineScreenImage: CGImage?
    private var baselineScreenFrame: CGRect = .zero
    private var baselineDisplayUUID: String?
    private var currentDisplayUUID: String?
    /// 当前截图屏幕的分辨率键，粗细与字号按此分别记住。
    private var toolSizeDisplayKey: String?
    private var toolSizesByDisplay: [String: ScreenshotToolSizes] = [:]
    /// 绘制中的最后指针位置，Shift 按下或松开时据此刷新直线草稿。
    private var lastDrawingPoint: NSPoint?
    /// 正在绘制的画笔笔迹（归一化坐标）。
    private var penStroke: [ScreenshotPoint] = []
    /// 荧光笔手绘原始笔迹（切换 Shift 时可还原自由手绘）。
    private var highlighterRawPoints: [ScreenshotPoint] = []
    /// 最近一次采进笔迹的屏幕点，用于过滤过密的采样。
    private var lastPenScreenPoint: (x: Double, y: Double)?
    private var windowCandidates: [ScreenshotWindowCandidate] = []
    private var activeRegionEntryID: String?
    private var snapshotRestoreID = UUID()
    private var isRestoringSnapshot = false
    private var pendingSnapshotImages: [String: CGImage] = [:]
    private weak var screenRecordController: ScreenRecordController?
    private var modalOverlaySuspensionDepth = 0
    private var scrollingSession: ScrollingCaptureSession?
    private var scrollingSessionID = UUID()
    /// Snapshot restored when long-capture is cancelled or fails.
    private var preScrollScreenImage: CGImage?
    private var preScrollScreenFrame: CGRect = .zero
    private var preScrollSelection: ScreenshotRect?
    private var preScrollAnnotations: [ScreenshotAnnotation] = []
    private var preScrollPreviewImage: NSImage?
    private var preScrollIsLongImageSession = false
    private var scrollPreviewPanel: NSPanel?
    private var scrollPreviewHostingView: NSView?
    /// Compact floating HUD while scrolling capture is active.
    private var recordHUDPanel: NSPanel?
    private var recordHUDHostingView: NSView?
    /// Opaque, draggable settings window shown before recording starts.
    private var recordSettingsPanel: NSPanel?
    /// Click-through border around the scrolling capture region.
    private var recordFramePanel: NSPanel?
    private var imageRenderTask: Task<Void, Never>?
    private var savePrerenderTask: Task<Data?, Never>?
    private var ocrTask: Task<Void, Never>?
    private var translationTask: Task<Void, Never>?
    private var translationRenderTask: Task<Void, Never>?
    private var structuredOCRTask: Task<Void, Never>?
    private var agentDockTask: Task<Void, Never>?
    private var cachedStructuredOCRBlocks: (sessionID: UUID, selection: ScreenshotRect, blocks: [StructuredOCRBlock])?
    private var translatedOverlayCGImage: CGImage?
    private(set) var captureSessionID = UUID()
    /// Single-flight state coalescing repeated screenshot triggers while capture is in progress.
    private var captureFlight = ScreenshotCaptureFlightState()
    private var captureTask: Task<Void, Never>?
    private var ocrRequestID = UUID()
    private var ocrSelection: ScreenshotRect?
    private var pendingPostSelectionAction: ScreenshotCapturePostSelectionAction = .none
    private var activeQuickPreset: ScreenshotQuickPreset?
    private var directFeedbackHUDPanel: NSPanel?
    private var directFeedbackHUDTask: Task<Void, Never>?
    private var translationPreviousPanelLevel: NSWindow.Level?
    /// Session cursor into `recentScreenshotRegions` (`-1` = not applied yet).
    private var regionHistoryIndex: Int = -1

    /// Live style for overlay preview + export — always rebuilt from live fields.
    var sessionStyle: ScreenshotStyle {
        get { currentSessionStyle }
        set { applySessionStyle(newValue) }
    }

    var exportStyle: ScreenshotStyle { sessionStyle }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isEditingText: Bool { textDraft != nil || isAgentDockPresented }
    var isTextTool: Bool { annotationTool == .text }
    var isMosaicTool: Bool { annotationTool == .mosaic }
    var isHighlighterTool: Bool { annotationTool == .highlighter }
    var isEraserTool: Bool { annotationTool == .eraser }
    var isStepStampTool: Bool { annotationTool == .stepStamp }
    var resolvedTranslationProvider: ScreenshotTranslationProviderKind? {
        ScreenshotTranslationProviderResolver.resolve(settings: appState?.settings ?? AppSettings())
    }
    var isTranslationAvailable: Bool {
        resolvedTranslationProvider != nil
    }
    var canRenderTranslatedOverlay: Bool {
        guard let result = translationResult,
              result.scope == .fullTranscript,
              !result.segments.isEmpty else {
            return false
        }
        return true
    }
    var isTranslationInProgress: Bool {
        translationState.isInProgress
    }
    var isTranslateSessionActive: Bool {
        guard isOCRPresented else { return false }
        if shouldAutoTranslateAfterOCR { return true }
        switch translationState {
        case .recognizingText, .translating, .ready:
            return true
        case .idle, .failed:
            return false
        }
    }
    private func assignedHotKeyDisplay(_ keyPath: KeyPath<AppSettings, HotKey>, fallback: HotKey) -> String? {
        let key = appState?.settings[keyPath: keyPath] ?? fallback
        return key.isAssigned ? key.displayString : nil
    }

    var pinHotKeyDisplay: String? { assignedHotKeyDisplay(\.pinHotKey, fallback: .pinDefault) }
    var copyHotKeyDisplay: String? { assignedHotKeyDisplay(\.copyHotKey, fallback: .copyDefault) }
    var saveHotKeyDisplay: String? { assignedHotKeyDisplay(\.screenshotSaveHotKey, fallback: .screenshotSaveDefault) }
    var longCaptureHotKeyDisplay: String? {
        assignedHotKeyDisplay(\.screenshotLongCaptureHotKey, fallback: .screenshotLongCaptureDefault)
    }
    var ocrHotKeyDisplay: String? { assignedHotKeyDisplay(\.screenshotOCRHotKey, fallback: .screenshotOCRDefault) }
    var translateHotKeyDisplay: String? {
        assignedHotKeyDisplay(\.screenshotTranslateHotKey, fallback: .screenshotTranslateDefault)
    }
    var recordHotKeyDisplay: String? { assignedHotKeyDisplay(\.screenshotRecordHotKey, fallback: .screenshotRecordDefault) }
    var colorPickerHotKeyDisplay: String? {
        assignedHotKeyDisplay(\.screenshotColorPickerHotKey, fallback: .screenshotColorPickerDefault)
    }

    /// 十字准星中心就是采样点。旧取色器把左上角 Y 坐标直接当作
    /// AppKit（左下角原点）的热点，实际采样点会偏离尖端约 14pt。
    private static let eyedropperCursor: NSCursor = {
        let extent: CGFloat = 17
        let mid: CGFloat = 8
        let img = NSImage(size: NSSize(width: extent, height: extent))
        img.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: NSSize(width: extent, height: extent)).fill()

        func drawCross(color: NSColor, width: CGFloat, gap: CGFloat) {
            color.setStroke()
            let path = NSBezierPath()
            path.lineWidth = width
            path.lineCapStyle = .square
            path.move(to: NSPoint(x: 1, y: mid))
            path.line(to: NSPoint(x: mid - gap, y: mid))
            path.move(to: NSPoint(x: mid + gap, y: mid))
            path.line(to: NSPoint(x: extent - 1, y: mid))
            path.move(to: NSPoint(x: mid, y: 1))
            path.line(to: NSPoint(x: mid, y: mid - gap))
            path.move(to: NSPoint(x: mid, y: mid + gap))
            path.line(to: NSPoint(x: mid, y: extent - 1))
            path.stroke()
        }

        drawCross(color: NSColor.white.withAlphaComponent(0.95), width: 3, gap: 2.5)
        drawCross(color: NSColor.black, width: 1, gap: 2.5)
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: mid, y: mid))
    }()

    private static let northwestSoutheastResizeCursor: NSCursor = {
        if #available(macOS 15.0, *) {
            return NSCursor.frameResize(position: .topLeft, directions: .all)
        }
        return diagonalResizeCursor(symbolName: "arrow.up.left.and.arrow.down.right")
    }()
    private static let northeastSouthwestResizeCursor: NSCursor = {
        if #available(macOS 15.0, *) {
            return NSCursor.frameResize(position: .topRight, directions: .all)
        }
        return diagonalResizeCursor(symbolName: "arrow.up.right.and.arrow.down.left")
    }()

    private static func diagonalResizeCursor(symbolName: String) -> NSCursor {
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: L("调整截图选区", "Resize screenshot selection")) else {
            return .crosshair
        }
        let extent: CGFloat = 18
        let canvasSize = NSSize(width: extent, height: extent)
        let haloConfig = NSImage.SymbolConfiguration(pointSize: 15, weight: .bold)
            .applying(.init(paletteColors: [NSColor.white.withAlphaComponent(0.95)]))
        let coreConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [NSColor.black]))

        let image = NSImage(size: canvasSize)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: canvasSize).fill()
        if let halo = symbol.withSymbolConfiguration(haloConfig) {
            let haloSize = halo.size
            let haloRect = NSRect(
                x: (extent - haloSize.width) / 2,
                y: (extent - haloSize.height) / 2,
                width: haloSize.width,
                height: haloSize.height
            )
            halo.draw(in: haloRect, from: .zero, operation: .sourceOver, fraction: 1)
        }
        if let core = symbol.withSymbolConfiguration(coreConfig) {
            let coreSize = core.size
            let coreRect = NSRect(
                x: (extent - coreSize.width) / 2,
                y: (extent - coreSize.height) / 2,
                width: coreSize.width,
                height: coreSize.height
            )
            core.draw(in: coreRect, from: .zero, operation: .sourceOver, fraction: 1)
        }
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }

    static let strokeWidthRange: ClosedRange<Double> = ScreenshotStyle.strokeWidthRange
    static let textFontRange: ClosedRange<Double> = ScreenshotStyle.textFontRange
    static let mosaicBlockSizeRange: ClosedRange<Double> = ScreenshotStyle.mosaicBlockSizeRange
    static let cornerRadiusRange: ClosedRange<Double> = 0...120
    static let rectangleCornerRadiusRange: ClosedRange<Double> = ScreenshotStyle.rectangleCornerRadiusRange
    static let highlighterOpacityRange: ClosedRange<Double> = ScreenshotStyle.highlighterOpacityRange
    static let contentPaddingRange: ClosedRange<Double> = 0...120
    static let defaultTextFontNormalized: Double = ScreenshotStyle.defaultTextFontNormalized
    private var configuredElementSnapDelayMilliseconds: Int {
        ScreenshotStyle.clampedElementSnapDelayMilliseconds(
            appState?.settings.screenshotStyle.elementSnapDelayMilliseconds
                ?? ScreenshotStyle.defaultElementSnapDelayMilliseconds
        )
    }
    private var elementSnapDelayNanoseconds: UInt64 {
        UInt64(configuredElementSnapDelayMilliseconds) * 1_000_000
    }
    private static let uiElementMovementThreshold: Double = 3
    private static let uiElementScrollLockedMovementThreshold: Double = 10
    private static let scrollHintHideDelayNanoseconds: UInt64 = 1_500_000_000
    /// Leading-edge / latest-wins coalescing window when `elementSnapDelayMilliseconds == 0`.
    private static let uiElementCoalesceIntervalNanoseconds: UInt64 = 20_000_000
    /// Progressive zero-delay wake retries (300 ms → 800 ms → 1800 ms) triggered
    /// only when Chromium/Electron AX wake was freshly issued.
    private static let uiElementWakeRetryDelaysNanoseconds: [UInt64] = [
        300_000_000,
        500_000_000,
        1_000_000_000
    ]

    private enum CursorKind: Equatable {
        case arrow
        case crosshair
        case eyedropper
        case openHand
        case closedHand
        case resizeLeftRight
        case resizeUpDown
        case resizeNWSE
        case resizeNESW
    }

    weak var appState: AppState?
    private var agentUndoBaseSnapshot: [ScreenshotAnnotation]?
    private var panel: ScreenshotOverlayPanel?
    private var overlayPanels: [ScreenshotOverlayPanel] = []
    /// 保存对话框独占交互，阻止快捷键重开截图或修改待保存选区。
    private var activeSavePanel: NSSavePanel?
    private var dragSession: DragSession? {
        didSet {
            let active = dragSession != nil
            if isDragging != active {
                isDragging = active
            }
        }
    }
    private var localKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var uiElementDetectionTask: Task<Void, Never>?
    private var uiElementCancellation: ScreenshotUIElementDetector.CancellationFlag?
    private var uiElementWakeRetryCancellation: ScreenshotUIElementDetector.CancellationFlag?
    private var inFlightProbeWindowID: CGWindowID?
    private var lastProbeDispatchUptime: UInt64 = 0
    private var pendingCoalescedLocation: NSPoint?
    private var coalescedFlushTask: Task<Void, Never>?
    private var uiElementWakeRetryTask: Task<Void, Never>?
    private var uiElementDetectionRequestID = UUID()
    private var uiElementCandidatePoint: NSPoint?
    private var currentHoverWindowID: CGWindowID?
    private var spatialIndex = ScreenshotSpatialIndex()
    private var axSessionContext: ScreenshotUIElementDetector.SessionContext = .empty
    private var activeCursorKind: CursorKind?
    private var pointerMovementGeneration = 0
    private var uiElementAutoSelectionSuppressed = false
    private var hoverSnapHierarchy: ScreenshotSnapHierarchy = .empty
    private var isScrollLevelLocked = false
    private var scrollAccumulator = ScreenshotSnapScrollAccumulator()
    private var scrollHintHideTask: Task<Void, Never>?
    private var hasDetectedElementsForCurrentPoint = false
    private var onPermissionNeeded: (() -> Void)?
    /// Snapshots of `annotations` for ⌘Z / ⇧⌘Z.
    private var undoStack: [[ScreenshotAnnotation]] = []
    private var redoStack: [[ScreenshotAnnotation]] = []

    func configure(
        appState: AppState,
        screenRecordController: ScreenRecordController? = nil,
        onPermissionNeeded: @escaping () -> Void
    ) {
        self.appState = appState
        self.screenRecordController = screenRecordController
        self.isRecordingActive = screenRecordController?.isActive == true
        screenRecordController?.onActiveStateChanged = { [weak self] active in
            self?.isRecordingActive = active
        }
        screenRecordController?.suspendScreenshotOverlayForModalDialog = { [weak self] in
            self?.suspendOverlayForModalDialog() ?? {}
        }
        self.onPermissionNeeded = onPermissionNeeded
    }

    func start(
        postSelectionAction: ScreenshotCapturePostSelectionAction = .none,
        preset: ScreenshotQuickPreset? = nil
    ) {
        guard !blocksScreenshotStart else { return }
        switch phase {
        case .exporting, .scrollingCapture:
            statusMessage = L("长截图或导出中，请先结束当前任务。", "Scrolling capture or export is in progress. Finish it first.")
            DiagnosticLogger.warn(.screenshot, "start denied=busy phase=\(phase)")
            return
        case .idle, .selecting, .annotating:
            break
        }

        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
            if !CGPreflightScreenCaptureAccess() {
                statusMessage = L("需要屏幕录制权限才能截图。", "Screen Recording permission is required to take screenshots.")
                DiagnosticLogger.warn(.screenshot, "start denied=screenCapture")
                onPermissionNeeded?()
                return
            }
        }

        // Capture immediately while PastePlus panels (history / todo / settings / collage)
        // stay on-screen so users can document their own UI. The overlay freezes this frame.
        let intent = ScreenshotCaptureIntent(postSelectionAction: postSelectionAction, preset: preset)
        switch captureFlight.requestStart(intent: intent) {
        case .coalesced:
            DiagnosticLogger.info(
                .screenshot,
                "start coalesced inFlight=true action=\(postSelectionAction.rawValue) preset=\(preset?.displayTitle ?? "-")"
            )
            return
        case .begin(let startID):
            let startedAt = CFAbsoluteTimeGetCurrent()
            captureTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.beginCapture(startID: startID, startedAt: startedAt)
            }
        }
    }

    private struct CaptureDisplayRequest: @unchecked Sendable {
        let displayID: CGDirectDisplayID
        let displayUUID: String?
        let frame: CGRect
        let backingScaleFactor: CGFloat
        let hdrInput: ScreenshotHDRCapture.ScreenCaptureInput?
        let fallbackColorSpace: CGColorSpace?
        let isPrimaryPointerScreen: Bool
    }

    private func beginCapture(startID: UUID, startedAt: CFAbsoluteTime) async {
        defer {
            if captureFlight.activeToken == startID {
                captureFlight.finishIfMatching(token: startID)
                captureTask = nil
            }
        }

        let mouse = NSEvent.mouseLocation
        let allScreens = NSScreen.screens
        guard let pointerScreen = allScreens.first(where: { $0.frame.contains(mouse) })
                ?? NSScreen.main
                ?? allScreens.first else {
            statusMessage = L("无法确定当前屏幕。", "Unable to determine the current display.")
            DiagnosticLogger.error(.screenshot, "capture failed=noScreen")
            return
        }

        let hdrToneMappingEnabled = appState?.settings.screenshotStyle.hdrToneMappingEnabled ?? true
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let requests: [CaptureDisplayRequest] = allScreens.compactMap { scr in
            guard let displayID = scr.deviceDescription[key] as? CGDirectDisplayID else { return nil }
            let colorSpace = scr.colorSpace?.cgColorSpace
                ?? scr.colorSpace?.iccProfileData.flatMap { CGColorSpace(iccData: $0 as CFData) }
            return CaptureDisplayRequest(
                displayID: displayID,
                displayUUID: displayUUID(for: scr),
                frame: scr.frame,
                backingScaleFactor: max(1, scr.backingScaleFactor),
                hdrInput: ScreenshotHDRCapture.ScreenCaptureInput(
                    screen: scr,
                    hdrToneMappingEnabled: hdrToneMappingEnabled
                ),
                fallbackColorSpace: colorSpace,
                isPrimaryPointerScreen: scr === pointerScreen
            )
        }

        let screenRects = allScreens.map {
            ScreenshotRect(
                x: Double($0.frame.minX),
                y: Double($0.frame.minY),
                width: Double($0.frame.width),
                height: Double($0.frame.height)
            )
        }
        let primaryTop = Double(allScreens.first?.frame.maxY ?? pointerScreen.frame.maxY)
        let allowSelf = allowSelfSnap
        let snappableSelfWindowIDs = Self.currentSnappableSelfWindowIDs()
        let excludedWindowIDs = Set(screenRecordController?.chromeWindowIDs ?? [])
        let appSnapshot = ScreenshotUIElementDetector.snapshotRunningApps()

        async let windowAndAXTask: ([ScreenshotWindowCandidate], ScreenshotUIElementDetector.SessionContext) =
            Task.detached(priority: .userInitiated) {
                let candidates = Self.collectWindowCandidates(
                    screenRects: screenRects,
                    primaryTop: primaryTop,
                    snappableSelfWindowIDs: snappableSelfWindowIDs,
                    excludedWindowIDs: excludedWindowIDs,
                    allowSelfSnap: allowSelf
                )
                let context = ScreenshotUIElementDetector.makeSessionContext(
                    isTrusted: appSnapshot.isTrusted,
                    runningApps: appSnapshot.apps,
                    ownerPIDs: candidates.map(\.processID)
                )
                return (candidates, context)
            }.value

        let excludedSnapshot = await ScreenshotHDRCapture.ExcludedWindowsSnapshot.resolve(
            excludingWindowIDs: excludedWindowIDs
        )
        let capturedByIndex: [(Int, CGImage)] = await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (idx, req) in requests.enumerated() {
                group.addTask(priority: .userInitiated) {
                    let img = await Self.captureDisplayStatic(request: req, excludedSnapshot: excludedSnapshot)
                    return (idx, img)
                }
            }
            var pairs: [(Int, CGImage)] = []
            pairs.reserveCapacity(requests.count)
            for await (idx, maybeImage) in group {
                if let maybeImage {
                    pairs.append((idx, maybeImage))
                }
            }
            return pairs.sorted { $0.0 < $1.0 }
        }
        let (collectedCandidates, resolvedAXContext) = await windowAndAXTask
        let captureMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        guard !Task.isCancelled, let intent = captureFlight.complete(token: startID) else {
            return
        }
        captureTask = nil
        let postSelectionAction = intent.postSelectionAction
        let preset = intent.preset

        var snapshots: [ScreenshotDisplaySnapshot] = []
        snapshots.reserveCapacity(capturedByIndex.count)
        for (idx, cgImage) in capturedByIndex {
            let req = requests[idx]
            snapshots.append(
                ScreenshotDisplaySnapshot(
                    displayID: req.displayID,
                    displayUUID: req.displayUUID,
                    frame: req.frame,
                    backingScaleFactor: req.backingScaleFactor,
                    cgImage: cgImage,
                    previewImage: nsImage(from: cgImage, screenFrame: req.frame),
                    mosaicPreviewImage: nil
                )
            )
        }

        let primaryID = requests.first(where: { $0.isPrimaryPointerScreen })?.displayID
        guard let primarySnapshot = snapshots.first(where: { $0.displayID == primaryID })
                ?? snapshots.first else {
            statusMessage = L("截取屏幕失败，请检查屏幕录制权限。", "Screen capture failed. Check Screen Recording permission.")
            DiagnosticLogger.error(.screenshot, "capture failed=noImage")
            onPermissionNeeded?()
            return
        }

        // Preserve the current overlay in the captured frame before closing its session.
        // This makes repeated screenshots deterministic instead of relying on window-close timing.
        if phase == .selecting || phase == .annotating {
            cancel(cancelInFlightCapture: false)
        }
        pendingPostSelectionAction = postSelectionAction
        activeQuickPreset = preset

        displaySnapshots = snapshots
        baselineDisplaySnapshots = snapshots
        resetOccludedWindowSessionState()
        let unionRect = ScreenshotMultiDisplayGeometry.unionBounds(
            of: snapshots.map {
                ScreenshotRect(
                    x: Double($0.frame.minX),
                    y: Double($0.frame.minY),
                    width: Double($0.frame.width),
                    height: Double($0.frame.height)
                )
            }
        )
        let unifiedFrame = CGRect(
            x: unionRect.minX,
            y: unionRect.minY,
            width: unionRect.width,
            height: unionRect.height
        )

        screenImage = primarySnapshot.cgImage
        baselineScreenImage = primarySnapshot.cgImage
        mosaicPreviewImage = nil
        captureSessionID = UUID()
        imageRenderTask?.cancel()
        imageRenderTask = nil
        savePrerenderTask?.cancel()
        savePrerenderTask = nil
        invalidateOCRCache()
        screenFrame = unifiedFrame
        baselineScreenFrame = unifiedFrame
        baselineDisplayUUID = primarySnapshot.displayUUID
        currentDisplayUUID = primarySnapshot.displayUUID
        toolSizeDisplayKey = Self.toolSizeDisplayKey(for: pointerScreen)
        screenPreviewImage = snapshots.count == 1 ? primarySnapshot.previewImage : nil
        windowCandidates = collectedCandidates
        windows = collectedCandidates.map(\.rect)
        spatialIndex.reset(
            windows: collectedCandidates.map {
                ScreenshotSpatialIndex.WindowEntry(
                    windowID: $0.windowID,
                    rect: $0.rect,
                    processID: $0.processID
                )
            }
        )
        axSessionContext = resolvedAXContext
        // Copy settings style so in-session slider edits are used for preview AND export.
        applySessionStyle(appState?.settings.screenshotStyle ?? .default)
        phase = .selecting
        annotations = []
        undoStack = []
        redoStack = []
        selection = nil
        draftSelection = nil
        draftAnnotation = nil
        textDraft = nil
        activeCursorKind = nil
        resetUIElementRecognition()
        let initialWindow = spatialIndex.window(atX: Double(mouse.x), y: Double(mouse.y))
        if let initialWindow {
            ScreenshotUIElementDetector.prewarmManualWakeIfNeeded(
                processID: initialWindow.processID,
                sessionContext: axSessionContext,
                generation: ScreenshotUIElementDetector.currentWakeGeneration()
            )
        }
        currentHoverWindowID = initialWindow?.windowID
        hoverWindow = initialWindow?.rect
        let initialDisplayBounds = displayBoundsRect(at: mouse)
        hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
            candidates: [],
            preferredRect: nil,
            windowRect: hoverWindow,
            screenBounds: initialDisplayBounds
        )
        hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
            element: nil,
            window: hoverWindow,
            screenBounds: initialDisplayBounds
        )
        if hoverTarget != .none {
            hoverTarget = .none
        }
        annotationInteractionState.isToolbarDimmedForInteraction = false
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        annotationToolbarDragHandleFrame = .zero
        isDraggingMove = false
        dragSession = nil
        isPickingColor = false
        pickedPreview = nil
        pickLoupePixels = []
        pickedFormat = appState?.settings.pickedColorFormat ?? .hex
        regionHistoryIndex = -1
        activeRegionEntryID = nil
        snapshotRestoreID = UUID()
        statusMessage = nil
        isLongImageSession = false
        scrollStripCount = 0
        scrollEstimatedHeight = 0
        scrollStatusHint = nil
        clearPreScrollSnapshot()

        var createdPanels: [ScreenshotOverlayPanel] = []
        var primaryPanel: ScreenshotOverlayPanel?
        for snap in snapshots {
            guard let targetScreen = allScreens.first(where: {
                ($0.deviceDescription[key] as? CGDirectDisplayID) == snap.displayID
            }) else { continue }
            let overlay = ScreenshotOverlayPanel(screen: targetScreen)
            overlay.setContent(
                ScreenshotOverlayView(
                    controller: self,
                    displayID: snap.displayID,
                    displayFrame: snap.frame,
                    previewImage: snap.previewImage
                )
            )
            overlay.alphaValue = 1
            overlay.orderFrontRegardless()
            createdPanels.append(overlay)
            if snap.displayID == primarySnapshot.displayID {
                primaryPanel = overlay
            }
        }
        self.overlayPanels = createdPanels
        self.panel = primaryPanel ?? createdPanels.first
        installMonitors()
        // Always start initial element detection at t=0 with zero dwell.
        scheduleUIElementDetection(
            at: mouse,
            movementGeneration: pointerMovementGeneration,
            delayNanoseconds: 0
        )
        // Prefer key focus without a full app-activation flash when possible.
        if let keyPanel = self.panel {
            if NSApp.isActive {
                keyPanel.makeKey()
            } else {
                NSApp.activate(ignoringOtherApps: true)
                keyPanel.makeKeyAndOrderFront(nil)
            }
        }
        let totalMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        DiagnosticLogger.info(
            .screenshot,
            "capture began action=\(postSelectionAction.rawValue) displays=\(snapshots.count) primarySize=\(primarySnapshot.cgImage.width)x\(primarySnapshot.cgImage.height) captureMs=\(captureMs) totalMs=\(totalMs) footprintMB=\(ProcessMemory.footprintMB().map(String.init) ?? "?")"
        )
        sessionBeganAt = CFAbsoluteTimeGetCurrent()
    }

    func cancel(caller: String = #function) {
        cancel(cancelInFlightCapture: true, caller: caller)
    }

    private func cancel(cancelInFlightCapture: Bool, caller: String = #function) {
        if cancelInFlightCapture {
            // 取消仍在等待 SCK 返回的截图，避免旧任务稍后重新打开覆盖层。
            captureFlight.cancel()
            captureTask?.cancel()
            captureTask = nil
        }
        captureSessionID = UUID()
        imageRenderTask?.cancel()
        imageRenderTask = nil
        savePrerenderTask?.cancel()
        savePrerenderTask = nil
        scrollingSessionID = UUID()
        if phase == .scrollingCapture || scrollingSession != nil {
            scrollingSession?.cancel()
            scrollingSession = nil
            leaveClickThroughScrollingChrome(restoreAnnotating: false)
        }
        dismissRecordPopover()
        structuredOCRTask?.cancel()
        structuredOCRTask = nil
        cachedStructuredOCRBlocks = nil
        agentDockTask?.cancel()
        agentDockTask = nil
        isAgentDockPresented = false
        agentSession.reset()
        agentUndoBaseSnapshot = nil
        tearDownSession(caller: "cancel<-\(caller)")
    }

    func confirmSelectionFromDrag() {
        guard phase == .selecting else { return }
        let candidate = draftSelection ?? selection
        guard let candidate, ScreenshotSelectionPolicy.isValidSelection(candidate) else {
            draftSelection = nil
            dragSession = nil
            return
        }
        invalidateUIElementCandidate(suppress: true)
        invalidateOCRCache()
        let clamped = ScreenshotSelectionPolicy.clamp(candidate, to: screenBoundsRect)
        selection = clamped
        draftSelection = nil
        dragSession = nil
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        commitSelectingRegion(clamped)
    }

    func selectWindow(_ window: ScreenshotRect, occludedWindowID: CGWindowID? = nil) {
        guard phase == .selecting else { return }
        guard let clipped = window.intersection(with: screenBoundsRect),
              ScreenshotSelectionPolicy.isValidSelection(clipped) else {
            return
        }
        var pendingOccludedTask: Task<CapturedOccludedWindowImage?, Never>?
        if isOccludedWindowCaptureEnabled,
           let windowID = occludedWindowID,
           spatialIndex.isOccluded(windowID: windowID) {
            if let cached = occludedWindowCache[windowID] {
                applyOccludedWindowToDisplaySnapshots(cached)
                lockedOccludedWindowID = windowID
            } else {
                lockedOccludedWindowID = windowID
                pendingOccludedTask = ensureOccludedWindowCaptureTask(windowID: windowID)
            }
        } else {
            lockedOccludedWindowID = nil
        }

        resetUIElementRecognition()
        invalidateOCRCache()
        selection = clipped
        draftSelection = nil
        dragSession = nil
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        commitSelectingRegion(
            clipped,
            pendingOccludedWindowID: lockedOccludedWindowID,
            pendingOccludedTask: pendingOccludedTask
        )
    }

    private struct DirectOutputPlan: Sendable {
        let action: ScreenshotPostSelectionAction
        let applyStyle: Bool
        let saveDirectoryPath: String?
    }

    private var resolvedDirectOutputPlan: DirectOutputPlan? {
        if let preset = activeQuickPreset {
            return DirectOutputPlan(
                action: preset.action.postSelectionAction,
                applyStyle: preset.applyStyle,
                saveDirectoryPath: preset.saveDirectoryPath
            )
        }
        if pendingPostSelectionAction != .none {
            return nil
        }
        let configuredAction = appState?.settings.screenshotStyle.postSelectionAction ?? .annotate
        guard configuredAction != .annotate else { return nil }
        return DirectOutputPlan(
            action: configuredAction,
            applyStyle: true,
            saveDirectoryPath: nil
        )
    }

    private func commitSelectingRegion(
        _ rect: ScreenshotRect,
        pendingOccludedWindowID: CGWindowID? = nil,
        pendingOccludedTask: Task<CapturedOccludedWindowImage?, Never>? = nil
    ) {
        if let plan = resolvedDirectOutputPlan,
           !NSEvent.modifierFlags.contains(.option) {
            executeDirectOutput(
                plan,
                selection: rect,
                pendingOccludedTask: pendingOccludedTask
            )
            return
        }
        enterAnnotating()
        if let windowID = pendingOccludedWindowID, let pendingOccludedTask {
            let sessionID = captureSessionID
            Task { @MainActor [weak self] in
                guard let captured = await pendingOccludedTask.value,
                      let self,
                      self.captureSessionID == sessionID,
                      self.phase == .annotating,
                      self.lockedOccludedWindowID == windowID else {
                    return
                }
                let preview = self.makeOccludedPreview(from: captured)
                self.occludedWindowCache[windowID] = preview
                self.applyOccludedWindowToDisplaySnapshots(preview)
                if let entryID = self.activeRegionEntryID {
                    self.attachCurrentScreenSnapshot(toEntryID: entryID)
                }
                let wasOCRPresented = self.isOCRPresented
                let hadAutoTranslate = self.shouldAutoTranslateAfterOCR
                self.invalidateOCRCache()
                if wasOCRPresented {
                    self.isOCRPresented = true
                    self.shouldAutoTranslateAfterOCR = hadAutoTranslate
                    self.startOCRRecognition()
                }
            }
        }
    }

    private func executeDirectOutput(
        _ plan: DirectOutputPlan,
        selection: ScreenshotRect,
        pendingOccludedTask: Task<CapturedOccludedWindowImage?, Never>? = nil
    ) {
        guard let initialSource = screenImage else {
            tearDownSession()
            return
        }
        let capturedScreenFrame = screenFrame
        let anchor = NSPoint(x: selection.midX, y: selection.midY)
        let targetScreen = activeScreen(for: selection)
            ?? NSScreen.screens.first(where: { $0.frame.contains(anchor) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let baselineSnaps = baselineDisplaySnapshots.isEmpty ? displaySnapshots : baselineDisplaySnapshots
        let initialDisplaySources = makeDisplaySources()
        let primaryDisplayID = baselineSnaps.first(where: { $0.cgImage === baselineScreenImage })?.displayID
            ?? baselineSnaps.first?.displayID
        let baseStyle = currentSessionStyle
        let effectiveStyle = plan.applyStyle
            ? baseStyle
            : ScreenshotStyle(cornerRadius: 0, shadowEnabled: false, contentPadding: 0)
        let exportFormat = appState?.settings.imageExportFormat ?? .png
        let defaultExportDir = appState?.settings.exportDirectoryPath ?? ""
        let presetSaveDir = plan.saveDirectoryPath
        let capturedAppState = appState
        let fileNameBase = "PastePlus-\(formattedTimestamp())"

        rememberSelection(selection)
        let rememberedEntryID = activeRegionEntryID
        let capturedDisplayUUID = currentDisplayUUID
        // Skip .annotating completely (no toolbar mount, no focus stealing).
        tearDownSession(preservePendingDirectWindowTask: pendingOccludedTask != nil)

        Task { @MainActor [weak self] in
            var source = initialSource
            var capturedDisplaySources = initialDisplaySources
            if let pendingOccludedTask,
               let captured = await pendingOccludedTask.value {
                let composited = Self.compositeDisplaySources(
                    from: baselineSnaps,
                    captured: captured
                )
                if !composited.isEmpty {
                    capturedDisplaySources = composited
                    if let primaryDisplayID,
                       let match = composited.first(where: { $0.displayID == primaryDisplayID }) {
                        source = match.cgImage
                    } else if let first = composited.first {
                        source = first.cgImage
                    }
                    if let rememberedEntryID {
                        self?.attachScreenSnapshot(
                            image: source,
                            frame: capturedScreenFrame,
                            displayUUID: capturedDisplayUUID,
                            annotations: [],
                            toEntryID: rememberedEntryID
                        )
                    }
                }
            }

            let snapshot = ScreenshotRenderSnapshot(
                source: source,
                screenFrame: capturedScreenFrame,
                displaySources: capturedDisplaySources,
                selection: selection,
                annotations: [],
                style: effectiveStyle
            )

            switch plan.action {
            case .annotate:
                break

            case .copy:
                let data = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        Self.renderPNGData(snapshot: snapshot)
                    }
                }.value
                guard let data else {
                    self?.showDirectFeedbackHUD(L("导出截图失败", "Failed to export screenshot"), on: targetScreen)
                    return
                }
                if ClipboardCoordinator.shared.writePNG(
                    data,
                    policy: .ingestOnce(.image(data: data, fileExtension: "png"))
                ) {
                    SoundFeedbackManager.shared.play(.screenshotComplete)
                    self?.showDirectFeedbackHUD(L("已复制截图", "Screenshot Copied"), on: targetScreen)
                } else {
                    self?.showDirectFeedbackHUD(L("无法写入系统剪贴板", "Could not write to clipboard"), on: targetScreen)
                }

            case .pin:
                var pinStyle = snapshot.style
                pinStyle.contentPadding = 0
                pinStyle.shadowEnabled = false
                pinStyle.backdropPreset = .none
                pinStyle.windowChrome = .none
                pinStyle.cardBorderEnabled = false
                pinStyle.backdropAspectRatio = .adaptive
                let renderPinStyle = pinStyle
                let pinResult: PinRenderResult? = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        guard let baseImage = Self.cropImage(snapshot: snapshot),
                              let data = ScreenshotRenderer.renderCropped(
                                  cropped: baseImage,
                                  selection: snapshot.selection,
                                  annotations: snapshot.annotations,
                                  style: renderPinStyle,
                                  format: .png
                              ) else {
                            return nil
                        }
                        return PinRenderResult(data: data, baseImage: baseImage)
                    }
                }.value
                guard let pinResult, let image = NSImage(data: pinResult.data) else {
                    self?.showDirectFeedbackHUD(L("创建贴图失败", "Failed to create pin"), on: targetScreen)
                    return
                }
                let data = pinResult.data
                let displaySize = NSSize(width: selection.width, height: selection.height)
                guard ScreenshotPinBoard.shared.canPin(
                    image: image,
                    displaySize: displaySize,
                    anchorCenter: anchor,
                    preferredScreen: targetScreen
                ) else {
                    self?.showDirectFeedbackHUD(L("贴图数量或内存预算已达上限", "Pin limit reached"), on: targetScreen)
                    return
                }
                let persistedRecord: ClipboardRecord?
                if let capturedAppState {
                    persistedRecord = await capturedAppState.insertClipboardPayload(
                        .image(data: data, fileExtension: "png"),
                        sourceApplicationName: "PastePlus",
                        sourceApplicationBundleIdentifier: Bundle.main.bundleIdentifier
                    )
                } else {
                    persistedRecord = nil
                }
                let editablePayload = PinEditablePayload(
                    baseCGImage: pinResult.baseImage,
                    selectionWidthPoints: selection.width,
                    annotations: [],
                    style: pinStyle
                )
                guard ScreenshotPinBoard.shared.pin(
                    image: image,
                    displaySize: displaySize,
                    anchorCenter: anchor,
                    preferredScreen: targetScreen,
                    recordID: persistedRecord?.id,
                    isImageContent: true,
                    fallbackPNGData: persistedRecord == nil ? data : nil,
                    editablePayload: editablePayload
                ) else {
                    self?.showDirectFeedbackHUD(L("贴图数量或内存预算已达上限", "Pin limit reached"), on: targetScreen)
                    return
                }
                SoundFeedbackManager.shared.play(.screenshotComplete)
                self?.showDirectFeedbackHUD(L("已贴图到屏幕", "Pinned to Screen"), on: targetScreen)

            case .save:
                let saveResult: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        guard let data = Self.renderData(snapshot: snapshot, format: exportFormat) else {
                            return .failure(CocoaError(.fileWriteUnknown))
                        }
                        let defaultDir = ClipboardRecordExport.resolvedDirectory(configuredPath: defaultExportDir)
                        let configuredDir = (presetSaveDir?.isEmpty == false) ? presetSaveDir! : defaultExportDir
                        do {
                            let url = try ClipboardRecordExport.saveImageData(
                                data,
                                pathExtension: exportFormat.pathExtension,
                                baseName: fileNameBase,
                                configuredPath: configuredDir,
                                fallbackDirectory: defaultDir
                            )
                            return .success(url)
                        } catch {
                            return .failure(error)
                        }
                    }
                }.value
                switch saveResult {
                case .success(let url):
                    SoundFeedbackManager.shared.play(.screenshotComplete)
                    self?.showDirectFeedbackHUD(
                        L("已保存：\(url.lastPathComponent)", "Saved: \(url.lastPathComponent)"),
                        on: targetScreen
                    )
                case .failure:
                    self?.showDirectFeedbackHUD(L("保存截图失败", "Failed to save screenshot"), on: targetScreen)
                }

            case .ocr:
                let cropped = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        Self.cropImage(snapshot: snapshot)
                    }
                }.value
                guard let cropped else {
                    self?.showDirectFeedbackHUD(L("文字识别裁剪失败", "Failed to crop for OCR"), on: targetScreen)
                    return
                }
                do {
                    let result = try await ScreenshotOCRService.recognize(
                        cropped,
                        preferredLocales: ScreenshotOCRService.defaultPreferredLocales
                    )
                    if result.transcript.isEmpty {
                        self?.showDirectFeedbackHUD(L("未识别到文字", "No text recognized"), on: targetScreen)
                    } else if ClipboardCoordinator.shared.writeString(
                        result.transcript,
                        policy: .ingestOnce(.text(result.transcript))
                    ) {
                        SoundFeedbackManager.shared.play(.screenshotComplete)
                        self?.showDirectFeedbackHUD(L("已识别并复制文字", "OCR Text Copied"), on: targetScreen)
                    } else {
                        self?.showDirectFeedbackHUD(L("无法写入系统剪贴板", "Could not write to clipboard"), on: targetScreen)
                    }
                } catch {
                    self?.showDirectFeedbackHUD(L("文字识别失败", "OCR failed"), on: targetScreen)
                }
            }
        }
    }

    private func showDirectFeedbackHUD(_ message: String, on screen: NSScreen?) {
        dismissDirectFeedbackHUD()
        guard let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let hudView = Text(message)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ScreenshotToolbarChrome.label)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(ScreenshotChromeBackground(shape: Capsule()))
            .overlay(Capsule().strokeBorder(ScreenshotToolbarChrome.panelStroke, lineWidth: 1))
            .colorScheme(PanelTheme.preferredColorScheme)
            .fixedSize()

        let hosting = NSHostingView(rootView: hudView)
        let fitting = hosting.fittingSize
        let width = max(120, fitting.width)
        let height = max(32, fitting.height)
        let visible = targetScreen.visibleFrame
        let frame = NSRect(
            x: visible.midX - width / 2,
            y: visible.minY + 44,
            width: width,
            height: height
        )

        let hudPanel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = true
        hudPanel.level = .statusBar
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hudPanel.ignoresMouseEvents = true
        hudPanel.isReleasedWhenClosed = false
        hudPanel.hidesOnDeactivate = false
        hudPanel.disableSnapshotRestoration()
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hudPanel.contentView = hosting
        hudPanel.orderFrontRegardless()
        directFeedbackHUDPanel = hudPanel

        directFeedbackHUDTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_500_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.dismissDirectFeedbackHUD()
        }
    }

    private func dismissDirectFeedbackHUD() {
        directFeedbackHUDTask?.cancel()
        directFeedbackHUDTask = nil
        directFeedbackHUDPanel?.orderOut(nil)
        directFeedbackHUDPanel?.close()
        directFeedbackHUDPanel = nil
    }

    func copyAndClose() {
        guard phase == .annotating, activeSavePanel == nil else { return }
        guard commitTextDraft() else { return }
        cancelAgentDockTask()
        guard let snapshot = currentRenderSnapshot() else {
            statusMessage = L("导出图片失败。", "Failed to export image.")
            return
        }
        let targetScreen = activeScreen(for: selection)
        persistSessionStyle()
        tearDownSession()

        Task { @MainActor [weak self] in
            let data = await Task.detached(priority: .userInitiated) {
                autoreleasepool {
                    Self.renderPNGData(snapshot: snapshot)
                }
            }.value
            guard let data else {
                self?.showDirectFeedbackHUD(L("导出图片失败。", "Failed to export image."), on: targetScreen)
                return
            }
            guard Self.writePNGToPasteboard(data) else {
                self?.showDirectFeedbackHUD(L("无法写入系统剪贴板。", "Could not write to system clipboard."), on: targetScreen)
                return
            }
            SoundFeedbackManager.shared.play(.screenshotComplete)
        }
    }

    /// 双击已有文字进入编辑；空白双击完成截图，组词和已有草稿优先。
    func handleAnnotatingDoubleClick(at location: NSPoint) -> Bool {
        guard phase == .annotating else { return false }
        let routingWindow = activeOverlayPanel
        guard !isPickingColor, !isOCRPresented,
              textDraft?.annotationID == nil,
              textDraft?.text.isEmpty != false,
              !PanelEventRouting.hasMarkedText(in: routingWindow) else { return false }
        let x = Double(location.x)
        let y = Double(location.y)
        if isPointerOverAnnotationChrome(x: x, y: y) { return false }
        guard let selection, selection.contains(x: x, y: y) else { return false }
        if let hit = hitAnnotation(atScreenX: x, y: y, selection: selection), hit.kind == .text {
            beginTextEdit(hit)
            return true
        }
        dragSession = nil
        draftAnnotation = nil
        textDraft = nil
        isDraggingMove = false
        annotationInteractionState.isToolbarDimmedForInteraction = false
        if isEditingPin {
            saveEditedPinAndClose()
        } else {
            copyAndClose()
        }
        return true
    }

    /// Pin the rendered screenshot above other windows (including fullscreen apps).
    func pinToScreen() {
        if isEditingPin {
            saveEditedPinAndClose()
            return
        }
        guard commitTextDraft() else { return }
        cancelAgentDockTask()
        guard let selection else {
            statusMessage = L("导出图片失败。", "Failed to export image.")
            return
        }
        // Pin uses crop size 1:1 (no export padding/shadow) so it is not enlarged.
        var pinStyle = sessionStyle
        pinStyle.contentPadding = 0
        pinStyle.shadowEnabled = false
        pinStyle.backdropPreset = .none
        pinStyle.windowChrome = .none
        pinStyle.cardBorderEnabled = false
        pinStyle.backdropAspectRatio = .adaptive
        guard let snapshot = currentRenderSnapshot(style: pinStyle) else {
            statusMessage = L("导出图片失败。", "Failed to export image.")
            return
        }
        let sessionID = captureSessionID
        phase = .exporting
        statusMessage = L("正在生成贴图…", "Creating pin…")
        imageRenderTask?.cancel()
        imageRenderTask = Task { @MainActor [weak self] in
            let work = Task.detached(priority: .userInitiated) { () -> PinRenderResult? in
                autoreleasepool {
                    guard let baseImage = Self.cropImage(snapshot: snapshot),
                          let data = ScreenshotRenderer.renderCropped(
                              cropped: baseImage,
                              selection: snapshot.selection,
                              annotations: snapshot.annotations,
                              style: snapshot.style,
                              format: .png
                          ) else {
                        return nil
                    }
                    return PinRenderResult(data: data, baseImage: baseImage)
                }
            }
            let pinResult = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard let self,
                  !Task.isCancelled,
                  self.captureSessionID == sessionID else { return }
            self.imageRenderTask = nil
            guard let pinResult, let image = NSImage(data: pinResult.data) else {
                self.phase = .annotating
                self.statusMessage = L("导出图片失败。", "Failed to export image.")
                return
            }
            let data = pinResult.data
            self.persistSessionStyle()
            let displaySize = NSSize(width: selection.width, height: selection.height)
            let anchor = NSPoint(x: selection.midX, y: selection.midY)
            let screen = self.activeScreen(for: selection)
                ?? NSScreen.screens.first(where: { $0.frame.contains(anchor) })
                ?? NSScreen.screens.first(where: {
                    NSPointInRect(NSEvent.mouseLocation, $0.frame)
                })
            guard ScreenshotPinBoard.shared.canPin(
                image: image,
                displaySize: displaySize,
                anchorCenter: anchor,
                preferredScreen: screen
            ) else {
                self.phase = .annotating
                self.statusMessage = L("贴图数量或内存预算已达上限，请先关闭旧贴图。", "Pin count or memory limit reached. Close an older pin first.")
                return
            }

            // 钉图主动写入历史库，不改写系统剪贴板；超预算或只读状态时降级为未关联钉图，不阻断贴图。
            let persistedRecord: ClipboardRecord?
            if let appState = self.appState {
                persistedRecord = await appState.insertClipboardPayload(
                    .image(data: data, fileExtension: "png"),
                    sourceApplicationName: "PastePlus",
                    sourceApplicationBundleIdentifier: Bundle.main.bundleIdentifier
                )
                if persistedRecord == nil {
                    DiagnosticLogger.warn(.screenshot, "pin history ingest skipped")
                }
            } else {
                persistedRecord = nil
            }
            guard !Task.isCancelled,
                  self.captureSessionID == sessionID else { return }

            let editablePayload = PinEditablePayload(
                baseCGImage: pinResult.baseImage,
                selectionWidthPoints: selection.width,
                annotations: snapshot.annotations,
                style: pinStyle
            )
            guard ScreenshotPinBoard.shared.pin(
                image: image,
                displaySize: displaySize,
                anchorCenter: anchor,
                preferredScreen: screen,
                recordID: persistedRecord?.id,
                isImageContent: true,
                fallbackPNGData: persistedRecord == nil ? data : nil,
                editablePayload: editablePayload
            ) else {
                self.phase = .annotating
                self.statusMessage = L("贴图数量或内存预算已达上限，请先关闭旧贴图。", "Pin count or memory limit reached. Close an older pin first.")
                return
            }
            SoundFeedbackManager.shared.play(.screenshotComplete)
            self.tearDownSession()
        }
    }

    func startPinEdit(
        pinID: UUID,
        payload: PinEditablePayload,
        pinFrame: NSRect,
        screen: NSScreen?
    ) {
        guard !blocksScreenshotStart else { return }
        switch phase {
        case .exporting, .scrollingCapture:
            return
        case .idle, .selecting, .annotating:
            break
        }
        if phase == .selecting || phase == .annotating {
            cancel()
        }

        let targetScreen = screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: pinFrame.midX, y: pinFrame.midY)) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let targetScreen else { return }

        ScreenshotPinBoard.shared.setPinHiddenForEdit(pinID, hidden: true)
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let displayID = (targetScreen.deviceDescription[key] as? CGDirectDisplayID) ?? CGMainDisplayID()
        let bgImage: CGImage? = CGDisplayCreateImage(displayID) ?? Self.makeFallbackPinEditBackdrop(for: targetScreen)
        guard let bgImage else {
            ScreenshotPinBoard.shared.setPinHiddenForEdit(pinID, hidden: false)
            return
        }

        let targetBounds = ScreenshotRect(
            x: Double(targetScreen.frame.minX),
            y: Double(targetScreen.frame.minY),
            width: Double(targetScreen.frame.width),
            height: Double(targetScreen.frame.height)
        )
        let rawSel = ScreenshotRect(
            x: Double(pinFrame.minX),
            y: Double(pinFrame.minY),
            width: max(40, Double(pinFrame.width)),
            height: max(40, Double(pinFrame.height))
        )
        let clampedSelection = ScreenshotSelectionPolicy.clamp(rawSel, to: targetBounds)

        let bgPreview = nsImage(from: bgImage, screenFrame: targetScreen.frame)
        let snap = ScreenshotDisplaySnapshot(
            displayID: displayID,
            displayUUID: displayUUID(for: targetScreen),
            frame: targetScreen.frame,
            backingScaleFactor: max(1, targetScreen.backingScaleFactor),
            cgImage: bgImage,
            previewImage: bgPreview,
            mosaicPreviewImage: nil
        )
        displaySnapshots = [snap]
        screenImage = bgImage
        baselineScreenImage = bgImage
        screenFrame = targetScreen.frame
        baselineScreenFrame = targetScreen.frame
        screenPreviewImage = bgPreview
        editingPinID = pinID
        isEditingPin = true
        editingBaseCGImage = payload.baseCGImage
        editingBasePreviewImage = NSImage(
            cgImage: payload.baseCGImage,
            size: NSSize(width: clampedSelection.width, height: clampedSelection.height)
        )
        captureSessionID = UUID()
        imageRenderTask?.cancel()
        imageRenderTask = nil
        savePrerenderTask?.cancel()
        savePrerenderTask = nil
        invalidateOCRCache()
        windowCandidates = []
        windows = []
        spatialIndex.reset()
        axSessionContext = .empty
        toolSizeDisplayKey = Self.toolSizeDisplayKey(for: targetScreen)
        applySessionStyle(payload.style)
        selection = clampedSelection
        draftSelection = nil
        annotations = payload.annotations
        undoStack = []
        redoStack = []
        draftAnnotation = nil
        textDraft = nil
        hoverTarget = .none
        isDraggingMove = false
        annotationInteractionState.isToolbarDimmedForInteraction = false
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        annotationToolbarDragHandleFrame = .zero
        dragSession = nil
        isPickingColor = false
        pickedPreview = nil
        pickLoupePixels = []
        mosaicPreviewImage = nil
        isLongImageSession = false
        phase = .annotating
        restoreAnnotationTool()

        let overlay = ScreenshotOverlayPanel(screen: targetScreen)
        overlay.setContent(
            ScreenshotOverlayView(
                controller: self,
                displayID: displayID,
                displayFrame: targetScreen.frame,
                previewImage: bgPreview
            )
        )
        overlay.alphaValue = 1
        overlay.orderFrontRegardless()
        overlayPanels = [overlay]
        panel = overlay
        installMonitors()
        if NSApp.isActive {
            overlay.makeKey()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            overlay.makeKeyAndOrderFront(nil)
        }
    }

    private func saveEditedPinAndClose() {
        guard commitTextDraft() else { return }
        cancelAgentDockTask()
        guard let pinID = editingPinID,
              let baseImage = editingBaseCGImage,
              let selection else {
            tearDownSession()
            return
        }
        var pinStyle = currentSessionStyle
        pinStyle.contentPadding = 0
        pinStyle.shadowEnabled = false
        pinStyle.backdropPreset = .none
        pinStyle.windowChrome = .none
        pinStyle.cardBorderEnabled = false
        pinStyle.backdropAspectRatio = .adaptive
        let renderPinStyle = pinStyle
        let wrappedBase = ScreenshotStoredImage(image: baseImage)
        let updatedAnnotations = annotations + (draftAnnotation.map { [$0] } ?? [])
        let selectionWidth = selection.width
        let logicalSelection = ScreenshotRect(
            x: 0,
            y: 0,
            width: selectionWidth,
            height: selection.height
        )
        let sessionID = captureSessionID
        phase = .exporting
        statusMessage = L("正在更新贴图…", "Updating pin…")
        imageRenderTask?.cancel()
        imageRenderTask = Task { @MainActor [weak self] in
            let pngData = await Task.detached(priority: .userInitiated) {
                autoreleasepool {
                    guard let img = wrappedBase.image else { return nil as Data? }
                    return ScreenshotRenderer.renderCropped(
                        cropped: img,
                        selection: logicalSelection,
                        annotations: updatedAnnotations,
                        style: renderPinStyle,
                        format: .png
                    )
                }
            }.value
            guard let self,
                  !Task.isCancelled,
                  self.captureSessionID == sessionID else { return }
            self.imageRenderTask = nil
            guard let pngData, let image = NSImage(data: pngData) else {
                self.phase = .annotating
                self.statusMessage = L("更新贴图失败。", "Failed to update pin.")
                return
            }
            let payload = PinEditablePayload(
                baseCGImage: baseImage,
                selectionWidthPoints: selectionWidth,
                annotations: updatedAnnotations,
                style: pinStyle
            )
            self.editingPinID = nil
            ScreenshotPinBoard.shared.updateEditedPin(
                id: pinID,
                image: image,
                payload: payload,
                fallbackPNGData: pngData
            )
            SoundFeedbackManager.shared.play(.screenshotComplete)
            self.tearDownSession()
        }
    }

    private static func makeFallbackPinEditBackdrop(for screen: NSScreen) -> CGImage? {
        let width = max(1, Int(screen.frame.width.rounded()))
        let height = max(1, Int(screen.frame.height.rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        cg.setFillColor(NSColor.black.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return cg.makeImage()
    }

    func download() {
        guard phase == .annotating, activeSavePanel == nil else { return }
        guard commitTextDraft() else { return }
        cancelAgentDockTask()
        guard let snapshot = currentRenderSnapshot() else {
            statusMessage = L("导出图片失败。", "Failed to export image.")
            return
        }
        let targetScreen = activeScreen(for: selection)
        let exportFormat = appState?.settings.imageExportFormat ?? .png
        let presetSaveDir = activeQuickPreset?.action == .save ? activeQuickPreset?.saveDirectoryPath : nil
        let exportDirectoryPath = appState?.settings.exportDirectoryPath ?? ""

        if let directDirectory = ClipboardRecordExport.resolvedDirectSaveDirectory(
            presetSaveDirectoryPath: presetSaveDir,
            exportDirectoryPath: exportDirectoryPath
        ) {
            let fileNameBase = "PastePlus-\(formattedTimestamp())"
            persistSessionStyle()
            tearDownSession()

            Task { @MainActor [weak self] in
                let saveResult: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        guard let data = Self.renderData(snapshot: snapshot, format: exportFormat) else {
                            return .failure(CocoaError(.fileWriteUnknown))
                        }
                        do {
                            let url = try ClipboardRecordExport.saveImageData(
                                data,
                                pathExtension: exportFormat.pathExtension,
                                baseName: fileNameBase,
                                to: directDirectory
                            )
                            return .success(url)
                        } catch {
                            return .failure(error)
                        }
                    }
                }.value

                switch saveResult {
                case .success(let url):
                    SoundFeedbackManager.shared.play(.screenshotComplete)
                    self?.showDirectFeedbackHUD(
                        L("已保存：\(url.lastPathComponent)", "Saved: \(url.lastPathComponent)"),
                        on: targetScreen
                    )
                case .failure(let error):
                    self?.showDirectFeedbackHUD(
                        L("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)"),
                        on: targetScreen
                    )
                }
            }
            return
        }

        let sessionID = captureSessionID

        savePrerenderTask?.cancel()
        let prerenderTask = Task.detached(priority: .userInitiated) { () -> Data? in
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                Self.renderData(snapshot: snapshot, format: exportFormat)
            }
        }
        savePrerenderTask = prerenderTask

        let previousLevel = activeOverlayPanel?.level
        setAllOverlayPanelsLevel(.normal)
        let savePanel = NSSavePanel()
        activeSavePanel = savePanel
        savePanel.allowedContentTypes = [exportFormat.contentType]
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false
        savePanel.nameFieldStringValue = ScreenRecordExporter.exportFileName(
            timestamp: formattedTimestamp(),
            pathExtension: exportFormat.pathExtension
        )
        savePanel.message = L(
            "将截图保存为 \(exportFormat.displayName)",
            "Save screenshot as \(exportFormat.displayName)"
        )
        savePanel.directoryURL = ClipboardRecordExport.resolvedDirectory(
            configuredPath: presetSaveDir ?? exportDirectoryPath
        )
        savePanel.begin { [weak self] response in
            guard let self, self.activeSavePanel === savePanel else {
                prerenderTask.cancel()
                return
            }
            self.activeSavePanel = nil
            self.savePrerenderTask = nil
            guard self.captureSessionID == sessionID else {
                prerenderTask.cancel()
                return
            }
            guard response == .OK, let url = savePanel.url else {
                prerenderTask.cancel()
                if let previousLevel {
                    self.restoreAllOverlayPanelsLevel(previousLevel)
                }
                return
            }
            self.persistSessionStyle()
            self.tearDownSession()

            Task { @MainActor [weak self] in
                do {
                    guard let data = await prerenderTask.value else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try await Task.detached(priority: .userInitiated) {
                        try data.write(to: url, options: [.atomic])
                    }.value
                    SoundFeedbackManager.shared.play(.screenshotComplete)
                } catch {
                    self?.showDirectFeedbackHUD(
                        L("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)"),
                        on: targetScreen
                    )
                }
            }
        }
    }

    // MARK: - OCR / translation

    func toggleOCR() {
        guard phase == .annotating, let selection else { return }
        if isOCRPresented {
            closeOCR()
            return
        }

        guard commitTextDraft() else { return }
        if isPickingColor {
            stopColorPicker(copy: false)
        }
        dismissRecordPopover()
        isAgentDockPresented = false
        statusMessage = nil
        shouldAutoTranslateAfterOCR = false

        if ocrSelection != selection {
            invalidateOCRCache()
        }
        isOCRPresented = true

        switch ocrState {
        case .recognizing, .empty, .failed, .ready:
            break
        case .idle:
            startOCRRecognition()
        }
        setCursor(.arrow)
    }

    func triggerDirectTranslate() {
        guard phase == .annotating, let selection else { return }
        guard commitTextDraft() else { return }
        if isPickingColor {
            stopColorPicker(copy: false)
        }
        dismissRecordPopover()
        isAgentDockPresented = false
        statusMessage = nil

        if ocrSelection != selection {
            invalidateOCRCache()
        }
        isOCRPresented = true
        setCursor(.arrow)

        switch ocrState {
        case .ready:
            shouldAutoTranslateAfterOCR = false
            if case .ready(.fullTranscript) = translationState, translationResult != nil {
                break
            }
            requestFullTranslation()
        case .recognizing:
            shouldAutoTranslateAfterOCR = true
        case .idle, .failed:
            shouldAutoTranslateAfterOCR = true
            startOCRRecognition()
        case .empty:
            shouldAutoTranslateAfterOCR = false
        }
    }

    func closeOCR() {
        shouldAutoTranslateAfterOCR = false
        isOCRPresented = false
        translationTask?.cancel()
        translationTask = nil
        translationRenderTask?.cancel()
        translationRenderTask = nil
        if translationState.isInProgress {
            translationRequest = nil
            translationState = .idle
        }
        restoreTranslationPanelLevel()
        hoverTarget = .none
        dragSession = nil
        applyCursor(for: .none, dragging: false)
    }

    func retryOCR() {
        guard phase == .annotating, selection != nil else { return }
        shouldAutoTranslateAfterOCR = false
        isOCRPresented = true
        startOCRRecognition()
    }

    // 识别出的文字和译文与截图、拼图、取色值一样记入历史（来源 PastePlus），Windows 版相同。
    func copyOCRTranscript() {
        guard let text = ocrResult?.transcript, !text.isEmpty else { return }
        if ClipboardCoordinator.shared.writeString(text, policy: .ingestOnce(.text(text))) {
            statusMessage = L("已复制 OCR 全文", "Copied full OCR text")
        } else {
            statusMessage = L("无法写入系统剪贴板。", "Could not write to system clipboard.")
        }
    }

    func copyOCRSelection(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if ClipboardCoordinator.shared.writeString(text, policy: .ingestOnce(.text(text))) {
            statusMessage = L("已复制所选文字", "Copied selected text")
        } else {
            statusMessage = L("无法写入系统剪贴板。", "Could not write to system clipboard.")
        }
    }

    func copyTranslation() {
        guard let text = translationResult?.translatedText, !text.isEmpty else { return }
        if ClipboardCoordinator.shared.writeString(text, policy: .ingestOnce(.text(text))) {
            statusMessage = L("已复制译文", "Copied translation")
        } else {
            statusMessage = L("无法写入系统剪贴板。", "Could not write to system clipboard.")
        }
    }

    func ensureTranslatedOverlayRendered() {
        guard translatedOverlayImage == nil,
              !isRenderingTranslatedOverlay,
              let output = translationResult,
              output.scope == .fullTranscript,
              !output.segments.isEmpty,
              let snapshot = currentRenderSnapshot() else {
            return
        }
        let translatedLines = output.segments.map(\.translatedText)
        let sessionID = captureSessionID
        let requestID = output.requestID
        let targetSelection = snapshot.selection
        isRenderingTranslatedOverlay = true
        translationRenderTask?.cancel()
        translationRenderTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let blocks = await self.resolveStructuredOCRBlocks(for: targetSelection, snapshot: snapshot).blocks
            guard !Task.isCancelled,
                  self.captureSessionID == sessionID,
                  self.translationResult?.requestID == requestID else {
                self.isRenderingTranslatedOverlay = false
                return
            }
            guard !blocks.isEmpty else {
                self.isRenderingTranslatedOverlay = false
                self.translationRenderTask = nil
                return
            }
            let work = Task.detached(priority: .userInitiated) { () -> CGImage? in
                autoreleasepool {
                    guard !Task.isCancelled,
                          let cropped = Self.cropImage(snapshot: snapshot) else {
                        return nil
                    }
                    guard !Task.isCancelled else { return nil }
                    return ScreenshotInPlaceTranslationRenderer.renderCGImageOnly(
                        cropped: cropped,
                        blocks: blocks,
                        translatedLines: translatedLines
                    )
                }
            }
            let renderedCG = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard !Task.isCancelled,
                  self.captureSessionID == sessionID,
                  self.translationResult?.requestID == requestID else {
                self.isRenderingTranslatedOverlay = false
                return
            }
            self.isRenderingTranslatedOverlay = false
            self.translationRenderTask = nil
            guard let renderedCG else { return }
            self.translatedOverlayCGImage = renderedCG
            self.translatedOverlayImage = NSImage(
                cgImage: renderedCG,
                size: NSSize(width: renderedCG.width, height: renderedCG.height)
            )
        }
    }

    func copyTranslatedImage() {
        if let pngData = translatedOverlayPNGData {
            if ClipboardCoordinator.shared.writePNG(pngData, policy: .ingestOnce(.image(data: pngData, fileExtension: "png"))) {
                statusMessage = L("已复制原位译文图", "Copied translated image")
            } else {
                statusMessage = L("无法写入系统剪贴板。", "Could not write to system clipboard.")
            }
            return
        }
        guard canRenderTranslatedOverlay,
              let output = translationResult,
              let snapshot = currentRenderSnapshot() else { return }
        let existingCG = translatedOverlayCGImage
        let translatedLines = output.segments.map(\.translatedText)
        let sessionID = captureSessionID
        let requestID = output.requestID
        let targetSelection = snapshot.selection
        statusMessage = L("正在生成原位译文图…", "Rendering translated image…")
        Task { @MainActor [weak self] in
            guard let self else { return }
            let blocks = existingCG == nil
                ? await self.resolveStructuredOCRBlocks(for: targetSelection, snapshot: snapshot).blocks
                : []
            struct SendableCG: @unchecked Sendable { let image: CGImage? }
            let preRendered = SendableCG(image: existingCG)
            let result = await Task.detached(priority: .userInitiated) { () -> (cgImage: CGImage, pngData: Data)? in
                autoreleasepool {
                    if let cg = preRendered.image {
                        guard let data = ImageExportEncoder.encode(cg, format: .png) else { return nil }
                        return (cg, data)
                    }
                    guard !blocks.isEmpty,
                          let cropped = Self.cropImage(snapshot: snapshot) else { return nil }
                    return ScreenshotInPlaceTranslationRenderer.renderCGImage(
                        cropped: cropped,
                        blocks: blocks,
                        translatedLines: translatedLines
                    )
                }
            }.value
            guard self.captureSessionID == sessionID,
                  self.translationResult?.requestID == requestID,
                  let result else { return }
            self.translatedOverlayCGImage = result.cgImage
            self.translatedOverlayImage = NSImage(
                cgImage: result.cgImage,
                size: NSSize(width: result.cgImage.width, height: result.cgImage.height)
            )
            self.translatedOverlayPNGData = result.pngData
            if ClipboardCoordinator.shared.writePNG(result.pngData, policy: .ingestOnce(.image(data: result.pngData, fileExtension: "png"))) {
                self.statusMessage = L("已复制原位译文图", "Copied translated image")
            } else {
                self.statusMessage = L("无法写入系统剪贴板。", "Could not write to system clipboard.")
            }
        }
    }

    private func resolveStructuredOCRBlocks(
        for targetSelection: ScreenshotRect,
        snapshot: ScreenshotRenderSnapshot
    ) async -> (blocks: [StructuredOCRBlock], recognitionSeconds: Double) {
        if let cached = cachedStructuredOCRBlocks,
           cached.sessionID == captureSessionID,
           cached.selection == targetSelection {
            return (cached.blocks, 0)
        }
        let sessionID = captureSessionID
        let startedAt = CFAbsoluteTimeGetCurrent()
        let work = Task.detached(priority: .userInitiated) { () -> [StructuredOCRBlock] in
            guard !Task.isCancelled,
                  let cropped = Self.cropImage(snapshot: snapshot) else { return [] }
            guard !Task.isCancelled else { return [] }
            return AgentRuntimeHost.recognizeTextBoxes(in: cropped).map { entry in
                StructuredOCRBlock(
                    text: entry.text,
                    x: Double(entry.box.minX),
                    y: Double(entry.box.minY),
                    width: Double(entry.box.width),
                    height: Double(entry.box.height)
                )
            }
        }
        let blocks = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        let recognitionSeconds = max(0, CFAbsoluteTimeGetCurrent() - startedAt)
        if !Task.isCancelled, captureSessionID == sessionID {
            cachedStructuredOCRBlocks = (sessionID, targetSelection, blocks)
            hasStructuredOCRTable = StructuredOCRFormatter.looksLikeTable(blocks)
        }
        return (blocks, recognitionSeconds)
    }

    private func copyStructuredOCR(
        successMessage: String,
        format: @escaping @Sendable ([StructuredOCRBlock], String) -> String
    ) {
        let transcript = ocrResult?.transcript ?? ""
        guard let snapshot = currentRenderSnapshot() else {
            guard !transcript.isEmpty else { return }
            if ClipboardCoordinator.shared.writeString(transcript, policy: .ingestOnce(.text(transcript))) {
                statusMessage = successMessage
            }
            return
        }
        let sessionID = captureSessionID
        let targetSelection = snapshot.selection
        structuredOCRTask?.cancel()
        statusMessage = LocalAgentTiming.recognitionStatusText(elapsedSeconds: 0)
        // 识别久了（首次准备识别模型）就说明原因，免得用户以为没反应。
        let hintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(LocalAgentTiming.recognitionSlowHintDelay))
            guard !Task.isCancelled, let self, self.captureSessionID == sessionID else { return }
            self.statusMessage = LocalAgentTiming.recognitionStatusText(
                elapsedSeconds: LocalAgentTiming.recognitionSlowHintDelay
            )
        }
        structuredOCRTask = Task { @MainActor [weak self] in
            defer { hintTask.cancel() }
            guard let self else { return }
            let recognition = await self.resolveStructuredOCRBlocks(for: targetSelection, snapshot: snapshot)
            hintTask.cancel()
            guard !Task.isCancelled, self.captureSessionID == sessionID else { return }
            let blocks = recognition.blocks
            let formatted = await Task.detached(priority: .userInitiated) {
                format(blocks, transcript)
            }.value
            guard !Task.isCancelled, self.captureSessionID == sessionID else { return }
            self.structuredOCRTask = nil
            guard !formatted.isEmpty else {
                self.statusMessage = L("未识别到文字", "No text recognized")
                return
            }
            if ClipboardCoordinator.shared.writeString(formatted, policy: .ingestOnce(.text(formatted))) {
                let timing = LocalAgentTiming(totalSeconds: 0).addingRecognition(recognition.recognitionSeconds)
                self.statusMessage = timing.hasRecognitionDetail
                    ? L(
                        "\(successMessage) · 识别 \(LocalAgentTiming.formatSeconds(recognition.recognitionSeconds))",
                        "\(successMessage) · OCR \(LocalAgentTiming.formatSeconds(recognition.recognitionSeconds))"
                    )
                    : successMessage
            } else {
                self.statusMessage = L("无法写入系统剪贴板。", "Could not write to system clipboard.")
            }
        }
    }

    func copyOCRAsMarkdownTable() {
        copyStructuredOCR(successMessage: L("已复制为 Markdown 表格", "Copied as Markdown table")) { blocks, transcript in
            blocks.isEmpty ? transcript : StructuredOCRFormatter.formatTable(blocks, format: .markdown)
        }
    }

    func copyOCRAsTSVTable() {
        copyStructuredOCR(successMessage: L("已复制为 TSV 表格（可直接贴入 Excel）", "Copied as TSV table")) { blocks, transcript in
            blocks.isEmpty ? transcript : StructuredOCRFormatter.formatTable(blocks, format: .tsv)
        }
    }

    func copyOCRAsCleanCode() {
        copyStructuredOCR(successMessage: L("已去除行号并复制代码", "Copied code without line numbers")) { blocks, transcript in
            blocks.isEmpty ? transcript : StructuredOCRFormatter.formatCode(blocks)
        }
    }

    func requestFullTranslation() {
        guard let text = ocrResult?.transcript, !text.isEmpty else { return }
        requestTranslation(text, scope: .fullTranscript)
    }

    func requestSelectionTranslation(_ text: String) {
        requestTranslation(text, scope: .selection)
    }

    func retryTranslation() {
        guard let request = translationRequest else { return }
        requestTranslation(request.text, scope: request.scope)
    }

    func finishTranslation(
        requestID: UUID,
        result: Result<ScreenshotTranslationResult, Error>
    ) {
        guard translationRequest?.id == requestID else { return }
        let recognitionSeconds = translationRequest?.recognitionSeconds
        restoreTranslationPanelLevel()
        switch result {
        case let .success(rawOutput):
            let output = ScreenshotTranslationResult(
                requestID: rawOutput.requestID,
                sourceText: rawOutput.sourceText,
                translatedText: rawOutput.translatedText,
                scope: rawOutput.scope,
                pair: rawOutput.pair,
                segments: rawOutput.segments,
                providerName: rawOutput.providerName,
                timing: rawOutput.timing?.addingRecognition(recognitionSeconds)
            )
            translationResult = output
            translationState = .ready(output.scope)
            translatedOverlayCGImage = nil
            translatedOverlayImage = nil
            translatedOverlayPNGData = nil
            isRenderingTranslatedOverlay = false
            if translationDisplayMode == .inPlaceImage {
                ensureTranslatedOverlayRendered()
            }
        case let .failure(error):
            let failureMeta: (providerName: String, elapsed: Double)?
            if case let .translating(_, providerName, _, startedAt, _, recognition) = translationState {
                failureMeta = (providerName, max(0, Date().timeIntervalSince(startedAt)) + (recognition ?? 0))
            } else {
                failureMeta = nil
            }
            translationRenderTask?.cancel()
            translationRenderTask = nil
            isRenderingTranslatedOverlay = false
            translatedOverlayCGImage = nil
            translationResult = nil
            translatedOverlayImage = nil
            translatedOverlayPNGData = nil
            if let meta = failureMeta {
                let elapsed = LocalAgentTiming(totalSeconds: meta.elapsed).shortSummary
                translationState = .failed(L(
                    "\(meta.providerName) 翻译失败（\(elapsed)）：\(error.localizedDescription)",
                    "\(meta.providerName) translation failed (\(elapsed)): \(error.localizedDescription)"
                ))
            } else {
                translationState = .failed(L("翻译失败：\(error.localizedDescription)", "Translation failed: \(error.localizedDescription)"))
            }
        }
    }

    func setPreparingTranslationLanguages(_ preparing: Bool) {
        if preparing {
            guard translationPreviousPanelLevel == nil, let panel = activeOverlayPanel else { return }
            translationPreviousPanelLevel = panel.level
            setAllOverlayPanelsLevel(.normal)
        } else {
            restoreTranslationPanelLevel()
        }
    }

    private func requestTranslation(_ rawText: String, scope: ScreenshotTranslationScope) {
        guard let provider = resolvedTranslationProvider else {
            translationState = .failed(L("系统翻译需要 macOS 15 或更高版本，或在「设置 → 截图」选择已配置的 AI 模型端点。", "System Translation requires macOS 15+, or choose a model endpoint in Settings → Screenshot."))
            return
        }
        guard !isTranslationInProgress else { return }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        if case let .localAgent(.endpoint(endpoint)) = provider,
           let appState,
           !appState.settings.hasAcceptedRemoteAgentPrivacyNotice,
           let url = URL(string: endpoint.baseURL),
           let host = url.host,
           !ModelEndpointPolicy.isLoopbackHost(host) {
            let sessionID = captureSessionID
            let restoreOverlay = suspendOverlayForModalDialog()
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = L(
                "首次使用远程模型翻译隐私提示",
                "Remote Model Translation Privacy Notice"
            )
            alert.informativeText = L(
                "即将把截图识别到的文字发送到你配置的远程模型「\(endpoint.name)」（\(host)）进行翻译。你可以在「设置 → 截图」切换为系统离线翻译或本机 Ollama。",
                "OCR text from this capture will be sent to your configured remote endpoint \"\(endpoint.name)\" (\(host)) for translation. You can switch to System Translation or local Ollama in Settings → Screenshot."
            )
            alert.addButton(withTitle: L("了解并继续", "Continue"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            let response = alert.runModal()
            restoreOverlay()
            guard captureSessionID == sessionID, phase == .annotating else { return }
            guard response == .alertFirstButtonReturn else {
                translationState = .failed(L(
                    "已取消远程模型翻译：尚未确认远程隐私提示。",
                    "Remote translation canceled: privacy notice not accepted."
                ))
                return
            }
            appState.updateSettings { $0.hasAcceptedRemoteAgentPrivacyNotice = true }
        }

        translationTask?.cancel()
        translationTask = nil
        translationRenderTask?.cancel()
        translationRenderTask = nil
        isRenderingTranslatedOverlay = false
        translatedOverlayCGImage = nil
        translatedOverlayImage = nil
        translatedOverlayPNGData = nil
        let providerName = provider.displayName
        let isCLIProvider = provider.isCLI
        translationDisplayMode = .text
        statusMessage = nil

        let sessionID = captureSessionID
        let snapshotForBlocks = scope == .fullTranscript ? currentRenderSnapshot() : nil
        if snapshotForBlocks != nil {
            translationState = .recognizingText(scope, providerName: providerName, startedAt: Date())
        } else {
            translationState = .translating(
                scope,
                providerName: providerName,
                isCLI: isCLIProvider,
                startedAt: Date(),
                modelPhaseStartedAt: nil
            )
        }
        translationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let segments: [ScreenshotTranslationSegment]
            var recognitionSeconds: Double?
            if scope == .fullTranscript, let snapshot = snapshotForBlocks {
                let recognition = await self.resolveStructuredOCRBlocks(for: snapshot.selection, snapshot: snapshot)
                guard !Task.isCancelled, self.captureSessionID == sessionID else { return }
                recognitionSeconds = recognition.recognitionSeconds
                let blocks = recognition.blocks
                if !blocks.isEmpty, blocks.count <= 80 {
                    segments = blocks.map { ScreenshotTranslationSegment(id: UUID(), sourceText: $0.text) }
                } else {
                    segments = []
                }
                // 识别结束才开始计翻译服务的调用时间，识别耗时不算到翻译服务头上。
                self.translationState = .translating(
                    scope,
                    providerName: providerName,
                    isCLI: isCLIProvider,
                    startedAt: Date(),
                    modelPhaseStartedAt: nil,
                    recognitionSeconds: recognitionSeconds
                )
            } else {
                segments = []
            }

            let request = ScreenshotTranslationRequest(
                text: text,
                scope: scope,
                segments: segments,
                recognitionSeconds: recognitionSeconds
            )
            self.translationRequest = request
            self.translationResult = nil

            if case let .localAgent(agentTarget) = provider {
                let sourceTexts = segments.isEmpty ? [text] : segments.map(\.sourceText)
                let pair = request.pair
                do {
                    let response = try await LocalAgentTranslationService.translateTexts(
                        sourceTexts,
                        sourceLanguage: pair.source.identifier,
                        targetLanguage: pair.target.identifier,
                        target: agentTarget,
                        preference: self.appState.flatMap { agentTarget.defaultPreference(in: $0.settings) },
                        onEvent: { [weak self] event in
                            guard event.marksModelPhaseStart else { return }
                            Task { @MainActor [weak self] in
                                guard let self,
                                      self.captureSessionID == sessionID,
                                      self.translationRequest?.id == request.id,
                                      case let .translating(curScope, curProvider, curIsCLI, curStartedAt, nil, curRecognition) = self.translationState else {
                                    return
                                }
                                self.translationState = .translating(
                                    curScope,
                                    providerName: curProvider,
                                    isCLI: curIsCLI,
                                    startedAt: curStartedAt,
                                    modelPhaseStartedAt: Date(),
                                    recognitionSeconds: curRecognition
                                )
                            }
                        }
                    )
                    guard !Task.isCancelled,
                          self.captureSessionID == sessionID,
                          self.translationRequest?.id == request.id else { return }
                    self.translationTask = nil
                    let translated = response.translations
                    let mappedSegments: [ScreenshotTranslatedSegment] = segments.enumerated().map { idx, seg in
                        let target = idx < translated.count ? translated[idx] : seg.sourceText
                        return ScreenshotTranslatedSegment(id: seg.id, sourceText: seg.sourceText, translatedText: target)
                    }
                    let joined = mappedSegments.isEmpty
                        ? translated.joined(separator: "\n")
                        : mappedSegments.map(\.translatedText).joined(separator: "\n")
                    let output = ScreenshotTranslationResult(
                        requestID: request.id,
                        sourceText: text,
                        translatedText: joined,
                        scope: scope,
                        pair: pair,
                        segments: mappedSegments,
                        providerName: providerName,
                        timing: response.timing
                    )
                    self.finishTranslation(requestID: request.id, result: .success(output))
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled,
                          self.captureSessionID == sessionID,
                          self.translationRequest?.id == request.id else { return }
                    self.translationTask = nil
                    self.finishTranslation(requestID: request.id, result: .failure(error))
                }
            } else {
                self.translationTask = nil
            }
        }
    }

    private func startOCRRecognition() {
        ocrTask?.cancel()
        ocrTask = nil
        let requestID = UUID()
        ocrRequestID = requestID
        ocrResult = nil
        translationRequest = nil
        translationResult = nil
        translatedOverlayImage = nil
        translatedOverlayPNGData = nil
        translationDisplayMode = .text
        translationState = .idle
        guard let snapshot = currentRenderSnapshot(),
              let cropped = Self.cropImage(snapshot: snapshot) else {
            shouldAutoTranslateAfterOCR = false
            ocrState = .failed(L("无法读取当前截图选区。", "Unable to read the current screenshot selection."))
            return
        }

        ocrSelection = selection
        ocrState = .recognizing
        let sessionID = captureSessionID
        let requestedSelection = selection
        let preferredLocales = preferredOCRLocales

        ocrTask = Task { @MainActor [weak self] in
            do {
                let result = try await ScreenshotOCRService.recognize(
                    cropped,
                    preferredLocales: preferredLocales
                )
                guard let self,
                      !Task.isCancelled,
                      self.captureSessionID == sessionID,
                      self.ocrRequestID == requestID,
                      self.ocrSelection == requestedSelection else { return }
                self.ocrTask = nil
                self.ocrResult = result
                self.ocrState = result.transcript.isEmpty ? .empty : .ready
                let shouldAutoTranslate = self.shouldAutoTranslateAfterOCR
                self.shouldAutoTranslateAfterOCR = false
                let hasText = !result.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if shouldAutoTranslate, hasText, self.isOCRPresented {
                    self.requestFullTranslation()
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      self.captureSessionID == sessionID,
                      self.ocrRequestID == requestID,
                      self.ocrSelection == requestedSelection else { return }
                self.ocrTask = nil
                self.ocrResult = nil
                self.shouldAutoTranslateAfterOCR = false
                self.ocrState = .failed(L("文字识别失败：\(error.localizedDescription)", "Text recognition failed: \(error.localizedDescription)"))
            }
        }
    }

    private var preferredOCRLocales: [String] {
        var values = AppLocalization.current == .zhHant
            ? ["en-US", "zh-Hant", "zh-Hans"]
            : ["en-US", "zh-Hans", "zh-Hant"]
        values.append(contentsOf: Locale.preferredLanguages)
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private func invalidateOCRCache() {
        ocrTask?.cancel()
        ocrTask = nil
        structuredOCRTask?.cancel()
        structuredOCRTask = nil
        cachedStructuredOCRBlocks = nil
        hasStructuredOCRTable = false
        translationTask?.cancel()
        translationTask = nil
        translationRenderTask?.cancel()
        translationRenderTask = nil
        isRenderingTranslatedOverlay = false
        translatedOverlayCGImage = nil
        ocrRequestID = UUID()
        ocrSelection = nil
        ocrResult = nil
        ocrState = .idle
        shouldAutoTranslateAfterOCR = false
        isOCRPresented = false
        translationRequest = nil
        translationResult = nil
        translatedOverlayImage = nil
        translatedOverlayPNGData = nil
        translationDisplayMode = .text
        translationState = .idle
        restoreTranslationPanelLevel()
    }

    private func restoreTranslationPanelLevel() {
        guard let previousLevel = translationPreviousPanelLevel else { return }
        translationPreviousPanelLevel = nil
        restoreAllOverlayPanelsLevel(previousLevel)
    }

    /// 当前会话的输出外观参数是否与用户保存的全局默认一致。
    var sessionFramingMatchesSavedDefault: Bool {
        let saved = appState?.settings.screenshotStyle ?? .default
        return currentSessionStyle.matchesAppearance(of: saved)
    }

    func toggleFramingPopover() {
        guard phase == .annotating, selection != nil else { return }
        if isFramingPopoverPresented {
            dismissFramingPopover()
        } else {
            dismissRecordPopover()
            isAgentDockPresented = false
            isFramingPopoverPresented = true
            setCursor(.arrow)
            refreshAutoBackdropStopsIfNeeded()
        }
    }

    func dismissFramingPopover() {
        isFramingPopoverPresented = false
        framingPopoverFrame = .zero
    }

    func updateSessionCornerRadius(_ value: Double) {
        liveCornerRadius = min(
            max(value, Self.cornerRadiusRange.lowerBound),
            Self.cornerRadiusRange.upperBound
        )
    }

    func updateSessionContentPadding(_ value: Double) {
        liveContentPadding = min(
            max(value, Self.contentPaddingRange.lowerBound),
            Self.contentPaddingRange.upperBound
        )
    }

    func updateSessionShadowEnabled(_ enabled: Bool) {
        liveShadowEnabled = enabled
    }

    func updateSessionBackdropPreset(_ preset: ScreenshotBackdropPreset) {
        let wasNone = liveBackdropPreset == .none
        liveBackdropPreset = preset
        // 从「无背景」首次切到背景预设时，若留白/圆角仍为 0，温和给出推荐起点，之后用户仍可自由拉回 0。
        if wasNone, preset != .none {
            if liveContentPadding < 1 {
                liveContentPadding = 28
            }
            if liveCornerRadius < 1 {
                liveCornerRadius = 12
            }
            if !liveShadowEnabled {
                liveShadowEnabled = true
            }
        }
        refreshAutoBackdropStopsIfNeeded()
    }

    func updateSessionWindowChrome(_ chrome: ScreenshotWindowChrome) {
        let wasNone = liveWindowChrome == .none
        liveWindowChrome = chrome
        if wasNone, chrome != .none, liveCornerRadius < 1 {
            liveCornerRadius = 10
        }
    }

    func updateSessionCardBorderEnabled(_ enabled: Bool) {
        liveCardBorderEnabled = enabled
    }

    func updateSessionBackdropAspectRatio(_ ratio: ScreenshotBackdropAspectRatio) {
        liveBackdropAspectRatio = ratio
    }

    /// 一键还原为干净直出（仅当前会话生效，不改全局默认）。
    func resetSessionFraming() {
        liveCornerRadius = 0
        liveContentPadding = 0
        liveShadowEnabled = false
        liveBackdropPreset = .none
        liveWindowChrome = .none
        liveCardBorderEnabled = false
        liveBackdropAspectRatio = .adaptive
        liveAutoBackdropStops = nil
        autoBackdropTask?.cancel()
        autoBackdropTask = nil
    }

    /// 显式将当前外观参数保存为全局默认，不覆盖与外观无关的标注习惯设置。
    func saveSessionFramingAsDefault() {
        let corner = liveCornerRadius
        let padding = liveContentPadding
        let shadow = liveShadowEnabled
        let backdrop = liveBackdropPreset
        let chrome = liveWindowChrome
        let border = liveCardBorderEnabled
        let aspect = liveBackdropAspectRatio
        appState?.updateSettings { settings in
            settings.screenshotStyle.cornerRadius = corner
            settings.screenshotStyle.contentPadding = padding
            settings.screenshotStyle.shadowEnabled = shadow
            settings.screenshotStyle.backdropPreset = backdrop
            settings.screenshotStyle.windowChrome = chrome
            settings.screenshotStyle.cardBorderEnabled = border
            settings.screenshotStyle.backdropAspectRatio = aspect
        }
        framingSavedFeedbackTask?.cancel()
        framingDefaultSavedFeedback = true
        framingSavedFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.framingDefaultSavedFeedback = false
        }
    }

    /// 当启用「自动取色」背景时，从当前选区实时采样边缘主色用于画布预览。
    func refreshAutoBackdropStopsIfNeeded() {
        autoBackdropTask?.cancel()
        autoBackdropTask = nil
        guard phase == .annotating,
              liveBackdropPreset == .autoDominant,
              let snapshot = currentRenderSnapshot(style: currentSessionStyle) else {
            if liveBackdropPreset != .autoDominant {
                liveAutoBackdropStops = nil
            }
            return
        }
        let sessionID = captureSessionID
        autoBackdropTask = Task { @MainActor [weak self] in
            let computed = await Task.detached(priority: .userInitiated) { () -> ScreenshotBackdropGradientStops? in
                guard let cropped = Self.cropImage(snapshot: snapshot) else { return nil }
                let stops = ScreenshotRenderer.dominantBackdropStops(for: cropped)
                return ScreenshotBackdropGradientStops(start: stops.start, end: stops.end)
            }.value
            guard !Task.isCancelled,
                  let self,
                  self.captureSessionID == sessionID,
                  self.liveBackdropPreset == .autoDominant else { return }
            self.liveAutoBackdropStops = computed
        }
    }

    func updateStrokeWidth(_ value: Double) {
        strokeWidthNormalized = min(
            max(value, Self.strokeWidthRange.lowerBound),
            Self.strokeWidthRange.upperBound
        )
        rememberToolSizes()
        persistSessionStyle()
    }

    func updateTextFontSize(_ value: Double) {
        textFontNormalized = min(
            max(value, Self.textFontRange.lowerBound),
            Self.textFontRange.upperBound
        )
        textDraft?.fontSizeNormalized = textFontNormalized
        rememberToolSizes()
        persistSessionStyle()
    }

    func updateArrowCurved(_ enabled: Bool) {
        arrowCurved = enabled
        persistSessionStyle()
    }

    func updateLineStyle(_ style: ScreenshotLineStyle) {
        lineStyle = style
        persistSessionStyle()
    }

    func updateRectangleCornerRadius(_ value: Double) {
        rectangleCornerRadius = min(
            max(value, Self.rectangleCornerRadiusRange.lowerBound),
            Self.rectangleCornerRadiusRange.upperBound
        )
        persistSessionStyle()
    }

    func updateHighlighterStyle(_ style: ScreenshotHighlighterStyle) {
        highlighterStyle = style
        persistSessionStyle()
    }

    func updateHighlighterOpacity(_ value: Double) {
        highlighterOpacity = ScreenshotStyle.clampedHighlighterOpacity(value)
        persistSessionStyle()
    }

    func updateEraserMode(_ mode: ScreenshotEraserMode) {
        eraserMode = mode
        persistSessionStyle()
    }


    private func rememberToolSizes() {
        guard let toolSizeDisplayKey else { return }
        toolSizesByDisplay[toolSizeDisplayKey] = ScreenshotToolSizes(
            strokeWidthNormalized: strokeWidthNormalized,
            textFontNormalized: textFontNormalized
        )
    }

    private func applyToolSizes(for key: String?) {
        let sizes = currentSessionStyle.toolSizes(forDisplay: key)
        strokeWidthNormalized = sizes.strokeWidthNormalized
        textFontNormalized = sizes.textFontNormalized
    }

    /// 同一分辨率与缩放倍率的屏幕共享一组标注尺寸。
    private static func toolSizeDisplayKey(for screen: NSScreen) -> String {
        ScreenshotDisplayProfile.key(
            pointWidth: Double(screen.frame.width),
            pointHeight: Double(screen.frame.height),
            scale: Double(screen.backingScaleFactor)
        )
    }

    func updateMosaicBlockSize(_ value: Double) {
        let clamped = min(
            max(value, Self.mosaicBlockSizeRange.lowerBound),
            Self.mosaicBlockSizeRange.upperBound
        )
        guard rebuildMosaicPreviews(blockSize: clamped) else {
            statusMessage = L("无法生成马赛克预览。", "Unable to generate mosaic preview.")
            return
        }
        mosaicBlockSize = clamped
        persistSessionStyle()
    }

    func selectAnnotationTool(_ kind: ScreenshotAnnotationKind) {
        guard commitTextDraft() else { return }
        if isOCRPresented {
            closeOCR()
        }
        if kind == .mosaic, mosaicPreviewImage == nil {
            guard rebuildMosaicPreviews(blockSize: mosaicBlockSize) else {
                statusMessage = L("无法生成马赛克预览。", "Unable to generate mosaic preview.")
                return
            }
        }
        annotationTool = kind
        if rememberedAnnotationTool != kind {
            rememberedAnnotationTool = kind
            persistSessionStyle()
        }
    }

    /// 进入标注时选中工具：按设置沿用上次的工具或用默认工具；马赛克预览生成失败时退回矩形。
    private func restoreAnnotationTool() {
        annotationTool = currentSessionStyle.startingAnnotationTool
        guard annotationTool == .mosaic, mosaicPreviewImage == nil else { return }
        if !rebuildMosaicPreviews(blockSize: mosaicBlockSize) {
            annotationTool = .rectangle
        }
    }

    /// 改颜色：正在输入的文字草稿只改草稿；否则立即改点选的标注，没有点选时改最新添加的标注（可撤销），
    /// 同时作为之后新标注的颜色。
    func updateAnnotationColor(_ color: ScreenshotAnnotationColor) {
        if textDraft?.annotationID != nil, !commitTextDraft() { return }
        annotationColor = color
        if !color.isPreset { customAnnotationColor = color }
        // 记住颜色，下次截图时默认还是它。
        persistSessionStyle()
        if textDraft != nil {
            textDraft?.color = color
            return
        }
        guard phase == .annotating,
              let index = ScreenshotAnnotationRecolor.targetIndex(
                  in: annotations,
                  selectedID: selectedAnnotationID,
                  color: color
              ) else { return }
        recordUndoCheckpoint()
        annotations[index].color = color
        persistActiveRegionState()
    }

    /// 色盘里选好的颜色：成为色板最后一格，并像点色板一样立即生效。
    func pickCustomAnnotationColor(_ color: ScreenshotAnnotationColor) {
        updateAnnotationColor(color)
    }

    func toggleColorPicker() {
        guard phase == .annotating else { return }
        if isPickingColor {
            stopColorPicker(copy: false)
        } else {
            beginColorPicker()
        }
    }

    func beginColorPicker() {
        guard phase == .annotating else { return }
        guard commitTextDraft() else { return }
        closeOCR()
        dismissRecordPopover()
        isAgentDockPresented = false
        isPickingColor = true
        dragSession = nil
        draftAnnotation = nil
        isDraggingMove = false
        hoverTarget = .none
        pickedFormat = appState?.settings.pickedColorFormat ?? .hex
        let mouse = NSEvent.mouseLocation
        pickPointerLocation = mouse
        updatePickedPreview(at: mouse)
        applyCursor(for: .none, dragging: false)
    }

    func stopColorPicker(copy: Bool) {
        guard isPickingColor else { return }
        if copy, let color = pickedPreview {
            let text = PickedColorFormatting.string(color, format: pickedFormat)
            ClipboardCoordinator.shared.writeString(
                text,
                policy: .ingestOnce(.text(text))
            )
            statusMessage = L("已复制 \(text)", "Copied \(text)")
        }
        isPickingColor = false
        pickedPreview = nil
        pickLoupePixels = []
        applyCursor(for: hoverTarget, dragging: false)
    }

    func cyclePickedColorFormat() {
        guard isPickingColor else { return }
        pickedFormat = pickedFormat.next
        appState?.updateSettings { $0.pickedColorFormat = pickedFormat }
    }

    func undo() {
        guard commitTextDraft() else { return }
        guard phase == .annotating, let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
        if annotations.contains(where: { $0.kind == .mosaic }) {
            ensureMosaicPreviewReady()
        }
        draftAnnotation = nil
        textDraft = nil
        persistActiveRegionState()
    }

    func redo() {
        guard commitTextDraft() else { return }
        guard phase == .annotating, let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        if annotations.contains(where: { $0.kind == .mosaic }) {
            ensureMosaicPreviewReady()
        }
        draftAnnotation = nil
        textDraft = nil
        persistActiveRegionState()
    }

    /// 编辑文字标注时，快速粘贴的文本插入输入框光标处，而不是粘贴到其他应用。
    /// 返回 true 表示已由截图接管（包括非文本记录的提示）。
    func insertQuickPasteIntoTextDraft(_ record: ClipboardRecord) -> Bool {
        guard phase == .annotating, textDraft != nil else { return false }
        guard let raw = record.text ?? record.urlString, !raw.isEmpty else {
            statusMessage = L("文字标注只能粘贴文本", "Text annotations only accept text")
            NSSound.beep()
            return true
        }
        if let editor = activeOverlayPanel?.firstResponder as? NSTextView {
            editor.insertText(raw, replacementRange: editor.selectedRange())
        } else {
            updateTextDraft((textDraft?.text ?? "") + raw)
        }
        return true
    }

    func updateTextDraft(_ text: String) {
        guard var draft = textDraft else { return }
        draft.text = text
        textDraft = draft
    }

    /// 组词期间不提交；一次完整编辑仅产生一个撤销节点。
    @discardableResult
    func commitTextDraft() -> Bool {
        guard let draft = textDraft else { return true }
        guard !PanelEventRouting.hasMarkedText(in: activeOverlayPanel) else { return false }
        guard phase == .annotating, let selection else {
            textDraft = nil
            return true
        }
        let trimmed = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            textDraft = nil
            return true
        }
        let frame = ScreenshotTextLayout.frame(
            text: trimmed,
            sequenceNumber: draft.sequenceNumber,
            fontSize: max(10, draft.fontSizeNormalized * min(selection.width, selection.height)),
            anchor: CGPoint(x: draft.anchorX * selection.width, y: draft.anchorY * selection.height),
            selectionSize: CGSize(width: selection.width, height: selection.height)
        )
        guard frame.maxX + ScreenshotTextLayout.horizontalPadding <= selection.width,
              frame.maxY + ScreenshotTextLayout.verticalPadding <= selection.height else {
            statusMessage = L("文字超出截图范围，请缩小字号或减少内容。", "Text exceeds the screenshot bounds. Reduce font size or shorten the text.")
            return false
        }
        statusMessage = nil
        textDraft = nil
        let startX = frame.minX / selection.width
        let startY = frame.minY / selection.height
        let endX = frame.maxX / selection.width
        let endY = frame.maxY / selection.height
        if let annotationID = draft.annotationID {
            guard let index = annotations.firstIndex(where: { $0.id == annotationID }) else { return true }
            let original = annotations[index]
            selectedAnnotationID = annotationID
            guard trimmed != original.text || draft.fontSizeNormalized != original.lineWidthNormalized
                || startX != original.startX || startY != original.startY
                || endX != original.endX || endY != original.endY else {
                return true
            }
            var edited = original.replacingText(
                trimmed,
                endX: endX,
                endY: endY,
                lineWidthNormalized: draft.fontSizeNormalized
            )
            edited.startX = startX
            edited.startY = startY
            recordUndoCheckpoint()
            annotations[index] = edited
        } else {
            recordUndoCheckpoint()
            annotations.append(
                ScreenshotAnnotation(
                    kind: .text,
                    startX: startX,
                    startY: startY,
                    endX: endX,
                    endY: endY,
                    lineWidthNormalized: draft.fontSizeNormalized,
                    text: trimmed,
                    color: draft.color,
                    sequenceNumber: draft.sequenceNumber
                )
            )
            selectedAnnotationID = annotations.last?.id
        }
        persistActiveRegionState()
        return true
    }

    func cancelTextDraft() {
        textDraft = nil
    }

    func toggleNumberedText() {
        guard commitTextDraft() else { return }
        numberedTextEnabled.toggle()
        persistSessionStyle()
    }

    func setToolbarManualCenter(_ center: CGPoint?) {
        toolbarManualCenter = center
    }

    func resetToolbarManualCenter() {
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
    }

    func setToolbarDragging(_ dragging: Bool) {
        if dragging && showRecordPopover {
            dismissRecordPopover()
            isAgentDockPresented = false
        }
        guard isDraggingToolbar != dragging else { return }
        isDraggingToolbar = dragging
        if dragging {
            setCursor(.closedHand)
        } else {
            let mouse = NSEvent.mouseLocation
            if annotationToolbarDragHandleFrame.contains(mouse) {
                setCursor(.openHand)
            } else {
                applyCursor(for: hoverTarget, dragging: false)
            }
        }
    }

    // MARK: - Pointer handling (screen coordinates)

    func pointerMoved(to location: NSPoint) {
        let x = Double(location.x)
        let y = Double(location.y)

        if isPickingColor {
            pickPointerLocation = location
            updatePickedPreview(at: location)
            applyCursor(for: .none, dragging: false)
            return
        }

        if isOCRPresented {
            if hoverTarget != .none {
                hoverTarget = .none
            }
            setCursor(.arrow)
            return
        }

        switch phase {
        case .selecting:
            guard dragSession == nil else { return }
            pointerMovementGeneration += 1
            if hoverTarget != .none {
                hoverTarget = .none
            }
            applyCursor(for: .none, dragging: false)
            if isScrollLevelLocked,
               let candidatePoint = uiElementCandidatePoint,
               hypot(
                   Double(location.x - candidatePoint.x),
                   Double(location.y - candidatePoint.y)
               ) <= Self.uiElementScrollLockedMovementThreshold,
               hoverSnapTarget?.rect.contains(x: x, y: y) == true {
                return
            }
            clearScrollSnapState()
            handleSelectingPointerMove(to: location)

        case .annotating:
            if isDraggingToolbar {
                setCursor(.closedHand)
                return
            }
            guard dragSession == nil else { return }
            // Keep system pointer over toolbar chrome; grip handle shows openHand.
            if isPointerOverAnnotationChrome(x: x, y: y) {
                if hoverTarget != .none {
                    hoverTarget = .none
                }
                if annotationToolbarDragHandleFrame.contains(CGPoint(x: x, y: y)) {
                    setCursor(.openHand)
                } else {
                    setCursor(.arrow)
                }
                return
            }
            updateAnnotatingHover(x: x, y: y)
            applyCursor(for: hoverTarget, dragging: false)

        case .idle, .exporting, .scrollingCapture:
            break
        }
    }

    func pointerDown(at location: NSPoint) {
        guard !isRestoringSnapshot else { return }
        let x = Double(location.x)
        let y = Double(location.y)

        if isPickingColor {
            updatePickedPreview(at: location)
            stopColorPicker(copy: true)
            return
        }

        if isOCRPresented {
            return
        }

        switch phase {
        case .selecting:
            // Keep hoverSnapTarget intact until mouse-up or drag start so a click
            // never flashes the dim overlay for one frame.
            dragSession = .selectingRegion(start: (x, y))
            draftSelection = nil
            hoverTarget = .none

        case .annotating:
            if isDraggingToolbar {
                return
            }
            // Clicks on the annotation toolbar / popover are handled by SwiftUI — don't start draws.
            if isPointerOverAnnotationChrome(x: x, y: y) {
                return
            }
            if isFramingPopoverPresented {
                dismissFramingPopover()
                return
            }
            // Finish open text editor when clicking elsewhere.
            guard commitTextDraft() else { return }
            guard let selection else { return }
            selectedAnnotationID = nil
            // Long-image / pin-edit fit rect is fixed (not resizable/movable).
            if !isLongImageSession, !isEditingPin,
               let handle = ScreenshotSelectionResize.handle(
                   atX: x,
                   y: y,
                   in: selection,
                   bounds: displayBoundsRect(at: location)
               ) {
                invalidateOCRCache()
                dragSession = .resizingSelection(
                    origin: selection,
                    annotations: annotations,
                    handle: handle
                )
                hoverTarget = .resize(handle)
                isDraggingMove = true
                updateToolbarDimmingForActiveDrag(active: true)
                applyCursor(for: hoverTarget, dragging: true)
                return
            }
            if selection.contains(x: x, y: y) {
                if annotationTool == .eraser {
                    if eraserMode == .vector {
                        let snapshot = annotations
                        let didErase = eraseAnnotationsAlongSegment(from: (x, y), to: (x, y), in: selection)
                        dragSession = .erasingVector(
                            snapshotBefore: snapshot,
                            lastScreenPoint: (x, y),
                            didMutate: didErase
                        )
                    } else {
                        dragSession = .drawingRestoreMask
                        penStroke = [normalizedPoint(x: x, y: y, in: selection)]
                        lastPenScreenPoint = (x, y)
                        draftAnnotation = restoreMaskAnnotation(points: penStroke, in: selection)
                    }
                    isDraggingMove = false
                    hoverTarget = .none
                    applyCursor(for: .none, dragging: true)
                    return
                }
            }
            if let hit = hitAnnotation(atScreenX: x, y: y, selection: selection) {
                selectedAnnotationID = hit.id
                annotationSelectionFeedbackID = UUID()
                dragSession = .movingAnnotation(id: hit.id, origin: hit, start: (x, y))
                hoverTarget = .annotation(hit.id)
                isDraggingMove = true
                applyCursor(for: hoverTarget, dragging: true)
                return
            }
            if !isLongImageSession, !isEditingPin, isSelectionMoveZone(x: x, y: y, selection: selection) {
                invalidateOCRCache()
                dragSession = .movingSelection(origin: selection, start: (x, y))
                hoverTarget = .selection
                isDraggingMove = true
                updateToolbarDimmingForActiveDrag(active: true)
                applyCursor(for: .selection, dragging: true)
                return
            }
            if selection.contains(x: x, y: y) {
                if annotationTool == .text {
                    beginTextDraft(atScreenX: x, y: y, selection: selection)
                    isDraggingMove = false
                    hoverTarget = .none
                    applyCursor(for: .none, dragging: false)
                    return
                }
                if annotationTool == .stepStamp {
                    dragSession = .placingStepStamp
                    draftAnnotation = annotation(
                        kind: .stepStamp,
                        from: (x, y),
                        to: (x, y),
                        in: selection
                    )
                    isDraggingMove = false
                    hoverTarget = .none
                    applyCursor(for: .none, dragging: false)
                    return
                }
                if annotationTool == .pen {
                    dragSession = .drawingPen
                    penStroke = [normalizedPoint(x: x, y: y, in: selection)]
                    lastPenScreenPoint = (x, y)
                    draftAnnotation = penAnnotation(points: penStroke, in: selection)
                    isDraggingMove = false
                    hoverTarget = .none
                    applyCursor(for: .none, dragging: false)
                    return
                }
                if annotationTool == .highlighter && highlighterStyle == .freehand {
                    dragSession = .drawingHighlighterFreehand(start: (x, y))
                    lastDrawingPoint = location
                    let startNorm = normalizedPoint(x: x, y: y, in: selection)
                    highlighterRawPoints = [startNorm]
                    penStroke = [startNorm]
                    lastPenScreenPoint = (x, y)
                    draftAnnotation = highlighterFreehandAnnotation(points: penStroke, in: selection)
                    isDraggingMove = false
                    hoverTarget = .none
                    applyCursor(for: .none, dragging: false)
                    return
                }
                dragSession = .drawingAnnotation(start: (x, y))
                draftAnnotation = annotation(
                    kind: annotationTool,
                    from: (x, y),
                    to: (x, y),
                    in: selection
                )
                isDraggingMove = false
                hoverTarget = .none
                applyCursor(for: .none, dragging: false)
            }

        case .idle, .exporting, .scrollingCapture:
            break
        }
    }

    func pointerDragged(to location: NSPoint) {
        guard !isRestoringSnapshot else { return }
        guard !isOCRPresented else { return }
        guard phase == .selecting || phase == .annotating else { return }
        let x = Double(location.x)
        let y = Double(location.y)

        switch dragSession {
        case let .selectingRegion(start):
            // A drag is explicit free selection, even if it began on an
            // automatically recognized element.
            invalidateUIElementCandidate(suppress: true)
            hoverWindow = nil
            hoverSnapTarget = nil
            var rect = ScreenshotSelectionPolicy.rect(
                from: start,
                to: (x, y),
                bounds: screenBoundsRect
            )
            rect = ScreenshotSnapPolicy.snapRect(proposed: rect, windows: windows)
            rect = ScreenshotSelectionPolicy.clamp(rect, to: screenBoundsRect)
            draftSelection = rect

        case let .drawingAnnotation(start):
            guard let selection else { return }
            updateToolbarDimmingForActiveDrag(active: true)
            lastDrawingPoint = location
            var end = (x: x, y: y)
            if annotationTool == .line, NSEvent.modifierFlags.contains(.shift) {
                end = ScreenshotLineGeometry.axisAligned(from: start, to: end)
            } else if annotationTool == .ellipse, NSEvent.modifierFlags.contains(.shift) {
                let dx = end.x - start.x
                let dy = end.y - start.y
                let side = max(abs(dx), abs(dy))
                end = (
                    x: start.x + (dx >= 0 ? side : -side),
                    y: start.y + (dy >= 0 ? side : -side)
                )
            }
            let clampedEnd = (
                x: min(max(end.x, selection.minX), selection.maxX),
                y: min(max(end.y, selection.minY), selection.maxY)
            )
            draftAnnotation = annotation(
                kind: annotationTool,
                from: start,
                to: clampedEnd,
                in: selection
            )

        case .placingStepStamp:
            guard let selection, var draft = draftAnnotation else { return }
            let clampedX = min(max(x, selection.minX), selection.maxX)
            let clampedY = min(max(y, selection.minY), selection.maxY)
            let point = normalizedPoint(x: clampedX, y: clampedY, in: selection)
            draft.startX = point.x
            draft.startY = point.y
            draft.endX = point.x
            draft.endY = point.y
            draftAnnotation = draft

        case .drawingPen:
            guard let selection else { return }
            updateToolbarDimmingForActiveDrag(active: true)
            let clamped = (
                x: min(max(x, selection.minX), selection.maxX),
                y: min(max(y, selection.minY), selection.maxY)
            )
            // 过密的采样只会让笔迹更重，不会更顺滑，平滑交给绘制时处理。
            if let last = lastPenScreenPoint, hypot(clamped.x - last.x, clamped.y - last.y) < 1.5 {
                return
            }
            lastPenScreenPoint = clamped
            penStroke.append(normalizedPoint(x: clamped.x, y: clamped.y, in: selection))
            draftAnnotation = penAnnotation(points: penStroke, in: selection)

        case let .drawingHighlighterFreehand(start):
            guard let selection else { return }
            updateToolbarDimmingForActiveDrag(active: true)
            lastDrawingPoint = location
            let clamped = (
                x: min(max(x, selection.minX), selection.maxX),
                y: min(max(y, selection.minY), selection.maxY)
            )
            if NSEvent.modifierFlags.contains(.shift) {
                let aligned = ScreenshotLineGeometry.axisAligned(from: start, to: clamped)
                let clampedAligned = (
                    x: min(max(aligned.x, selection.minX), selection.maxX),
                    y: min(max(aligned.y, selection.minY), selection.maxY)
                )
                penStroke = [
                    normalizedPoint(x: start.x, y: start.y, in: selection),
                    normalizedPoint(x: clampedAligned.x, y: clampedAligned.y, in: selection)
                ]
                draftAnnotation = highlighterFreehandAnnotation(points: penStroke, in: selection)
                return
            }
            if let last = lastPenScreenPoint, hypot(clamped.x - last.x, clamped.y - last.y) < 1.5 {
                return
            }
            lastPenScreenPoint = clamped
            highlighterRawPoints.append(normalizedPoint(x: clamped.x, y: clamped.y, in: selection))
            penStroke = highlighterRawPoints
            draftAnnotation = highlighterFreehandAnnotation(points: penStroke, in: selection)

        case let .erasingVector(snapshotBefore, lastPoint, didMutate):
            guard let selection else { return }
            updateToolbarDimmingForActiveDrag(active: true)
            let hitAny = eraseAnnotationsAlongSegment(from: lastPoint, to: (x, y), in: selection)
            dragSession = .erasingVector(
                snapshotBefore: snapshotBefore,
                lastScreenPoint: (x, y),
                didMutate: didMutate || hitAny
            )

        case .drawingRestoreMask:
            guard let selection else { return }
            updateToolbarDimmingForActiveDrag(active: true)
            let clamped = (
                x: min(max(x, selection.minX), selection.maxX),
                y: min(max(y, selection.minY), selection.maxY)
            )
            if let last = lastPenScreenPoint, hypot(clamped.x - last.x, clamped.y - last.y) < 1.5 {
                return
            }
            lastPenScreenPoint = clamped
            penStroke.append(normalizedPoint(x: clamped.x, y: clamped.y, in: selection))
            draftAnnotation = restoreMaskAnnotation(points: penStroke, in: selection)

        case let .movingSelection(origin, start):
            selection = ScreenshotSelectionMove.move(
                origin,
                dx: x - start.x,
                dy: y - start.y,
                bounds: screenBoundsRect
            )
            isDraggingMove = true
            updateToolbarDimmingForActiveDrag(active: true)

        case let .resizingSelection(origin, originAnnotations, handle):
            let resized = ScreenshotSelectionResize.resize(
                origin,
                handle: handle,
                toX: x,
                y: y,
                bounds: screenBoundsRect
            )
            selection = resized
            annotations = ScreenshotAnnotationTransform.rebase(
                originAnnotations,
                from: origin,
                to: resized
            )
            isDraggingMove = true
            updateToolbarDimmingForActiveDrag(active: true)

        case let .movingAnnotation(id, origin, start):
            guard let selection else { return }
            updateToolbarDimmingForActiveDrag(active: true)
            let dxNorm = (x - start.x) / max(selection.width, 1)
            // Screen Y up; normalized Y is top-left (down positive).
            let dyNorm = -((y - start.y) / max(selection.height, 1))
            let moved = origin.moved(dx: dxNorm, dy: dyNorm)
            if let index = annotations.firstIndex(where: { $0.id == id }) {
                annotations[index] = moved
            }
            isDraggingMove = true

        case nil:
            break
        }
    }

    func pointerUp(at location: NSPoint) {
        guard !isRestoringSnapshot else { return }
        guard !isOCRPresented else { return }
        guard phase == .selecting || phase == .annotating else { return }
        let x = Double(location.x)
        let y = Double(location.y)
        let session = dragSession
        dragSession = nil
        isDraggingMove = false
        if annotationInteractionState.isToolbarDimmedForInteraction {
            annotationInteractionState.isToolbarDimmedForInteraction = false
        }
        lastDrawingPoint = nil

        switch session {
        case let .selectingRegion(start):
            let distance = hypot(x - start.x, y - start.y)
            if distance < 4 {
                draftSelection = nil
                if let resolved = resolveCommitTarget(at: location, fallbackPoint: NSPoint(x: start.x, y: start.y)) {
                    selectWindow(resolved.target.rect, occludedWindowID: resolved.windowID)
                }
            } else {
                confirmSelectionFromDrag()
            }

        case .drawingAnnotation:
            if let draft = draftAnnotation {
                let w = abs(draft.endX - draft.startX)
                let h = abs(draft.endY - draft.startY)
                // Ignore accidental dots.
                if w > 0.004 || h > 0.004 || draft.kind == .line || draft.kind == .arrow {
                    if draft.kind == .line || draft.kind == .arrow {
                        let dist = hypot(draft.endX - draft.startX, draft.endY - draft.startY)
                        if dist > 0.008 {
                            recordUndoCheckpoint()
                            annotations.append(draft)
                            selectedAnnotationID = draft.id
                        }
                    } else {
                        recordUndoCheckpoint()
                        annotations.append(draft)
                        selectedAnnotationID = draft.id
                    }
                }
            }
            draftAnnotation = nil

        case .placingStepStamp:
            if let draft = draftAnnotation {
                recordUndoCheckpoint()
                annotations.append(draft)
                selectedAnnotationID = draft.id
            }
            draftAnnotation = nil

        case .drawingPen:
            if let selection, let draft = draftAnnotation, draft.kind == .pen {
                // 换算成屏幕点再量长度，忽略手滑点出的小点。
                let screenPoints = draft.points.map {
                    ScreenshotPoint(x: $0.x * selection.width, y: $0.y * selection.height)
                }
                if ScreenshotPenGeometry.length(of: screenPoints) > 4 {
                    recordUndoCheckpoint()
                    annotations.append(draft)
                    selectedAnnotationID = draft.id
                }
            }
            draftAnnotation = nil
            penStroke = []
            lastPenScreenPoint = nil

        case .drawingHighlighterFreehand:
            if let selection, let draft = draftAnnotation, draft.kind == .highlighter {
                let screenPoints = draft.points.map {
                    ScreenshotPoint(x: $0.x * selection.width, y: $0.y * selection.height)
                }
                if ScreenshotPenGeometry.length(of: screenPoints) > 4 {
                    recordUndoCheckpoint()
                    annotations.append(draft)
                    selectedAnnotationID = draft.id
                }
            }
            draftAnnotation = nil
            penStroke = []
            highlighterRawPoints = []
            lastPenScreenPoint = nil

        case let .erasingVector(snapshotBefore, _, didMutate):
            if didMutate {
                undoStack.append(snapshotBefore)
                if undoStack.count > 50 {
                    undoStack.removeFirst(undoStack.count - 50)
                }
                redoStack.removeAll()
            }

        case .drawingRestoreMask:
            if let draft = draftAnnotation, draft.kind == .eraser, !draft.points.isEmpty {
                recordUndoCheckpoint()
                annotations.append(draft)
            }
            draftAnnotation = nil
            penStroke = []
            lastPenScreenPoint = nil

        case .movingSelection:
            break

        case let .resizingSelection(origin, _, _):
            if let selection, selection != origin {
                undoStack = undoStack.map {
                    ScreenshotAnnotationTransform.rebase($0, from: origin, to: selection)
                }
                redoStack = redoStack.map {
                    ScreenshotAnnotationTransform.rebase($0, from: origin, to: selection)
                }
            }

        case let .movingAnnotation(id, origin, _):
            // Commit move into undo history only when position changed.
            if let current = annotations.first(where: { $0.id == id }), current != origin {
                // Snapshot was not taken at drag start; rebuild checkpoint from pre-move state.
                var before = annotations
                if let index = before.firstIndex(where: { $0.id == id }) {
                    before[index] = origin
                    undoStack.append(before)
                    redoStack.removeAll()
                    if undoStack.count > 50 {
                        undoStack.removeFirst(undoStack.count - 50)
                    }
                }
            }

        case nil:
            break
        }

        if session != nil {
            persistActiveRegionState()
        }

        if isPointerOverAnnotationChrome(x: x, y: y) {
            if hoverTarget != .none {
                hoverTarget = .none
            }
            if annotationToolbarDragHandleFrame.contains(CGPoint(x: x, y: y)) {
                setCursor(.openHand)
            } else {
                setCursor(.arrow)
            }
            return
        }

        updateAnnotatingHover(x: x, y: y)
        applyCursor(for: hoverTarget, dragging: false)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        // 绘制直线、椭圆或手绘荧光笔时按下或松开 Shift，立即刷新吸附预览。
        if event.type == .flagsChanged,
           let lastDrawingPoint {
            switch dragSession {
            case .drawingAnnotation where annotationTool == .line || annotationTool == .ellipse:
                pointerDragged(to: lastDrawingPoint)
                return false
            case .drawingHighlighterFreehand:
                pointerDragged(to: lastDrawingPoint)
                return false
            default:
                break
            }
        }
        guard event.type == .keyDown || (event.type == .flagsChanged && isPickingColor),
              activeSavePanel == nil,
              let window = keyboardEventWindow,
              window.isKeyWindow,
              PanelEventRouting.accepts(event, in: window),
              !PanelEventRouting.hasMarkedText(in: window) else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // 长按确认或取消键只作用一次，避免关闭输入控件后继续退出截图。
        if event.type == .keyDown, event.isARepeat, [36, 76, 53].contains(event.keyCode) {
            return true
        }

        // 录屏设置窗口优先处理自身输入，不影响后台尚未提交的文字标注。
        if showRecordPopover {
            if event.keyCode == 53 {
                dismissRecordPopover()
                isAgentDockPresented = false
                return true
            }
            return false
        }

        // Eyedropper: Esc exits; Shift (left/right) cycles format.
        if isPickingColor {
            if event.keyCode == 53 {
                stopColorPicker(copy: false)
                return true
            }
            if event.type == .flagsChanged,
               (event.keyCode == 56 || event.keyCode == 60),
               flags.contains(.shift) {
                cyclePickedColorFormat()
                return true
            }
            return true
        }

        // 文字标注只接管 Esc 和回车，撤销交给原生文本编辑器。
        if textDraft != nil {
            switch event.keyCode {
            case 53: // Escape
                cancelTextDraft()
                return true
            case 36, 76: // Return
                commitTextDraft()
                return true
            default:
                return false
            }
        }

        // Let VisionKit and selectable OCR text receive copy / selection shortcuts.
        if isOCRPresented {
            if event.keyCode == 53 {
                closeOCR()
                return true
            }
            if !event.isEditingText,
               let settings = appState?.settings,
               settings.screenshotTranslateHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                triggerDirectTranslate()
                return true
            }
            return false
        }

        // ⌘K: toggle AI canvas assistant dock (and Esc closes it when active).
        if phase == .annotating,
           textDraft == nil,
           flags.contains(.command),
           !flags.contains(.option),
           !flags.contains(.control),
           !flags.contains(.shift),
           event.charactersIgnoringModifiers?.lowercased() == "k" {
            guard !event.isARepeat else { return true }
            toggleAgentDock()
            return true
        }

        if isFramingPopoverPresented && event.keyCode == 53 {
            dismissFramingPopover()
            return true
        }

        if isAgentDockPresented && event.keyCode == 53 {
            isAgentDockPresented = false
            return true
        }

        if agentSession.isRunning && event.keyCode == 53 {
            agentSession.cancel(controller: self)
            statusMessage = L("已停止 AI 处理。", "Stopped AI processing.")
            return true
        }

        // 其余文本输入保留原生快捷键。
        if event.isEditingText { return false }

        if isRestoringSnapshot {
            let settings = appState?.settings
            if let prev = settings?.previousScreenshotRegionHotKey, prev.matches(event) {
                restoreRememberedRegion(delta: -1)
                return true
            }
            if let next = settings?.nextScreenshotRegionHotKey, next.matches(event) {
                restoreRememberedRegion(delta: 1)
                return true
            }
            if event.keyCode == 53 {
                cancel()
            }
            return true
        }

        // ⌘Z / ⇧⌘Z
        if flags.contains(.command), event.keyCode == 6 {
            if phase == .annotating {
                if flags.contains(.shift) {
                    redo()
                } else {
                    undo()
                }
                return true
            }
            return false
        }

        // Restore remembered crop while selecting (or early annotating with empty canvas).
        // Defaults `,` / `.`.
        if canRestoreRememberedRegion {
            let settings = appState?.settings
            if let prev = settings?.previousScreenshotRegionHotKey, prev.matches(event) {
                restoreRememberedRegion(delta: -1)
                return true
            }
            if let next = settings?.nextScreenshotRegionHotKey, next.matches(event) {
                restoreRememberedRegion(delta: 1)
                return true
            }
        }

        // Configurable screenshot panel actions (annotation phase).
        if phase == .annotating, let settings = appState?.settings {
            if settings.copyHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                copyAndClose()
                return true
            }
            if settings.pinHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                pinToScreen()
                return true
            }
            if settings.screenshotSaveHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                download()
                return true
            }
            if settings.screenshotLongCaptureHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                beginScrollingCapture()
                return true
            }
            if settings.screenshotOCRHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                toggleOCR()
                return true
            }
            if settings.screenshotTranslateHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                triggerDirectTranslate()
                return true
            }
            if settings.screenshotRecordHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                if isLongImageSession || isEditingPin {
                    statusMessage = isEditingPin
                        ? L("编辑贴图时暂不支持区域录屏。", "Region recording is unavailable while editing a pin.")
                        : L("当前已是长图，暂不支持区域录屏。", "Region recording is unavailable for long screenshots.")
                    return true
                }
                openRecordPopover()
                return true
            }
            if settings.screenshotColorPickerHotKey.matches(event) {
                guard !event.isARepeat else { return true }
                toggleColorPicker()
                return true
            }
        }

        if phase == .scrollingCapture {
            switch event.keyCode {
            case 53: // Escape — cancel long capture, keep session
                cancelScrollingCapture()
                return true
            case 36, 76: // Return — finish
                finishScrollingCapture()
                return true
            default:
                return true
            }
        }

        if phase == .exporting {
            if event.keyCode == 53 {
                if scrollingSession != nil || preScrollScreenImage != nil {
                    cancelScrollingCapture()
                    return true
                }
                cancel()
                return true
            }
            return true
        }

        switch event.keyCode {
        case 53: // Escape
            cancel()
            return true
        case 36, 76: // Return / keypad Enter
            if phase == .annotating {
                if isEditingPin {
                    saveEditedPinAndClose()
                } else {
                    copyAndClose()
                }
                return true
            }
            if phase == .selecting,
               let resolved = resolveCommitTarget(at: NSEvent.mouseLocation) {
                selectWindow(resolved.target.rect, occludedWindowID: resolved.windowID)
                return true
            }
            return true
        case 51, 117: // Delete / Forward Delete
            if phase == .annotating, let selectedAnnotationID {
                deleteAnnotation(id: selectedAnnotationID)
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - Region recording

    func openRecordPopover() {
        guard phase == .annotating, selection != nil else { return }
        guard ScreenRecordConcurrencyPolicy.canStartNewRecording(
            recordingPhase: screenRecordController?.phase ?? .idle,
            isLongImageSession: isLongImageSession,
            isEditingPin: isEditingPin
        ) else {
            if isRecordingActive {
                statusMessage = L("当前已有录屏进行中，请先结束当前录屏。", "A recording is already in progress. Finish it first.")
            } else if isLongImageSession {
                statusMessage = L("当前已是长图，暂不支持区域录屏。", "Region recording is unavailable for long screenshots.")
            }
            return
        }
        guard commitTextDraft() else { return }
        closeOCR()
        var draft = appState?.settings.screenRecordSettings ?? .default
        draft.durationSeconds = ScreenRecordSettings.clampDuration(draft.durationSeconds, format: draft.exportFormat)
        recordDraft = draft
        showRecordPopover = true
        statusMessage = nil
        presentRecordSettingsPanel()
    }

    func dismissRecordPopover() {
        showRecordPopover = false
        hideRecordSettingsPanel()
    }

    private func presentRecordSettingsPanel() {
        hideRecordSettingsPanel()
        guard let parent = activeOverlayPanel, let selection else { return }
        let size = recordSettingsPanelSize
        let frame = Self.recordSettingsPanelFrame(
            selection: selection,
            size: size,
            screenFrame: activeScreen(for: selection)?.frame ?? screenFrame
        )
        let settingsPanel = RecordHUDPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        settingsPanel.isOpaque = false
        settingsPanel.backgroundColor = .clear
        settingsPanel.hasShadow = true
        settingsPanel.level = parent.level
        settingsPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        settingsPanel.isMovableByWindowBackground = true
        settingsPanel.hidesOnDeactivate = false
        settingsPanel.becomesKeyOnlyIfNeeded = false
        settingsPanel.ignoresMouseEvents = false
        settingsPanel.isFloatingPanel = true
        settingsPanel.appearance = PanelTheme.nsAppearance

        let hosting = NSHostingView(rootView: RecordSettingsPanelView(controller: self))
        // 高度由 recordSettingsPanelSize 决定；默认的 sizingOptions 会把窗口继续撑高，顶部伸出屏幕。
        hosting.sizingOptions = []
        hosting.appearance = PanelTheme.nsAppearance
        hosting.frame = NSRect(origin: .zero, size: size)
        settingsPanel.contentView = hosting
        recordSettingsPanel = settingsPanel
        parent.addChildWindow(settingsPanel, ordered: .above)
        settingsPanel.orderFrontRegardless()
        settingsPanel.makeKey()
    }

    private static let recordSettingsPanelWidth: CGFloat = 320

    /// Height follows the content (tip, GIF-only rows, …) instead of a hand-tuned constant.
    private var recordSettingsPanelSize: NSSize {
        let probe = NSHostingView(
            rootView: RecordSettingsPanelView(controller: self)
                .frame(width: Self.recordSettingsPanelWidth)
        )
        let fitted = probe.fittingSize.height
        return NSSize(
            width: Self.recordSettingsPanelWidth,
            height: fitted > 100 ? ceil(fitted) : 480
        )
    }

    /// One-line pitch for auto zoom inside the record popover until the user acts on it.
    var showsAutoZoomTip: Bool {
        !recordDraft.autoZoomEnabled && !recordDraft.autoZoomTipDismissed
    }

    /// Auto zoom choices are saved immediately so they stick even if recording is cancelled.
    func setAutoZoomEnabled(_ enabled: Bool) {
        recordDraft.autoZoomEnabled = enabled
        appState?.updateSettings { $0.screenRecordSettings.autoZoomEnabled = enabled }
        if enabled { dismissAutoZoomTip() }
        fitRecordSettingsPanelHeight()
    }

    func setAutoZoomIntensity(_ intensity: ScreenRecordAutoZoomIntensity) {
        recordDraft.autoZoomIntensity = intensity
        appState?.updateSettings { $0.screenRecordSettings.autoZoomIntensity = intensity }
    }

    func setAutoZoomSensitivity(_ sensitivity: ScreenRecordAutoZoomSensitivity) {
        recordDraft.autoZoomSensitivity = sensitivity
        appState?.updateSettings { $0.screenRecordSettings.autoZoomSensitivity = sensitivity }
    }

    /// Sound choices are saved immediately, like auto zoom.
    func setRecordSystemAudio(_ enabled: Bool) {
        recordDraft.recordSystemAudio = enabled
        appState?.updateSettings { $0.screenRecordSettings.recordSystemAudio = enabled }
    }

    /// Turning the microphone on asks for permission first; the switch stays off without it.
    func setRecordMicrophone(_ enabled: Bool) {
        guard enabled else {
            applyRecordMicrophone(false)
            return
        }
        guard ScreenRecordMicrophoneCapture.isSupported else {
            statusMessage = L("当前构建不支持录制麦克风", "Microphone recording is not supported in this build")
            return
        }
        if ScreenRecordMicrophoneCapture.isAuthorized {
            applyRecordMicrophone(true)
            return
        }
        // 权限弹窗的层级低于截图遮罩，询问期间先把遮罩降下来。
        let overlayLevel = activeOverlayPanel?.level
        let popoverLevel = recordSettingsPanel?.level
        setAllOverlayPanelsLevel(.normal)
        recordSettingsPanel?.level = .normal
        Task { @MainActor [weak self] in
            let granted = await ScreenRecordMicrophoneCapture.requestAccess()
            guard let self else { return }
            if let overlayLevel { self.restoreAllOverlayPanelsLevel(overlayLevel) }
            if let popoverLevel { self.recordSettingsPanel?.level = popoverLevel }
            self.recordSettingsPanel?.orderFrontRegardless()
            self.applyRecordMicrophone(granted)
            if !granted {
                self.statusMessage = L(
                    "没有麦克风权限，请在「系统设置 › 隐私与安全性 › 麦克风」中允许 PastePlus",
                    "Microphone permission required. Allow PastePlus in System Settings › Privacy & Security › Microphone"
                )
            }
        }
    }

    private func applyRecordMicrophone(_ enabled: Bool) {
        recordDraft.recordMicrophone = enabled
        appState?.updateSettings { $0.screenRecordSettings.recordMicrophone = enabled }
    }

    func enableAutoZoomFromTip() {
        recordDraft.autoZoomEnabled = true
        recordDraft.autoZoomTipDismissed = true
        appState?.updateSettings {
            $0.screenRecordSettings.autoZoomEnabled = true
            $0.screenRecordSettings.autoZoomTipDismissed = true
        }
        statusMessage = L("已开启自动运镜，可在面板里调整镜头和灵敏度", "Auto-zoom enabled. Adjust zoom and sensitivity in the panel")
        fitRecordSettingsPanelHeight()
    }

    func dismissAutoZoomTip() {
        recordDraft.autoZoomTipDismissed = true
        appState?.updateSettings { $0.screenRecordSettings.autoZoomTipDismissed = true }
        fitRecordSettingsPanelHeight()
    }

    /// Shrinks the popover after the tip disappears, keeping its top edge in place.
    private func fitRecordSettingsPanelHeight() {
        guard let settingsPanel = recordSettingsPanel else { return }
        let size = recordSettingsPanelSize
        var frame = settingsPanel.frame
        frame.origin.y += frame.height - size.height
        frame.size = size
        settingsPanel.setFrame(frame, display: true)
        settingsPanel.contentView?.frame = NSRect(origin: .zero, size: size)
    }

    private func hideRecordSettingsPanel() {
        if let child = recordSettingsPanel, let parent = child.parent {
            parent.removeChildWindow(child)
        }
        recordSettingsPanel?.orderOut(nil)
        recordSettingsPanel?.close()
        recordSettingsPanel = nil
    }

    private static func recordSettingsPanelFrame(
        selection: ScreenshotRect,
        size: NSSize,
        screenFrame: CGRect
    ) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame == screenFrame })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(screenFrame) })
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? screenFrame
        let margin: CGFloat = 12
        let gap: CGFloat = 12
        let sel = NSRect(
            x: selection.minX,
            y: selection.minY,
            width: max(1, selection.width),
            height: max(1, selection.height)
        )
        var origin = NSPoint(
            x: sel.midX - size.width / 2,
            y: sel.maxY + gap
        )
        if origin.y + size.height > visible.maxY - margin {
            origin.y = sel.minY - gap - size.height
        }
        if origin.y < visible.minY + margin {
            origin.y = min(
                max(visible.minY + margin, sel.midY - size.height / 2),
                visible.maxY - margin - size.height
            )
            let rightX = sel.maxX + gap
            let leftX = sel.minX - gap - size.width
            if rightX + size.width <= visible.maxX - margin {
                origin.x = rightX
            } else if leftX >= visible.minX + margin {
                origin.x = leftX
            }
        }
        origin.x = min(
            max(origin.x, visible.minX + margin),
            visible.maxX - margin - size.width
        )
        origin.y = min(
            max(origin.y, visible.minY + margin),
            visible.maxY - margin - size.height
        )
        return NSRect(origin: origin, size: size)
    }

    // MARK: - Scrolling long capture

    func beginScrollingCapture() {
        guard phase == .annotating, let selection else { return }
        guard !isLongImageSession else {
            statusMessage = L("当前已是长图，请完成或取消后再试。", "Already in a long screenshot. Finish or cancel it first.")
            return
        }
        dismissRecordPopover()
        cancelAgentDockTask()
        isAgentDockPresented = false
        if isOCRPresented { closeOCR() }
        if isPickingColor { stopColorPicker(copy: false) }
        guard commitTextDraft() else { return }
        dragSession = nil
        draftAnnotation = nil
        statusMessage = nil
        scrollStatusHint = L("请向下滚动；若速度过快，检测会暂停并提示回滚恢复重叠", "Scroll down steadily. If too fast, detection pauses and prompts you to scroll back to restore overlap.")
        scrollStripCount = 0
        scrollEstimatedHeight = 0
        scrollComposePreviewImage = nil

        preScrollScreenImage = screenImage
        preScrollScreenFrame = screenFrame
        preScrollSelection = selection
        preScrollAnnotations = annotations
        preScrollPreviewImage = screenPreviewImage
        preScrollIsLongImageSession = isLongImageSession

        let targetScreen = activeScreen(for: selection)
        let targetFrame = targetScreen?.frame ?? screenFrame
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let displayID = targetScreen?.deviceDescription[key] as? CGDirectDisplayID
            ?? CGMainDisplayID()

        let sessionID = UUID()
        scrollingSessionID = sessionID
        phase = .scrollingCapture
        enterClickThroughScrollingChrome(selection: selection)

        let session = ScrollingCaptureSession()
        scrollingSession = session
        Task { @MainActor [weak self] in
            do {
                try await session.start(
                    selection: selection,
                    screenFrame: targetFrame,
                    displayID: displayID,
                    onStrip: { [weak self] count, height, compose in
                        guard let self, self.scrollingSessionID == sessionID else { return }
                        self.scrollStripCount = count
                        self.scrollEstimatedHeight = height
                        if let compose {
                            self.updateScrollComposePreview(from: compose)
                        }
                        // Clear a recovered coverage warning once trusted progress resumes.
                        let hintLower = self.scrollStatusHint?.lowercased() ?? ""
                        if self.scrollStatusHint?.contains("缺口") == true
                            || self.scrollStatusHint?.contains("已恢复") == true
                            || self.scrollStatusHint?.contains("已還原") == true
                            || self.scrollStatusHint?.contains("已恢復") == true
                            || hintLower.contains("gap")
                            || hintLower.contains("restored") {
                            self.scrollStatusHint = L("请均匀向下滚动，保持选区重叠", "Scroll down steadily to keep overlap")
                        }
                        self.refreshScrollingChrome()
                    },
                    onCoverageGapChanged: { [weak self] hasGap in
                        guard let self, self.scrollingSessionID == sessionID else { return }
                        self.scrollStatusHint = hasGap
                            ? L("检测到内容缺口 — 请向上回滚到刚才位置，重合后再慢一些向下", "Content gap detected — scroll back up to overlap, then continue more slowly")
                            : L("重叠已恢复，可以继续向下滚动", "Overlap restored — continue scrolling down")
                        self.refreshScrollingChrome()
                    },
                    onLimit: { [weak self] in
                        guard let self, self.scrollingSessionID == sessionID else { return }
                        self.finishScrollingCapture(triggeredByLimit: true)
                    },
                    onFailure: { [weak self] error in
                        guard let self, self.scrollingSessionID == sessionID else { return }
                        self.failScrollingCapture(message: error.localizedDescription)
                    }
                )
            } catch {
                guard let self, self.scrollingSessionID == sessionID else { return }
                self.failScrollingCapture(message: error.localizedDescription)
            }
        }
    }

    func finishScrollingCapture(triggeredByLimit: Bool = false) {
        guard phase == .scrollingCapture else { return }
        if !triggeredByLimit, scrollStripCount <= 1 {
            scrollStatusHint = L("还没有捕获到新增内容，请先向下滚动", "No new content captured yet — scroll down first")
            refreshScrollingChrome()
            return
        }
        if !triggeredByLimit, scrollingSession?.hasUnresolvedGap == true {
            scrollStatusHint = L("仍有内容缺口 — 请向上回滚到刚才位置，重合后再完成", "Content gap still unresolved — scroll back up to overlap before finishing")
            refreshScrollingChrome()
            return
        }
        let sessionID = scrollingSessionID
        phase = .exporting
        statusMessage = L("正在拼接长图…", "Stitching long screenshot…")
        refreshScrollingChrome()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let stitchResult = await self.scrollingSession?.stop(export: true)
            guard self.scrollingSessionID == sessionID else { return }
            self.scrollingSession = nil

            guard let result = stitchResult else {
                self.failScrollingCapture(message: L("未捕获到可拼接的画面，请滚动后再试", "No stitchable frames captured. Scroll and try again."))
                return
            }

            guard let rawImage = ScrollingCaptureImageBridge.cgImage(from: result.image) else {
                self.failScrollingCapture(message: L("无法生成长图", "Unable to generate long screenshot"))
                return
            }
            // 长截图桥接的 RGBA 缓冲区没有携带屏幕 ICC；绑定原显示器色彩空间，
            // 让取色时仍能从显示器编码精确转换到 sRGB。
            let sourceScreen = self.screen(matchingDisplayUUID: self.currentDisplayUUID)
                ?? NSScreen.screens.first(where: { $0.frame == self.preScrollScreenFrame })
            let cgImage = sourceScreen.map {
                self.imageWithDisplayColorSpace(rawImage, for: $0)
            } ?? rawImage
            let truncated = result.truncated || triggeredByLimit
            self.applyLongImageResult(cgImage, truncated: truncated)
            SoundFeedbackManager.shared.play(.screenshotComplete)
        }
    }

    func cancelScrollingCapture() {
        guard phase == .scrollingCapture || (phase == .exporting && scrollingSession != nil) else {
            return
        }
        scrollingSessionID = UUID()
        scrollingSession?.cancel()
        scrollingSession = nil
        restorePreScrollSession(message: L("已取消长截图", "Scrolling capture canceled"))
    }

    private func failScrollingCapture(message: String) {
        scrollingSessionID = UUID()
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.scrollingSession?.stop(export: false)
            self.scrollingSession = nil
            self.restorePreScrollSession(message: message)
        }
    }

    private func restorePreScrollSession(message: String?) {
        leaveClickThroughScrollingChrome(restoreAnnotating: true)
        if let image = preScrollScreenImage {
            screenImage = image
            screenFrame = preScrollScreenFrame
            screenPreviewImage = preScrollPreviewImage ?? nsImage(from: image, screenFrame: preScrollScreenFrame)
        }
        selection = preScrollSelection
        annotations = preScrollAnnotations
        isLongImageSession = preScrollIsLongImageSession
        undoStack = []
        redoStack = []
        draftAnnotation = nil
        textDraft = nil
        mosaicPreviewImage = nil
        scrollStripCount = 0
        scrollEstimatedHeight = 0
        scrollStatusHint = nil
        scrollComposePreviewImage = nil
        clearPreScrollSnapshot()
        phase = .annotating
        statusMessage = message
        refreshOverlayContent()
    }

    private func applyLongImageResult(_ image: CGImage, truncated: Bool) {
        leaveClickThroughScrollingChrome(restoreAnnotating: true)

        let realFrame = preScrollScreenFrame.width > 0 ? preScrollScreenFrame : screenFrame
        let imgW = Double(image.width)
        let imgH = Double(image.height)
        let aspect = imgH / max(imgW, 1)
        let maxW = Double(realFrame.width) * 0.88
        let maxH = Double(realFrame.height) * 0.72
        var dispW = maxW
        var dispH = dispW * aspect
        if dispH > maxH {
            dispH = maxH
            dispW = dispH / max(aspect, 0.0001)
        }
        dispW = max(dispW, 80)
        dispH = max(dispH, 80)
        let originX = Double(realFrame.midX) - dispW / 2
        let originY = Double(realFrame.midY) - dispH / 2

        screenFrame = realFrame
        screenImage = image
        selection = ScreenshotRect(x: originX, y: originY, width: dispW, height: dispH)
        screenPreviewImage = nsImage(
            from: image,
            screenFrame: CGRect(x: 0, y: 0, width: dispW, height: dispH)
        )
        isLongImageSession = true
        annotations = []
        undoStack = []
        redoStack = []
        draftAnnotation = nil
        textDraft = nil
        mosaicPreviewImage = nil
        hoverTarget = .none
        isDraggingMove = false
        annotationInteractionState.isToolbarDimmedForInteraction = false
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        annotationToolbarDragHandleFrame = .zero
        dragSession = nil
        scrollStripCount = 0
        scrollEstimatedHeight = 0
        scrollStatusHint = nil
        scrollComposePreviewImage = nil
        clearPreScrollSnapshot()
        phase = .annotating
        statusMessage = truncated ? L("已达最大高度，已截取当前内容", "Maximum height reached; captured content up to this point") : nil
        restoreAnnotationTool()
        refreshOverlayContent()
        // Rebuild mosaic cache lazily when user picks mosaic tool.
    }

    private func clearPreScrollSnapshot() {
        preScrollScreenImage = nil
        preScrollScreenFrame = .zero
        preScrollSelection = nil
        preScrollAnnotations = []
        preScrollPreviewImage = nil
        preScrollIsLongImageSession = false
    }

    private func updateScrollComposePreview(from buffer: ScrollingCapturePixelBuffer) {
        // The session already provides a narrow, complete thumbnail. Preserve its full height so
        // the image itself grows with every accepted strip; the panel viewport follows the bottom.
        if let cg = ScrollingCaptureImageBridge.cgImage(from: buffer) {
            scrollComposePreviewImage = NSImage(
                cgImage: cg,
                size: NSSize(width: buffer.width, height: buffer.height)
            )
        }
    }

    private func enterClickThroughScrollingChrome(selection: ScreenshotRect) {
        for overlay in allOverlayPanels {
            overlay.ignoresMouseEvents = true
            overlay.alphaValue = 0
            overlay.orderOut(nil)
        }

        showRecordRegionFrame(selection: selection)
        showScrollingHUDPanel()
        showScrollPreviewPanel(selection: selection)
        refreshScrollingChrome()
    }

    private func leaveClickThroughScrollingChrome(restoreAnnotating: Bool) {
        recordFramePanel?.orderOut(nil)
        recordFramePanel?.close()
        recordFramePanel = nil
        recordHUDPanel?.orderOut(nil)
        recordHUDPanel?.close()
        recordHUDPanel = nil
        recordHUDHostingView = nil
        hideScrollPreviewPanel()

        if restoreAnnotating {
            for overlay in allOverlayPanels {
                overlay.alphaValue = 1
                overlay.ignoresMouseEvents = false
                overlay.orderFrontRegardless()
            }
            if let keyPanel = activeOverlayPanel {
                if NSApp.isActive {
                    keyPanel.makeKey()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    keyPanel.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    private func showScrollingHUDPanel() {
        recordHUDPanel?.orderOut(nil)
        recordHUDPanel?.close()

        let hudSize = NSSize(width: 360, height: 84)
        let screen = activeScreen(for: selection) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let origin = NSPoint(
            x: visible.midX - hudSize.width / 2,
            y: visible.maxY - hudSize.height - 24
        )
        let panel = RecordHUDPanel(
            contentRect: NSRect(origin: origin, size: hudSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.ignoresMouseEvents = false
        panel.appearance = PanelTheme.nsAppearance

        let root = ScrollingCaptureHUDView(controller: self)
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = PanelTheme.nsAppearance
        hosting.frame = NSRect(origin: .zero, size: hudSize)
        panel.contentView = hosting
        recordHUDHostingView = hosting
        recordHUDPanel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func refreshScrollingChrome() {
        refreshScrollPreviewPanel()
    }

    private func showScrollPreviewPanel(selection: ScreenshotRect) {
        hideScrollPreviewPanel()
        let sel = selection.standardized
        let previewW: CGFloat = 148
        let previewH: CGFloat = 280
        let gap: CGFloat = 12
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: sel.midX, y: sel.midY)) })
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)

        // Prefer right of selection; fall back to left.
        var originX = CGFloat(sel.maxX) + gap
        if originX + previewW > visible.maxX - 8 {
            originX = CGFloat(sel.minX) - gap - previewW
        }
        originX = min(max(originX, visible.minX + 8), visible.maxX - previewW - 8)
        var originY = CGFloat(sel.midY) - previewH / 2
        originY = min(max(originY, visible.minY + 8), visible.maxY - previewH - 8)

        let panel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: previewW, height: previewH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.appearance = PanelTheme.nsAppearance

        let hosting = NSHostingView(rootView: ScrollingCapturePreviewView(controller: self))
        hosting.appearance = PanelTheme.nsAppearance
        hosting.frame = NSRect(origin: .zero, size: NSSize(width: previewW, height: previewH))
        panel.contentView = hosting
        scrollPreviewHostingView = hosting
        scrollPreviewPanel = panel
        panel.orderFrontRegardless()
    }

    private func refreshScrollPreviewPanel() {
        guard let panel = scrollPreviewPanel else { return }
        // Keep the existing SwiftUI tree so ScrollViewReader retains its current position.
        // `@ObservedObject` refreshes the preview when the published stitched image changes.
        guard scrollPreviewHostingView == nil else { return }
        let hosting = NSHostingView(rootView: ScrollingCapturePreviewView(controller: self))
        hosting.frame = panel.contentView?.bounds ?? .zero
        panel.contentView = hosting
        scrollPreviewHostingView = hosting
    }

    private func hideScrollPreviewPanel() {
        scrollPreviewPanel?.orderOut(nil)
        scrollPreviewPanel?.close()
        scrollPreviewPanel = nil
        scrollPreviewHostingView = nil
    }

    private func refreshOverlayContent() {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if !isLongImageSession, !displaySnapshots.isEmpty, overlayPanels.count == displaySnapshots.count {
            for overlay in overlayPanels {
                guard let did = overlay.screen?.deviceDescription[key] as? CGDirectDisplayID,
                      let snap = displaySnapshots.first(where: { $0.displayID == did }) else { continue }
                overlay.setContent(
                    ScreenshotOverlayView(
                        controller: self,
                        displayID: snap.displayID,
                        displayFrame: snap.frame,
                        previewImage: snap.previewImage
                    )
                )
            }
            return
        }
        guard let panel,
              let preview = screenPreviewImage ?? screenImage.map({ nsImage(from: $0, screenFrame: screenFrame) })
        else { return }
        let fallbackID = (panel.screen?.deviceDescription[key] as? CGDirectDisplayID) ?? CGMainDisplayID()
        panel.setContent(
            ScreenshotOverlayView(
                controller: self,
                displayID: fallbackID,
                displayFrame: screenFrame,
                previewImage: preview
            )
        )
    }

    func beginRecordingFromPopover() {
        guard phase == .annotating, let selection else { return }
        guard let screenRecordController, !screenRecordController.isActive else {
            statusMessage = L("当前已有录屏进行中，请先结束当前录屏。", "A recording is already in progress. Finish it first.")
            return
        }
        dismissRecordPopover()
        cancelAgentDockTask()
        isAgentDockPresented = false
        recordDraft.durationSeconds = ScreenRecordSettings.clampDuration(
            recordDraft.durationSeconds,
            format: recordDraft.exportFormat
        )
        let settings = recordDraft
        appState?.updateSettings { $0.screenRecordSettings = settings }

        let targetScreen = activeScreen(for: selection) ?? NSScreen.main
        let targetScreenFrame = targetScreen?.frame ?? screenFrame
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let displayID = targetScreen?.deviceDescription[key] as? CGDirectDisplayID
            ?? CGMainDisplayID()

        // Tear down the frozen screenshot session immediately and hand off to `ScreenRecordController`
        // so the user can freely trigger new screenshots, OCR, or pin edits while recording runs.
        tearDownSession()
        screenRecordController.startRecording(
            selection: selection,
            screenFrame: targetScreenFrame,
            displayID: displayID,
            settings: settings
        )
    }

    private func showRecordRegionFrame(selection: ScreenshotRect) {
        recordFramePanel?.orderOut(nil)
        recordFramePanel?.close()

        let pad: CGFloat = 3
        let sel = selection.standardized
        let frame = NSRect(
            x: sel.minX - pad,
            y: sel.minY - pad,
            width: max(4, sel.width + pad * 2),
            height: max(4, sel.height + pad * 2)
        )
        let border = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.isOpaque = false
        border.backgroundColor = .clear
        border.hasShadow = false
        border.level = .statusBar
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        border.hidesOnDeactivate = false
        border.ignoresMouseEvents = true
        border.becomesKeyOnlyIfNeeded = true

        let hosting = NSHostingView(rootView: RecordRegionFrameView())
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        border.contentView = hosting
        recordFramePanel = border
        border.orderFrontRegardless()
    }

    // MARK: - Private

    private func clearScrollSnapState() {
        isScrollLevelLocked = false
        scrollAccumulator.reset()
        scrollHintHideTask?.cancel()
        scrollHintHideTask = nil
        hoverSnapLevelHint = nil
    }

    private func cancelInFlightElementDetection(clearWakeRetry: Bool = false) {
        uiElementCancellation?.cancel()
        uiElementCancellation = nil
        uiElementDetectionTask?.cancel()
        uiElementDetectionTask = nil
        inFlightProbeWindowID = nil
        pendingCoalescedLocation = nil
        coalescedFlushTask?.cancel()
        coalescedFlushTask = nil
        uiElementDetectionRequestID = UUID()
        if clearWakeRetry {
            uiElementWakeRetryCancellation?.cancel()
            uiElementWakeRetryCancellation = nil
            uiElementWakeRetryTask?.cancel()
            uiElementWakeRetryTask = nil
        }
    }

    private func handleSelectingPointerMove(to location: NSPoint) {
        let x = Double(location.x)
        let y = Double(location.y)
        let currentDisplayBounds = displayBoundsRect(at: location)

        guard let query = spatialIndex.query(atX: x, y: y) else {
            // Empty desktop: update synchronously to fullScreen with zero AX IPC.
            cancelInFlightElementDetection(clearWakeRetry: true)
            currentHoverWindowID = nil
            hoverWindow = nil
            hoverUIElement = nil
            hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                candidates: [],
                preferredRect: nil,
                windowRect: nil,
                screenBounds: currentDisplayBounds
            )
            hasDetectedElementsForCurrentPoint = true
            uiElementCandidatePoint = location
            hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                element: nil,
                window: nil,
                screenBounds: currentDisplayBounds
            )
            return
        }

        let window = query.window
        if window.processID == ProcessInfo.processInfo.processIdentifier {
            cancelInFlightElementDetection(clearWakeRetry: true)
            commitSpatialQuery(query, at: location)
            return
        }
        let windowChanged = currentHoverWindowID != window.windowID
        let delayMs = configuredElementSnapDelayMilliseconds

        if delayMs == 0 {
            if query.hitExploredLeaf {
                cancelInFlightElementDetection(clearWakeRetry: true)
                commitSpatialQuery(query, at: location)
                return
            }

            if windowChanged {
                // Window boundary transitions always update synchronously (<1 ms).
                uiElementWakeRetryTask?.cancel()
                uiElementWakeRetryTask = nil
                if inFlightProbeWindowID != window.windowID {
                    cancelInFlightElementDetection(clearWakeRetry: false)
                }
                currentHoverWindowID = window.windowID
                hoverWindow = window.rect
                hoverUIElement = query.preferred
                hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                    candidates: query.candidates,
                    preferredRect: query.preferred,
                    windowRect: window.rect,
                    screenBounds: currentDisplayBounds
                )
                hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                    element: query.preferred,
                    window: window.rect,
                    screenBounds: currentDisplayBounds
                )
            }

            hasDetectedElementsForCurrentPoint = false
            uiElementCandidatePoint = nil
            scheduleCoalescedElementDetection(at: location, window: window)
            return
        }

        // Configured dwell delay > 0 ms:
        // Window boundary transitions still update immediately so the highlight
        // is never stuck on an old window, while fine-element switching honors
        // the trailing-edge delay (hitting spatial cache in <0.1 ms when firing).
        if windowChanged {
            cancelInFlightElementDetection(clearWakeRetry: true)
            currentHoverWindowID = window.windowID
            hoverWindow = window.rect
            hoverUIElement = nil
            hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                candidates: [],
                preferredRect: nil,
                windowRect: window.rect,
                screenBounds: currentDisplayBounds
            )
            hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                element: nil,
                window: window.rect,
                screenBounds: currentDisplayBounds
            )
        } else if query.hitExploredLeaf,
                  hoverSnapTarget?.rect.contains(x: x, y: y) == true,
                  query.preferred == hoverUIElement {
            // Staying inside the exact same explored element — zero churn.
            uiElementCandidatePoint = location
            return
        }

        hasDetectedElementsForCurrentPoint = false
        hoverSnapHierarchy = .empty
        invalidateUIElementCandidate(suppress: false, preserveSuggestion: true)
        scheduleUIElementDetection(
            at: location,
            movementGeneration: pointerMovementGeneration,
            delayNanoseconds: UInt64(delayMs) * 1_000_000
        )
    }

    private func commitSpatialQuery(
        _ query: ScreenshotSpatialIndex.QueryResult,
        at location: NSPoint
    ) {
        let currentDisplayBounds = displayBoundsRect(at: location)
        currentHoverWindowID = query.window.windowID
        hoverWindow = query.window.rect
        hoverUIElement = query.preferred
        hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
            candidates: query.candidates,
            preferredRect: query.preferred,
            windowRect: query.window.rect,
            screenBounds: currentDisplayBounds
        )
        hasDetectedElementsForCurrentPoint = true
        uiElementCandidatePoint = location
        hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
            element: query.preferred,
            window: query.window.rect,
            screenBounds: currentDisplayBounds
        )
    }

    private func scheduleCoalescedElementDetection(
        at location: NSPoint,
        window: ScreenshotSpatialIndex.WindowEntry
    ) {
        guard phase == .selecting,
              dragSession == nil,
              !uiElementAutoSelectionSuppressed else {
            return
        }

        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = now &- lastProbeDispatchUptime
        if uiElementDetectionTask == nil && elapsed >= Self.uiElementCoalesceIntervalNanoseconds {
            pendingCoalescedLocation = nil
            coalescedFlushTask?.cancel()
            coalescedFlushTask = nil
            lastProbeDispatchUptime = now
            launchElementProbe(
                at: location,
                window: window,
                movementGeneration: pointerMovementGeneration,
                pendingScrollStep: 0,
                coalescingMode: true
            )
            return
        }

        // Latest-wins: keep only the newest pointer location.
        pendingCoalescedLocation = location
        guard uiElementDetectionTask == nil, coalescedFlushTask == nil else {
            return
        }
        let remaining = Self.uiElementCoalesceIntervalNanoseconds > elapsed
            ? (Self.uiElementCoalesceIntervalNanoseconds &- elapsed)
            : 0
        let sessionID = captureSessionID
        coalescedFlushTask = Task { @MainActor [weak self] in
            if remaining > 0 {
                do {
                    try await Task.sleep(nanoseconds: remaining)
                } catch {
                    return
                }
            }
            guard let self,
                  !Task.isCancelled,
                  self.phase == .selecting,
                  self.dragSession == nil,
                  self.captureSessionID == sessionID,
                  !self.isScrollLevelLocked,
                  !self.uiElementAutoSelectionSuppressed else {
                return
            }
            self.coalescedFlushTask = nil
            self.flushPendingCoalescedLocation()
        }
    }

    private func flushPendingCoalescedLocation() {
        guard uiElementDetectionTask == nil,
              let location = pendingCoalescedLocation else {
            return
        }
        pendingCoalescedLocation = nil
        let x = Double(location.x)
        let y = Double(location.y)
        guard let query = spatialIndex.query(atX: x, y: y) else {
            let currentDisplayBounds = displayBoundsRect(at: location)
            currentHoverWindowID = nil
            hoverWindow = nil
            hoverUIElement = nil
            hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                candidates: [],
                preferredRect: nil,
                windowRect: nil,
                screenBounds: currentDisplayBounds
            )
            hasDetectedElementsForCurrentPoint = true
            uiElementCandidatePoint = location
            hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                element: nil,
                window: nil,
                screenBounds: currentDisplayBounds
            )
            return
        }
        if query.hitExploredLeaf || query.window.processID == ProcessInfo.processInfo.processIdentifier {
            commitSpatialQuery(query, at: location)
            return
        }
        lastProbeDispatchUptime = DispatchTime.now().uptimeNanoseconds
        launchElementProbe(
            at: location,
            window: query.window,
            movementGeneration: pointerMovementGeneration,
            pendingScrollStep: 0,
            coalescingMode: true
        )
    }

    private func resolveCommitTarget(
        at location: NSPoint,
        fallbackPoint: NSPoint? = nil
    ) -> (target: ScreenshotHoverTarget, windowID: CGWindowID?)? {
        let point = fallbackPoint ?? location
        if let target = hoverSnapTarget {
            if isScrollLevelLocked {
                let winID = target.kind == .fullScreen
                    ? nil
                    : (currentHoverWindowID ?? spatialIndex.window(atX: Double(point.x), y: Double(point.y))?.windowID)
                return (target, winID)
            }
            if isStableUIElementCandidate(target.rect, at: location) {
                let winID = target.kind == .fullScreen
                    ? nil
                    : (currentHoverWindowID ?? spatialIndex.window(atX: Double(point.x), y: Double(point.y))?.windowID)
                return (target, winID)
            }
            if target.kind == .fullScreen,
               target.rect.contains(x: Double(point.x), y: Double(point.y)),
               spatialIndex.window(atX: Double(point.x), y: Double(point.y)) == nil {
                return (target, nil)
            }
        }
        let currentDisplayBounds = displayBoundsRect(at: point)
        if let query = spatialIndex.query(atX: Double(point.x), y: Double(point.y)) {
            guard let target = ScreenshotHoverPolicy.resolve(
                element: query.hitExploredLeaf ? query.preferred : nil,
                window: query.window.rect,
                screenBounds: currentDisplayBounds
            ) else {
                return nil
            }
            return (target, target.kind == .fullScreen ? nil : query.window.windowID)
        }
        guard let target = ScreenshotHoverPolicy.resolve(
            element: nil,
            window: ScreenshotWindowHitTest.windowUnderPoint(
                x: Double(point.x),
                y: Double(point.y),
                windows: windows
            ),
            screenBounds: currentDisplayBounds
        ) else {
            return nil
        }
        return (target, nil)
    }

    private func commitCurrentHierarchyTarget(showHint: Bool) {
        guard let target = hoverSnapHierarchy.current else { return }
        hoverSnapTarget = target
        switch target.kind {
        case .element:
            hoverUIElement = target.rect
        case .window:
            hoverUIElement = nil
            hoverWindow = target.rect
        case .fullScreen:
            hoverUIElement = nil
            hoverWindow = nil
        }
        guard showHint, hoverSnapHierarchy.count > 0 else { return }
        let width = Int(target.rect.width.rounded())
        let height = Int(target.rect.height.rounded())
        hoverSnapLevelHint = "\(width) × \(height) · \(target.kind.displayName) \(hoverSnapHierarchy.selectedIndex + 1)/\(hoverSnapHierarchy.count)"
        scrollHintHideTask?.cancel()
        let sessionID = captureSessionID
        scrollHintHideTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.scrollHintHideDelayNanoseconds)
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.captureSessionID == sessionID else { return }
            self.scrollHintHideTask = nil
            self.hoverSnapLevelHint = nil
        }
    }

    private func handleSelectingScrollWheel(_ event: NSEvent, at location: NSPoint) {
        if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
            scrollAccumulator.reset()
        }
        let steps = scrollAccumulator.consume(
            deltaY: Double(event.scrollingDeltaY),
            isDirectionInverted: event.isDirectionInvertedFromDevice,
            isPrecise: event.hasPreciseScrollingDeltas,
            isMomentum: event.momentumPhase != [],
            now: ProcessInfo.processInfo.systemUptime
        )
        guard steps != 0 else { return }

        // Cancel pending dwell, coalesced flush & wake-retry so auto-detection
        // cannot overwrite the user's manual scroll scope.
        cancelInFlightElementDetection(clearWakeRetry: true)

        let x = Double(location.x)
        let y = Double(location.y)
        let cachedQuery = spatialIndex.query(atX: x, y: y)

        if hoverSnapHierarchy.levels.isEmpty {
            hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                candidates: cachedQuery?.candidates ?? [],
                preferredRect: cachedQuery?.preferred ?? hoverUIElement,
                windowRect: cachedQuery?.window.rect,
                screenBounds: displayBoundsRect(at: location)
            )
            if cachedQuery?.hitExploredLeaf == true {
                hasDetectedElementsForCurrentPoint = true
            }
        }

        let stepped = hoverSnapHierarchy.step(by: steps)
        // Only trigger an immediate cold element probe when stepping deeper
        // could not advance (`!stepped`) and elements have not yet been probed.
        // If stepping down from fullScreen -> window already succeeded, keep
        // the user's chosen window level instead of overwriting it with an element.
        let needsImmediateDetection = steps < 0
            && !stepped
            && !hasDetectedElementsForCurrentPoint
            && cachedQuery != nil

        isScrollLevelLocked = true
        uiElementCandidatePoint = location

        if stepped || !needsImmediateDetection {
            commitCurrentHierarchyTarget(showHint: true)
        }

        if needsImmediateDetection {
            uiElementCandidatePoint = nil
            scheduleUIElementDetection(
                at: location,
                movementGeneration: pointerMovementGeneration,
                delayNanoseconds: 0,
                pendingScrollStep: steps
            )
        }
    }

    private func resetUIElementRecognition() {
        cancelInFlightElementDetection(clearWakeRetry: true)
        uiElementCandidatePoint = nil
        currentHoverWindowID = nil
        hoverUIElement = nil
        hoverState.reset()
        hoverSnapHierarchy = .empty
        hasDetectedElementsForCurrentPoint = false
        clearScrollSnapState()
        lastProbeDispatchUptime = 0
        pointerMovementGeneration = 0
        uiElementAutoSelectionSuppressed = false
    }

    private func invalidateUIElementCandidate(
        suppress: Bool,
        preserveSuggestion: Bool = false
    ) {
        cancelInFlightElementDetection(clearWakeRetry: suppress)
        uiElementCandidatePoint = nil
        if !preserveSuggestion {
            hoverUIElement = nil
            hoverSnapTarget = nil
            hoverSnapHierarchy = .empty
            hasDetectedElementsForCurrentPoint = false
            clearScrollSnapState()
        }
        if suppress {
            clearScrollSnapState()
            uiElementAutoSelectionSuppressed = true
        }
    }

    private func isStableUIElementCandidate(
        _ candidate: ScreenshotRect,
        at location: NSPoint
    ) -> Bool {
        guard let candidatePoint = uiElementCandidatePoint,
              !uiElementAutoSelectionSuppressed,
              candidate.contains(x: Double(location.x), y: Double(location.y)) else {
            return false
        }
        let threshold = isScrollLevelLocked
            ? Self.uiElementScrollLockedMovementThreshold
            : Self.uiElementMovementThreshold
        return hypot(
            Double(location.x - candidatePoint.x),
            Double(location.y - candidatePoint.y)
        ) <= threshold
    }

    private func scheduleUIElementDetection(
        at location: NSPoint,
        movementGeneration: Int,
        delayNanoseconds overrideDelay: UInt64? = nil,
        pendingScrollStep: Int = 0
    ) {
        cancelInFlightElementDetection(clearWakeRetry: false)
        guard phase == .selecting,
              dragSession == nil,
              uiElementCandidatePoint == nil,
              !uiElementAutoSelectionSuppressed else {
            return
        }

        let delayNanoseconds = overrideDelay ?? elementSnapDelayNanoseconds
        if delayNanoseconds == 0 {
            let x = Double(location.x)
            let y = Double(location.y)
            guard let query = spatialIndex.query(atX: x, y: y) else {
                let currentDisplayBounds = displayBoundsRect(at: location)
                currentHoverWindowID = nil
                hoverUIElement = nil
                hoverWindow = nil
                hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                    candidates: [],
                    preferredRect: nil,
                    windowRect: nil,
                    screenBounds: currentDisplayBounds
                )
                hasDetectedElementsForCurrentPoint = true
                hoverSnapTarget = hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                    element: nil,
                    window: nil,
                    screenBounds: currentDisplayBounds
                )
                uiElementCandidatePoint = location
                return
            }
            if (query.hitExploredLeaf || query.window.processID == ProcessInfo.processInfo.processIdentifier) && pendingScrollStep == 0 {
                commitSpatialQuery(query, at: location)
                return
            }
            lastProbeDispatchUptime = DispatchTime.now().uptimeNanoseconds
            launchElementProbe(
                at: location,
                window: query.window,
                movementGeneration: movementGeneration,
                pendingScrollStep: pendingScrollStep,
                coalescingMode: pendingScrollStep == 0 && configuredElementSnapDelayMilliseconds == 0
            )
            return
        }

        let requestID = UUID()
        uiElementDetectionRequestID = requestID
        let sessionID = captureSessionID
        let bounds = displayBoundsRect(at: location)

        uiElementDetectionTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.phase == .selecting,
                  self.dragSession == nil,
                  self.captureSessionID == sessionID,
                  self.uiElementDetectionRequestID == requestID,
                  self.pointerMovementGeneration == movementGeneration,
                  !self.uiElementAutoSelectionSuppressed else {
                return
            }

            let x = Double(location.x)
            let y = Double(location.y)
            guard let query = self.spatialIndex.query(atX: x, y: y) else {
                self.uiElementDetectionTask = nil
                self.currentHoverWindowID = nil
                self.hoverUIElement = nil
                self.hoverWindow = nil
                self.hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                    candidates: [],
                    preferredRect: nil,
                    windowRect: nil,
                    screenBounds: bounds
                )
                self.hasDetectedElementsForCurrentPoint = true
                self.hoverSnapTarget = self.hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                    element: nil,
                    window: nil,
                    screenBounds: bounds
                )
                self.uiElementCandidatePoint = location
                return
            }

            // Tier-0 spatial cache hit after dwell (<0.1 ms, 0 AX IPCs).
            if (query.hitExploredLeaf || query.window.processID == ProcessInfo.processInfo.processIdentifier) && pendingScrollStep == 0 {
                self.uiElementDetectionTask = nil
                self.commitSpatialQuery(query, at: location)
                return
            }

            self.uiElementDetectionTask = nil
            self.lastProbeDispatchUptime = DispatchTime.now().uptimeNanoseconds
            self.launchElementProbe(
                at: location,
                window: query.window,
                movementGeneration: movementGeneration,
                pendingScrollStep: pendingScrollStep,
                coalescingMode: false
            )
        }
    }

    private func launchElementProbe(
        at location: NSPoint,
        window: ScreenshotSpatialIndex.WindowEntry,
        movementGeneration: Int,
        pendingScrollStep: Int,
        coalescingMode: Bool
    ) {
        let requestID = UUID()
        uiElementDetectionRequestID = requestID
        let sessionID = captureSessionID
        let screenTop = Double(
            NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY
        )
        let detectionBounds = screenBoundsRect
        let displayBounds = displayBoundsRect(at: location)
        let point = CGPoint(x: location.x, y: location.y)
        let context = axSessionContext
        let cancellation = ScreenshotUIElementDetector.CancellationFlag()
        uiElementCancellation = cancellation
        inFlightProbeWindowID = window.windowID

        // Sample before background dispatch. Restore (Esc / confirm / snapshot)
        // can bump generation while AX work is in flight; detect must not
        // re-sample the new generation and re-arm Chromium AX.
        let generation = ScreenshotUIElementDetector.currentWakeGeneration()

        uiElementDetectionTask = Task { @MainActor [weak self] in
            let detection = await ScreenshotUIElementDetector.detectCandidatesAsync(
                at: point,
                processID: window.processID,
                accessibilityScreenTop: screenTop,
                windowRect: window.rect,
                screenBounds: detectionBounds,
                generation: generation,
                sessionContext: context,
                cancellation: cancellation
            )

            guard let self,
                  self.captureSessionID == sessionID,
                  self.phase == .selecting else {
                return
            }

            // Opportunistically retain all discovered rects (ancestors + siblings)
            // even if the pointer moved while the probe was in flight. Only record
            // an `exploredPoint` when the probe completed cleanly without hitting
            // budget/cap/timeout.
            if !detection.timedOut && !cancellation.isCancelled {
                let recordExploredPoint: (x: Double, y: Double)? = {
                    if detection.isIncomplete {
                        return nil
                    }
                    if detection.didTriggerWake && detection.preferred == nil {
                        return nil
                    }
                    if detection.exploredLeafRect != nil {
                        return nil
                    }
                    return (x: Double(location.x), y: Double(location.y))
                }()
                self.spatialIndex.insert(
                    elements: detection.discoveredElements,
                    forWindowID: window.windowID,
                    exploredPoint: recordExploredPoint
                )
            }

            let isCurrentRequest = self.uiElementDetectionRequestID == requestID
            if isCurrentRequest {
                self.uiElementDetectionTask = nil
                self.uiElementCancellation = nil
                self.inFlightProbeWindowID = nil
            }

            guard !Task.isCancelled,
                  isCurrentRequest,
                  self.dragSession == nil,
                  !self.uiElementAutoSelectionSuppressed else {
                return
            }

            // Always drain any queued latest-wins move that arrived while this
            // probe was in flight (regardless of `coalescingMode`), so a move
            // overlapping `beginCapture` or a scroll-triggered probe is never orphaned.
            if self.pendingCoalescedLocation != nil,
               !self.isScrollLevelLocked,
               pendingScrollStep == 0 {
                let now = DispatchTime.now().uptimeNanoseconds
                let elapsed = now &- self.lastProbeDispatchUptime
                if let latest = self.pendingCoalescedLocation,
                   let latestQuery = self.spatialIndex.query(atX: Double(latest.x), y: Double(latest.y)),
                   latestQuery.hitExploredLeaf {
                    self.pendingCoalescedLocation = nil
                    self.commitSpatialQuery(latestQuery, at: latest)
                    return
                }
                if elapsed >= Self.uiElementCoalesceIntervalNanoseconds {
                    self.flushPendingCoalescedLocation()
                } else if self.coalescedFlushTask == nil {
                    let remaining = Self.uiElementCoalesceIntervalNanoseconds &- elapsed
                    self.coalescedFlushTask = Task { @MainActor [weak self] in
                        do {
                            try await Task.sleep(nanoseconds: remaining)
                        } catch {
                            return
                        }
                        guard let self,
                              !Task.isCancelled,
                              self.phase == .selecting,
                              self.dragSession == nil,
                              self.captureSessionID == sessionID,
                              !self.isScrollLevelLocked,
                              !self.uiElementAutoSelectionSuppressed else {
                            return
                        }
                        self.coalescedFlushTask = nil
                        self.flushPendingCoalescedLocation()
                    }
                }
                return
            }

            // Respect pointer movement generation in non-coalescing mode, and
            // never overwrite an active scroll-lock unless servicing a scroll step.
            if !coalescingMode && self.pointerMovementGeneration != movementGeneration {
                return
            }
            if self.isScrollLevelLocked && pendingScrollStep == 0 {
                return
            }

            let mergedQuery = self.spatialIndex.query(atX: Double(location.x), y: Double(location.y))
            let finalCandidates = (mergedQuery?.candidates.isEmpty == false)
                ? mergedQuery!.candidates
                : detection.candidates
            let finalPreferred = detection.preferred ?? mergedQuery?.preferred

            self.currentHoverWindowID = window.windowID
            self.hoverWindow = window.rect
            self.hoverUIElement = finalPreferred
            self.hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                candidates: finalCandidates,
                preferredRect: finalPreferred,
                windowRect: window.rect,
                screenBounds: displayBounds
            )
            self.hasDetectedElementsForCurrentPoint = true
            self.uiElementCandidatePoint = location

            if pendingScrollStep != 0 {
                if self.hoverSnapHierarchy.current?.kind == .element {
                    if pendingScrollStep < -1 {
                        _ = self.hoverSnapHierarchy.step(by: pendingScrollStep + 1)
                    }
                } else {
                    _ = self.hoverSnapHierarchy.step(by: pendingScrollStep)
                }
                self.isScrollLevelLocked = true
                self.commitCurrentHierarchyTarget(showHint: true)
            } else {
                self.hoverSnapTarget = self.hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                    element: finalPreferred,
                    window: window.rect,
                    screenBounds: displayBounds
                )
            }

            if finalPreferred == nil && detection.didTriggerWake && pendingScrollStep == 0 {
                self.scheduleProgressiveWakeRetry(forWindowID: window.windowID)
            }
        }
    }

    private func scheduleProgressiveWakeRetry(forWindowID windowID: CGWindowID) {
        guard uiElementWakeRetryTask == nil,
              phase == .selecting,
              !uiElementAutoSelectionSuppressed else {
            return
        }
        let sessionID = captureSessionID
        uiElementWakeRetryTask = Task { @MainActor [weak self] in
            for stepDelay in Self.uiElementWakeRetryDelaysNanoseconds {
                do {
                    try await Task.sleep(nanoseconds: stepDelay)
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.phase == .selecting,
                      self.dragSession == nil,
                      self.captureSessionID == sessionID,
                      !self.isScrollLevelLocked,
                      !self.uiElementAutoSelectionSuppressed else {
                    return
                }
                let location = NSEvent.mouseLocation
                guard let window = self.spatialIndex.window(
                    atX: Double(location.x),
                    y: Double(location.y)
                ), window.windowID == windowID else {
                    self.uiElementWakeRetryTask = nil
                    return
                }
                if self.hoverUIElement != nil {
                    self.uiElementWakeRetryTask = nil
                    return
                }

                let probeMovementGeneration = self.pointerMovementGeneration
                let generation = ScreenshotUIElementDetector.currentWakeGeneration()
                let cancellation = ScreenshotUIElementDetector.CancellationFlag()
                self.uiElementWakeRetryCancellation?.cancel()
                self.uiElementWakeRetryCancellation = cancellation
                let screenTop = Double(NSScreen.screens.first?.frame.maxY ?? self.screenFrame.maxY)
                let bounds = self.screenBoundsRect
                let detection = await ScreenshotUIElementDetector.detectCandidatesAsync(
                    at: CGPoint(x: location.x, y: location.y),
                    processID: window.processID,
                    accessibilityScreenTop: screenTop,
                    windowRect: window.rect,
                    screenBounds: bounds,
                    generation: generation,
                    sessionContext: self.axSessionContext,
                    cancellation: cancellation
                )
                if self.uiElementWakeRetryCancellation === cancellation {
                    self.uiElementWakeRetryCancellation = nil
                }
                guard !Task.isCancelled,
                      self.phase == .selecting,
                      self.dragSession == nil,
                      self.captureSessionID == sessionID,
                      !self.isScrollLevelLocked,
                      !self.uiElementAutoSelectionSuppressed else {
                    return
                }
                if !detection.timedOut && !detection.discoveredElements.isEmpty {
                    self.spatialIndex.insert(
                        elements: detection.discoveredElements,
                        forWindowID: window.windowID,
                        exploredPoint: nil
                    )
                }
                if let preferred = detection.preferred {
                    let currentMouse = NSEvent.mouseLocation
                    let mouseX = Double(currentMouse.x)
                    let mouseY = Double(currentMouse.y)
                    let stillSameCursor = self.pointerMovementGeneration == probeMovementGeneration
                        || preferred.contains(x: mouseX, y: mouseY)
                    if stillSameCursor,
                       self.hoverUIElement == nil,
                       preferred.contains(x: mouseX, y: mouseY),
                       let currentWindow = self.spatialIndex.window(atX: mouseX, y: mouseY),
                       currentWindow.windowID == window.windowID {
                        let merged = self.spatialIndex.query(atX: mouseX, y: mouseY)
                        let candidates = (merged?.candidates.isEmpty == false)
                            ? merged!.candidates
                            : detection.candidates
                        let currentDisplayBounds = self.displayBoundsRect(at: currentMouse)
                        self.currentHoverWindowID = window.windowID
                        self.hoverWindow = window.rect
                        self.hoverUIElement = preferred
                        self.hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
                            candidates: candidates,
                            preferredRect: preferred,
                            windowRect: window.rect,
                            screenBounds: currentDisplayBounds
                        )
                        self.hasDetectedElementsForCurrentPoint = true
                        self.uiElementCandidatePoint = currentMouse
                        self.hoverSnapTarget = self.hoverSnapHierarchy.current ?? ScreenshotHoverPolicy.resolve(
                            element: preferred,
                            window: window.rect,
                            screenBounds: currentDisplayBounds
                        )
                    }
                    self.uiElementWakeRetryTask = nil
                    return
                }
            }
            self?.uiElementWakeRetryTask = nil
        }
    }

    private var screenBoundsRect: ScreenshotRect {
        ScreenshotRect(
            x: Double(screenFrame.minX),
            y: Double(screenFrame.minY),
            width: Double(screenFrame.width),
            height: Double(screenFrame.height)
        )
    }

    private func displayBoundsRect(at point: NSPoint) -> ScreenshotRect {
        let displayFrames = displaySnapshots.map {
            ScreenshotRect(
                x: Double($0.frame.minX),
                y: Double($0.frame.minY),
                width: Double($0.frame.width),
                height: Double($0.frame.height)
            )
        }
        return ScreenshotMultiDisplayGeometry.displayFrame(
            atX: Double(point.x),
            y: Double(point.y),
            in: displayFrames,
            fallback: screenBoundsRect
        )
    }

    private func enterAnnotating() {
        activeQuickPreset = nil
        ScreenshotUIElementDetector.restoreAwakenedProcesses()
        resetUIElementRecognition()
        spatialIndex.reset()
        axSessionContext = .empty
        phase = .annotating
        restoreAnnotationTool()
        annotations = []
        undoStack = []
        redoStack = []
        draftAnnotation = nil
        textDraft = nil
        hoverWindow = nil
        hoverUIElement = nil
        hoverSnapTarget = nil
        hoverSnapHierarchy = .empty
        hasDetectedElementsForCurrentPoint = false
        clearScrollSnapState()
        if hoverTarget != .none {
            hoverTarget = .none
        }
        annotationInteractionState.isToolbarDimmedForInteraction = false
        isDraggingMove = false
        dragSession = nil
        isPickingColor = false
        pickedPreview = nil
        if let selection {
            rememberSelection(selection)
        }
        applyCursor(for: .none, dragging: false)
        performPendingPostSelectionAction()
    }

    private func performPendingPostSelectionAction() {
        let action = pendingPostSelectionAction
        pendingPostSelectionAction = .none
        switch action {
        case .none:
            break
        case .ocr:
            toggleOCR()
        case .translate:
            triggerDirectTranslate()
        case .record:
            if isLongImageSession || isEditingPin {
                statusMessage = isEditingPin
                    ? L("编辑贴图时暂不支持区域录屏。", "Region recording is unavailable while editing a pin.")
                    : L("当前已是长图，暂不支持区域录屏。", "Region recording is unavailable for long screenshots.")
                return
            }
            openRecordPopover()
        }
    }

    private func rememberSelection(_ rect: ScreenshotRect) {
        guard let appState else { return }
        var removedFiles: [String] = []
        var entryID: String?
        appState.updateSettings { settings in
            removedFiles = settings.recentScreenshotRegions.remember(rect)
            entryID = settings.recentScreenshotRegions.entries.first?.id
        }
        appState.screenshotSnapshotStore.remove(fileNames: removedFiles)
        activeRegionEntryID = entryID
        if appState.settings.rememberScreenshotScreen, let entryID {
            attachCurrentScreenSnapshot(toEntryID: entryID)
        }
    }

    private func attachCurrentScreenSnapshot(toEntryID entryID: String) {
        guard let image = screenImage else { return }
        attachScreenSnapshot(
            image: image,
            frame: screenFrame,
            displayUUID: currentDisplayUUID,
            annotations: annotations,
            toEntryID: entryID
        )
    }

    private func attachScreenSnapshot(
        image: CGImage,
        frame: CGRect,
        displayUUID: String?,
        annotations snapshotAnnotations: [ScreenshotAnnotation],
        toEntryID entryID: String
    ) {
        guard let appState, appState.settings.rememberScreenshotScreen,
              frame.width > 0, frame.height > 0 else { return }
        let fileName = "\(UUID().uuidString).png"
        let snapshot = ScreenshotScreenSnapshot(
            imageFileName: fileName,
            screenFrame: ScreenshotRect(
                x: Double(frame.minX),
                y: Double(frame.minY),
                width: Double(frame.width),
                height: Double(frame.height)
            ),
            displayUUID: displayUUID,
            annotations: snapshotAnnotations
        )
        var replacedFile: String?
        appState.updateSettings { settings in
            replacedFile = settings.recentScreenshotRegions.setSnapshot(snapshot, forEntryID: entryID)
        }
        if let replacedFile {
            appState.screenshotSnapshotStore.remove(fileNames: [replacedFile])
        }

        pendingSnapshotImages[fileName] = image
        let storedImage = ScreenshotStoredImage(image: image)
        let store = appState.screenshotSnapshotStore
        Task { @MainActor [weak self, weak appState] in
            let failure = await Task.detached(priority: .utility) {
                do {
                    guard let image = storedImage.image else {
                        throw ScreenshotSnapshotStoreError.encodeFailed
                    }
                    try store.write(image, fileName: fileName)
                    return nil as String?
                } catch {
                    return error.localizedDescription
                }
            }.value
            guard let self else { return }
            self.pendingSnapshotImages.removeValue(forKey: fileName)
            guard let appState else { return }
            let currentSnapshot = appState.settings.recentScreenshotRegions
                .entry(id: entryID)?.snapshot
            guard currentSnapshot?.imageFileName == fileName,
                  appState.settings.rememberScreenshotScreen else {
                store.remove(fileNames: [fileName])
                return
            }
            guard let failure else { return }
            appState.updateSettings { settings in
                if settings.recentScreenshotRegions.entry(id: entryID)?
                    .snapshot?.imageFileName == fileName {
                    settings.recentScreenshotRegions.removeSnapshot(forEntryID: entryID)
                }
            }
            store.remove(fileNames: [fileName])
            if self.phase != .idle {
                self.statusMessage = L("屏幕快照保存失败：\(failure)", "Failed to save screen snapshot: \(failure)")
            }
        }
    }

    private func persistActiveRegionState() {
        guard let appState, let activeRegionEntryID, let selection else { return }
        let currentFrame = ScreenshotRect(
            x: Double(screenFrame.minX),
            y: Double(screenFrame.minY),
            width: Double(screenFrame.width),
            height: Double(screenFrame.height)
        )
        let storedSelection: ScreenshotRect
        if let snapshot = appState.settings.recentScreenshotRegions
            .entry(id: activeRegionEntryID)?.snapshot {
            storedSelection = ScreenshotScreenMapping.map(
                selection,
                from: currentFrame,
                to: snapshot.screenFrame
            )
        } else {
            storedSelection = selection
        }
        var removedFiles: [String] = []
        appState.updateSettings { settings in
            removedFiles = settings.recentScreenshotRegions.updateEntry(
                id: activeRegionEntryID,
                selection: storedSelection,
                annotations: annotations
            )
        }
        appState.screenshotSnapshotStore.remove(fileNames: removedFiles)
    }

    private var canRestoreRememberedRegion: Bool {
        guard dragSession == nil, !isPickingColor, !isOCRPresented, !showRecordPopover else { return false }
        switch phase {
        case .selecting:
            return true
        case .annotating:
            return draftAnnotation == nil && textDraft == nil
        default:
            return false
        }
    }

    private func restoreRememberedRegion(delta: Int) {
        guard canRestoreRememberedRegion else { return }
        persistActiveRegionState()
        guard let appState else { return }
        let memory = appState.settings.recentScreenshotRegions
        guard !memory.entries.isEmpty else {
            statusMessage = L("暂无历史截图区域", "No recent screenshot regions")
            return
        }
        guard let entry = memory.cycleEntry(from: &regionHistoryIndex, delta: delta) else { return }
        snapshotRestoreID = UUID()
        let restoreID = snapshotRestoreID

        if appState.settings.rememberScreenshotScreen, let snapshot = entry.snapshot {
            statusMessage = L("正在还原屏幕…", "Restoring screen…")
            if let image = pendingSnapshotImages[snapshot.imageFileName] {
                applyRememberedScreen(image: image, entry: entry)
                return
            }
            let store = appState.screenshotSnapshotStore
            isRestoringSnapshot = true
            Task { @MainActor [weak self] in
                let stored = await Task.detached(priority: .userInitiated) {
                    ScreenshotStoredImage(image: store.load(fileName: snapshot.imageFileName))
                }.value
                guard let self, self.snapshotRestoreID == restoreID else { return }
                guard let image = stored.image else {
                    self.removeBrokenSnapshotAndRestoreRegion(entry)
                    return
                }
                self.applyRememberedScreen(image: image, entry: entry)
            }
            return
        }

        restorePlainRegion(entry)
    }

    private func applyRememberedScreen(image: CGImage, entry: ScreenshotRegionMemoryEntry) {
        guard let snapshot = entry.snapshot else {
            restorePlainRegion(entry)
            return
        }
        applyScreenContext(
            image: image,
            sourceFrame: snapshot.screenFrame,
            displayUUID: snapshot.displayUUID,
            selection: entry.selection,
            annotations: snapshot.annotations,
            entryID: entry.id
        )
    }

    private func restorePlainRegion(_ entry: ScreenshotRegionMemoryEntry) {
        guard let image = baselineScreenImage, baselineScreenFrame.width > 0, baselineScreenFrame.height > 0 else {
            statusMessage = L("无法恢复本次截图画面", "Unable to restore this screenshot frame")
            return
        }
        applyScreenContext(
            image: image,
            sourceFrame: ScreenshotRect(
                x: Double(baselineScreenFrame.minX),
                y: Double(baselineScreenFrame.minY),
                width: Double(baselineScreenFrame.width),
                height: Double(baselineScreenFrame.height)
            ),
            displayUUID: baselineDisplayUUID,
            selection: entry.selection,
            annotations: [],
            entryID: entry.id
        )
    }

    private func removeBrokenSnapshotAndRestoreRegion(_ entry: ScreenshotRegionMemoryEntry) {
        guard let appState, let fileName = entry.snapshot?.imageFileName else {
            restorePlainRegion(entry)
            return
        }
        appState.updateSettings { settings in
            if settings.recentScreenshotRegions.entry(id: entry.id)?
                .snapshot?.imageFileName == fileName {
                settings.recentScreenshotRegions.removeSnapshot(forEntryID: entry.id)
            }
        }
        appState.screenshotSnapshotStore.remove(fileNames: [fileName])
        var plainEntry = entry
        plainEntry.snapshot = nil
        restorePlainRegion(plainEntry)
        statusMessage = L("屏幕快照不可用，已恢复选区", "Screen snapshot unavailable; restored selection only")
    }

    private func applyScreenContext(
        image: CGImage,
        sourceFrame: ScreenshotRect,
        displayUUID: String?,
        selection rawSelection: ScreenshotRect,
        annotations restoredAnnotations: [ScreenshotAnnotation],
        entryID: String
    ) {
        isRestoringSnapshot = false
        let targetScreen = screen(matchingDisplayUUID: displayUUID)
            ?? panel?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let targetScreen else {
            statusMessage = L("无法确定历史截图所在屏幕", "Unable to determine the display for this recent screenshot")
            return
        }
        let targetFrame = ScreenshotRect(
            x: Double(targetScreen.frame.minX),
            y: Double(targetScreen.frame.minY),
            width: Double(targetScreen.frame.width),
            height: Double(targetScreen.frame.height)
        )
        let mapped = ScreenshotScreenMapping.map(rawSelection, from: sourceFrame, to: targetFrame)
        let clamped = ScreenshotSelectionPolicy.clamp(mapped, to: targetFrame)
        guard ScreenshotSelectionPolicy.isValidSelection(clamped) else {
            statusMessage = L("历史区域已超出当前屏幕", "Recent region is outside the current display")
            return
        }

        invalidateOCRCache()
        for overlay in overlayPanels where overlay !== panel {
            overlay.orderOut(nil)
            overlay.close()
        }
        if let panel {
            overlayPanels = [panel]
        }
        panel?.setFrame(targetScreen.frame, display: true)
        screenImage = image
        screenFrame = targetScreen.frame
        currentDisplayUUID = self.displayUUID(for: targetScreen)
        toolSizeDisplayKey = Self.toolSizeDisplayKey(for: targetScreen)
        applyToolSizes(for: toolSizeDisplayKey)
        let preview = nsImage(from: image, screenFrame: targetScreen.frame)
        screenPreviewImage = preview
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let did = (targetScreen.deviceDescription[key] as? CGDirectDisplayID) ?? CGMainDisplayID()
        displaySnapshots = [
            ScreenshotDisplaySnapshot(
                displayID: did,
                displayUUID: currentDisplayUUID,
                frame: targetScreen.frame,
                backingScaleFactor: max(1, targetScreen.backingScaleFactor),
                cgImage: image,
                previewImage: preview,
                mosaicPreviewImage: nil
            )
        ]
        mosaicPreviewImage = nil
        refreshOverlayContent()
        windowCandidates = []
        windows = []
        spatialIndex.reset()
        axSessionContext = .empty
        selection = clamped
        draftSelection = nil
        hoverWindow = nil
        ScreenshotUIElementDetector.restoreAwakenedProcesses()
        resetUIElementRecognition()
        phase = .annotating
        restoreAnnotationTool()
        annotations = restoredAnnotations
        if annotations.contains(where: { $0.kind == .mosaic }) {
            ensureMosaicPreviewReady()
        }
        undoStack = []
        redoStack = []
        draftAnnotation = nil
        textDraft = nil
        hoverTarget = .none
        isDraggingMove = false
        annotationInteractionState.isToolbarDimmedForInteraction = false
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        annotationToolbarDragHandleFrame = .zero
        dragSession = nil
        isPickingColor = false
        pickedPreview = nil
        pickLoupePixels = []
        activeRegionEntryID = entryID
        applyCursor(for: .none, dragging: false)
        statusMessage = nil
        performPendingPostSelectionAction()
    }

    private func updatePickedPreview(at location: NSPoint) {
        let sampledImage: CGImage?
        let sampleFrame: CGRect
        if isEditingPin, let base = editingBaseCGImage {
            sampledImage = base
            sampleFrame = selection.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) } ?? screenFrame
        } else if isLongImageSession {
            sampledImage = screenImage
            sampleFrame = selection.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) } ?? screenFrame
        } else if let snap = displaySnapshots.first(where: { $0.frame.contains(location) }) {
            sampledImage = snap.cgImage
            sampleFrame = snap.frame
        } else {
            sampledImage = screenImage
            sampleFrame = screenFrame
        }
        guard let image = sampledImage else {
            pickedPreview = nil
            pickLoupePixels = []
            return
        }
        guard let pixel = PickedColorSampling.pixelCoordinate(
            imageWidth: image.width,
            imageHeight: image.height,
            screenFrame: sampleFrame,
            point: location
        ) else {
            pickedPreview = nil
            pickLoupePixels = []
            return
        }
        // 只读取冻结帧；SwiftUI 的变暗遮罩不在这块像素缓冲区内。
        let sampled = PickedColorSampling.sampleRegion(
            from: image,
            centerX: pixel.x,
            centerY: pixel.y,
            radius: Self.pickLoupeRadius
        )
        pickedPreview = sampled.center
        pickLoupePixels = sampled.loupe
    }

    /// 使用工具栏及 AI 浮窗实际布局，包含贴近屏幕底部时移入选区的部分。
    private func isPointerOverAnnotationChrome(x: Double, y: Double) -> Bool {
        guard phase == .annotating else { return false }
        let point = CGPoint(x: x, y: y)
        if !annotationInteractionState.isToolbarDimmedForInteraction,
           annotationToolbarFrame.contains(point) {
            return true
        }
        if isFramingPopoverPresented && framingPopoverFrame.contains(point) {
            return true
        }
        if agentQuickBubbleFrame.contains(point) {
            return true
        }
        if isAgentDockPresented && agentDockFrame.contains(point) {
            return true
        }
        if agentSession.isRunning && agentWorkingBadgeFrame.contains(point) {
            return true
        }
        return false
    }

    private func updateToolbarDimmingForActiveDrag(active: Bool) {
        let shouldDim: Bool
        if active, let selection {
            let toolbarRect = ScreenshotRect(
                x: Double(annotationToolbarFrame.minX),
                y: Double(annotationToolbarFrame.minY),
                width: Double(annotationToolbarFrame.width),
                height: Double(annotationToolbarFrame.height)
            )
            shouldDim = ScreenshotToolbarPlacement.shouldDimDuringInteraction(
                toolbarFrame: toolbarRect,
                selection: selection,
                isInteracting: true
            )
        } else {
            shouldDim = false
        }
        if annotationInteractionState.isToolbarDimmedForInteraction != shouldDim {
            annotationInteractionState.isToolbarDimmedForInteraction = shouldDim
        }
    }

    private func recordUndoCheckpoint() {
        undoStack.append(annotations)
        if undoStack.count > 50 {
            undoStack.removeFirst(undoStack.count - 50)
        }
        redoStack.removeAll()
    }

    /// 删除入口共用同一撤销和编号重排逻辑。
    func deleteAnnotation(id: UUID) {
        guard phase == .annotating, commitTextDraft(),
              annotations.contains(where: { $0.id == id }) else { return }
        recordUndoCheckpoint()
        let result = ScreenshotAnnotationBatchDelete.delete(
            ids: [id],
            from: annotations,
            renumber: currentSessionStyle.renumberNumberedTextOnDelete
        )
        annotations = result.annotations
        if result.removedAnyNumbered,
           currentSessionStyle.renumberNumberedTextOnDelete,
           let selection {
            recomputeNumberedTextBounds(in: selection)
        }
        persistActiveRegionState()
    }

    // MARK: - AI Canvas Assistant Dock

    func toggleAgentDock() {
        guard phase == .annotating, !isLongImageSession, selection != nil else { return }
        guard commitTextDraft() else { return }
        if isPickingColor {
            stopColorPicker(copy: false)
        }
        dismissRecordPopover()
        isAgentDockPresented.toggle()
        if isAgentDockPresented {
            setCursor(.arrow)
        }
    }

    func isAgentSessionActive(_ sessionID: UUID) -> Bool {
        phase == .annotating && captureSessionID == sessionID
    }

    func registerAgentDockTask(_ task: Task<Void, Never>) {
        agentDockTask?.cancel()
        agentDockTask = task
    }

    func cancelAgentDockTask() {
        agentDockTask?.cancel()
        agentDockTask = nil
        if phase == .annotating {
            commitAgentUndoTransaction()
        } else {
            agentUndoBaseSnapshot = nil
        }
    }

    /// 后台一次性完成截图裁图、OCR 缓存复用及按需单次 PNG 缩放编码，避免主线程卡顿与多份全尺寸位图叠加。
    func prepareAgentSurfacePayload(
        includeImage: Bool,
        maxPixelEdge: Int
    ) async -> (
        textItems: [AgentSceneTextItem],
        imageData: Data?,
        selection: ScreenshotRect,
        recognitionSeconds: Double
    )? {
        guard let selection,
              let snapshot = currentRenderSnapshot() else {
            return nil
        }
        let sessionID = captureSessionID
        let cachedBlocks: [StructuredOCRBlock]?
        if let cached = cachedStructuredOCRBlocks,
           cached.sessionID == sessionID,
           cached.selection == selection {
            cachedBlocks = cached.blocks
        } else {
            cachedBlocks = nil
        }

        let work = Task.detached(priority: .userInitiated) { () -> (blocks: [StructuredOCRBlock], imageData: Data?, recognitionSeconds: Double)? in
            autoreleasepool {
                guard !Task.isCancelled else { return nil }
                if let cachedBlocks, !includeImage {
                    return (cachedBlocks, nil, 0)
                }
                guard let cropped = Self.cropImage(snapshot: snapshot) else { return nil }
                guard !Task.isCancelled else { return nil }
                let resolvedBlocks: [StructuredOCRBlock]
                var recognitionSeconds: Double = 0
                if let cachedBlocks {
                    resolvedBlocks = cachedBlocks
                } else {
                    let recognitionStartedAt = CFAbsoluteTimeGetCurrent()
                    defer { recognitionSeconds = max(0, CFAbsoluteTimeGetCurrent() - recognitionStartedAt) }
                    resolvedBlocks = AgentRuntimeHost.recognizeTextBoxes(in: cropped).map { entry in
                        StructuredOCRBlock(
                            text: entry.text,
                            x: Double(entry.box.minX),
                            y: Double(entry.box.minY),
                            width: Double(entry.box.width),
                            height: Double(entry.box.height)
                        )
                    }
                }
                guard !Task.isCancelled else { return nil }
                let imageData = includeImage
                    ? AgentOutboundService.downscaleCGImageToPNG(cropped, maxPixelEdge: maxPixelEdge)
                    : nil
                return (resolvedBlocks, imageData, recognitionSeconds)
            }
        }
        guard let computed = await withTaskCancellationHandler(operation: {
            await work.value
        }, onCancel: {
            work.cancel()
        }) else {
            return nil
        }
        guard !Task.isCancelled, captureSessionID == sessionID else {
            return nil
        }
        if cachedBlocks == nil {
            cachedStructuredOCRBlocks = (sessionID, selection, computed.blocks)
            hasStructuredOCRTable = StructuredOCRFormatter.looksLikeTable(computed.blocks)
        }
        let textItems = computed.blocks.enumerated().map { idx, entry in
            AgentSceneTextItem(
                id: "t\(idx)",
                text: entry.text,
                rect: [entry.x, entry.y, entry.width, entry.height]
            )
        }
        return (textItems, computed.imageData, selection, computed.recognitionSeconds)
    }

    func beginAgentUndoTransaction() {
        if agentUndoBaseSnapshot == nil {
            agentUndoBaseSnapshot = annotations
        }
    }

    func appendAgentAnnotation(_ annotation: ScreenshotAnnotation, sessionID: UUID? = nil) {
        appendAgentAnnotations([annotation], sessionID: sessionID)
    }

    func appendAgentAnnotations(_ newAnnotations: [ScreenshotAnnotation], sessionID: UUID? = nil) {
        guard !newAnnotations.isEmpty else { return }
        if let sessionID, !isAgentSessionActive(sessionID) {
            return
        }
        guard phase == .annotating else { return }
        if newAnnotations.contains(where: { $0.kind == .mosaic }) {
            ensureMosaicPreviewReady()
        }
        annotations.append(contentsOf: newAnnotations)
        persistActiveRegionState()
    }

    @discardableResult
    func removeAgentCreatedAnnotations(ids: Set<UUID>, sessionID: UUID? = nil) -> Int {
        if let sessionID, !isAgentSessionActive(sessionID) {
            return 0
        }
        guard phase == .annotating, !ids.isEmpty else { return 0 }
        let before = annotations.count
        annotations.removeAll { ids.contains($0.id) }
        let removed = before - annotations.count
        if removed > 0 {
            persistActiveRegionState()
        }
        return removed
    }

    func commitAgentUndoTransaction(sessionID: UUID? = nil) {
        if let sessionID, !isAgentSessionActive(sessionID) {
            return
        }
        agentDockTask = nil
        defer { agentUndoBaseSnapshot = nil }
        guard let base = agentUndoBaseSnapshot, base != annotations else { return }
        undoStack.append(base)
        if undoStack.count > 50 {
            undoStack.removeFirst(undoStack.count - 50)
        }
        redoStack.removeAll()
    }

    func rollbackEmptyAgentUndoTransaction(sessionID: UUID? = nil) {
        if let sessionID, !isAgentSessionActive(sessionID) {
            return
        }
        agentDockTask = nil
        agentUndoBaseSnapshot = nil
    }

    private func recomputeNumberedTextBounds(in selection: ScreenshotRect) {
        for index in annotations.indices
        where annotations[index].kind == .text && annotations[index].sequenceNumber != nil {
            let annotation = annotations[index]
            let frame = ScreenshotTextLayout.frame(
                text: annotation.text,
                sequenceNumber: annotation.sequenceNumber,
                fontSize: max(10, annotation.lineWidthNormalized * min(selection.width, selection.height)),
                anchor: CGPoint(x: annotation.startX * selection.width, y: annotation.startY * selection.height),
                selectionSize: CGSize(width: selection.width, height: selection.height)
            )
            annotations[index].startX = frame.minX / selection.width
            annotations[index].startY = frame.minY / selection.height
            annotations[index].endX = frame.maxX / selection.width
            annotations[index].endY = frame.maxY / selection.height
        }
    }

    private func eraseAnnotationsAlongSegment(
        from start: (x: Double, y: Double),
        to end: (x: Double, y: Double),
        in selection: ScreenshotRect
    ) -> Bool {
        let distance = hypot(end.x - start.x, end.y - start.y)
        let steps = max(1, Int((distance / 4.0).rounded(.up)))
        let aspect = selection.width / max(selection.height, 1)
        var hitIDs: Set<UUID> = []

        for step in 0...steps {
            let t = Double(step) / Double(steps)
            let sx = start.x + (end.x - start.x) * t
            let sy = start.y + (end.y - start.y) * t
            guard selection.contains(x: sx, y: sy) else { continue }
            let nx = (sx - selection.minX) / max(selection.width, 1)
            let ny = 1 - (sy - selection.minY) / max(selection.height, 1)
            for annotation in annotations where !hitIDs.contains(annotation.id) {
                if ScreenshotAnnotationHitTest.hits(
                    annotation,
                    x: nx,
                    y: ny,
                    threshold: ScreenshotAnnotationHitTest.defaultNormalizedThreshold,
                    selectionAspect: aspect
                ) {
                    hitIDs.insert(annotation.id)
                }
            }
        }

        guard !hitIDs.isEmpty else { return false }
        let result = ScreenshotAnnotationBatchDelete.delete(
            ids: hitIDs,
            from: annotations,
            renumber: currentSessionStyle.renumberNumberedTextOnDelete
        )
        guard result.removedCount > 0 else { return false }
        annotations = result.annotations
        if result.removedAnyNumbered, currentSessionStyle.renumberNumberedTextOnDelete {
            recomputeNumberedTextBounds(in: selection)
        }
        return true
    }

    /// 从现有最大编号计算草稿前缀，空草稿不会消耗编号。
    private func beginTextDraft(atScreenX x: Double, y: Double, selection: ScreenshotRect) {
        let w = max(selection.width, 1)
        let h = max(selection.height, 1)
        let nx = min(max((x - selection.minX) / w, 0), 1)
        // Normalized top-left Y (down positive).
        let ny = min(max(1 - (y - selection.minY) / h, 0), 1)
        textDraft = TextDraft(
            annotationID: nil,
            anchorX: nx,
            anchorY: ny,
            text: "",
            color: annotationColor,
            sequenceNumber: numberedTextEnabled
                ? ScreenshotAnnotationNumbering.nextNumber(in: annotations)
                : nil,
            fontSizeNormalized: textFontNormalized
        )
    }

    /// 二次编辑沿用原标注的样式与位置。
    private func beginTextEdit(_ annotation: ScreenshotAnnotation) {
        guard annotation.kind == .text else { return }
        closeOCR()
        annotationTool = .text
        dragSession = nil
        draftAnnotation = nil
        isDraggingMove = false
        selectedAnnotationID = annotation.id
        textDraft = TextDraft(
            annotationID: annotation.id,
            anchorX: annotation.startX,
            anchorY: annotation.startY,
            text: annotation.text,
            color: annotation.color,
            sequenceNumber: annotation.sequenceNumber,
            fontSizeNormalized: annotation.lineWidthNormalized
        )
    }

    private func updateAnnotatingHover(x: Double, y: Double) {
        guard phase == .annotating, let selection else {
            hoverTarget = .none
            return
        }
        if !isLongImageSession, !isEditingPin,
           let handle = ScreenshotSelectionResize.handle(
               atX: x,
               y: y,
               in: selection,
               bounds: displayBoundsRect(at: NSPoint(x: x, y: y))
           ) {
            hoverTarget = .resize(handle)
            return
        }
        if annotationTool != .eraser,
           let hit = hitAnnotation(atScreenX: x, y: y, selection: selection) {
            hoverTarget = .annotation(hit.id)
            return
        }
        if annotationTool != .eraser,
           !isLongImageSession,
           !isEditingPin,
           isSelectionMoveZone(x: x, y: y, selection: selection) {
            hoverTarget = .selection
            return
        }
        hoverTarget = .none
    }

    private func hitAnnotation(
        atScreenX x: Double,
        y: Double,
        selection: ScreenshotRect
    ) -> ScreenshotAnnotation? {
        let nx = (x - selection.minX) / max(selection.width, 1)
        let ny = 1 - (y - selection.minY) / max(selection.height, 1)
        guard nx >= -0.05, nx <= 1.05, ny >= -0.05, ny <= 1.05 else {
            return nil
        }
        return ScreenshotAnnotationHitTest.annotation(
            atX: nx,
            y: ny,
            in: annotations,
            selectionAspect: selection.width / max(selection.height, 1)
        )
    }

    /// Center move handle — crop borders are reserved for directional resizing.
    private func isSelectionMoveZone(x: Double, y: Double, selection: ScreenshotRect) -> Bool {
        guard selection.contains(x: x, y: y) else { return false }
        let handle = 18.0
        return abs(x - selection.midX) <= handle && abs(y - selection.midY) <= handle
    }

    private func setCursor(_ kind: CursorKind) {
        guard activeCursorKind != kind else { return }
        activeCursorKind = kind
        switch kind {
        case .arrow:
            NSCursor.arrow.set()
        case .crosshair:
            NSCursor.crosshair.set()
        case .eyedropper:
            Self.eyedropperCursor.set()
        case .openHand:
            NSCursor.openHand.set()
        case .closedHand:
            NSCursor.closedHand.set()
        case .resizeLeftRight:
            NSCursor.resizeLeftRight.set()
        case .resizeUpDown:
            NSCursor.resizeUpDown.set()
        case .resizeNWSE:
            Self.northwestSoutheastResizeCursor.set()
        case .resizeNESW:
            Self.northeastSouthwestResizeCursor.set()
        }
    }

    private func applyCursor(for target: HoverTarget, dragging: Bool) {
        if isPickingColor {
            setCursor(.eyedropper)
            return
        }
        switch phase {
        case .selecting:
            // Plus/crosshair only while choosing a region.
            setCursor(.crosshair)
        case .annotating:
            switch target {
            case .selection, .annotation:
                setCursor(dragging ? .closedHand : .openHand)
            case let .resize(handle):
                switch handle {
                case .left, .right:
                    setCursor(.resizeLeftRight)
                case .top, .bottom:
                    setCursor(.resizeUpDown)
                case .topLeft, .bottomRight:
                    setCursor(.resizeNWSE)
                case .topRight, .bottomLeft:
                    setCursor(.resizeNESW)
                }
            case .none:
                if annotationTool == .eraser || annotationTool == .stepStamp {
                    setCursor(.crosshair)
                } else {
                    setCursor(.arrow)
                }
            }
        case .idle, .exporting, .scrollingCapture:
            setCursor(.arrow)
        }
    }

    private func currentRenderSnapshot(style: ScreenshotStyle? = nil) -> ScreenshotRenderSnapshot? {
        guard let source = screenImage, let selection else {
            return nil
        }
        let allAnnotations = annotations + (draftAnnotation.map { [$0] } ?? [])
        if isEditingPin, let baseImage = editingBaseCGImage {
            let w = selection.width
            let h = selection.height
            return ScreenshotRenderSnapshot(
                source: baseImage,
                screenFrame: CGRect(x: 0, y: 0, width: w, height: h),
                displaySources: [],
                selection: ScreenshotRect(x: 0, y: 0, width: w, height: h),
                annotations: allAnnotations,
                style: style ?? currentSessionStyle
            )
        }
        // Long-image sessions display a fitted rect on screen, but export must use the full bitmap.
        if isLongImageSession {
            let w = Double(source.width)
            let h = Double(source.height)
            return ScreenshotRenderSnapshot(
                source: source,
                screenFrame: CGRect(x: 0, y: 0, width: w, height: h),
                displaySources: [],
                selection: ScreenshotRect(x: 0, y: 0, width: w, height: h),
                annotations: allAnnotations,
                style: style ?? currentSessionStyle
            )
        }
        // Rebuild style from live fields so export canvas margin matches the「间距」slider exactly.
        return ScreenshotRenderSnapshot(
            source: source,
            screenFrame: screenFrame,
            displaySources: makeDisplaySources(intersecting: selection),
            selection: selection,
            annotations: allAnnotations,
            style: style ?? currentSessionStyle
        )
    }

    private func makeDisplaySources(intersecting selection: ScreenshotRect? = nil) -> [ScreenshotRenderer.DisplaySource] {
        let selectionFrame = selection.map {
            let s = $0.standardized
            return CGRect(x: s.minX, y: s.minY, width: s.width, height: s.height)
        }
        let filtered = selectionFrame.map { frame in
            let matches = displaySnapshots.filter { $0.frame.intersects(frame) }
            return matches.isEmpty ? displaySnapshots : matches
        } ?? displaySnapshots
        return filtered.map {
            ScreenshotRenderer.DisplaySource(
                displayID: $0.displayID,
                frame: $0.frame,
                backingScaleFactor: Double($0.backingScaleFactor),
                cgImage: $0.cgImage
            )
        }
    }

    private nonisolated static func cropImage(snapshot: ScreenshotRenderSnapshot) -> CGImage? {
        if snapshot.displaySources.count > 1 {
            return ScreenshotRenderer.crop(sources: snapshot.displaySources, selection: snapshot.selection)
        }
        if let single = snapshot.displaySources.first {
            return ScreenshotRenderer.crop(
                source: single.cgImage,
                screenFrame: single.frame,
                selection: snapshot.selection
            )
        }
        return ScreenshotRenderer.crop(
            source: snapshot.source,
            screenFrame: snapshot.screenFrame,
            selection: snapshot.selection
        )
    }

    private nonisolated static func renderPNGData(snapshot: ScreenshotRenderSnapshot) -> Data? {
        renderData(snapshot: snapshot, format: .png)
    }

    private nonisolated static func renderData(
        snapshot: ScreenshotRenderSnapshot,
        format: ImageExportFormat
    ) -> Data? {
        if snapshot.displaySources.count > 1 {
            return ScreenshotRenderer.render(
                sources: snapshot.displaySources,
                selection: snapshot.selection,
                annotations: snapshot.annotations,
                style: snapshot.style,
                format: format
            )
        }
        if let single = snapshot.displaySources.first {
            return ScreenshotRenderer.render(
                source: single.cgImage,
                screenFrame: single.frame,
                selection: snapshot.selection,
                annotations: snapshot.annotations,
                style: snapshot.style,
                format: format
            )
        }
        return ScreenshotRenderer.render(
            source: snapshot.source,
            screenFrame: snapshot.screenFrame,
            selection: snapshot.selection,
            annotations: snapshot.annotations,
            style: snapshot.style,
            format: format
        )
    }

    private var currentSessionStyle: ScreenshotStyle {
        ScreenshotStyle(
            cornerRadius: liveCornerRadius,
            shadowEnabled: liveShadowEnabled,
            shadowBlur: liveShadowBlur,
            contentPadding: liveContentPadding,
            strokeWidthNormalized: strokeWidthNormalized,
            textFontNormalized: textFontNormalized,
            mosaicBlockSize: mosaicBlockSize,
            numberedTextEnabled: numberedTextEnabled,
            renumberNumberedTextOnDelete: appState?.settings.screenshotStyle.renumberNumberedTextOnDelete ?? true,
            arrowCurved: arrowCurved,
            lineStyle: lineStyle,
            rectangleCornerRadius: rectangleCornerRadius,
            lastAnnotationTool: rememberedAnnotationTool,
            // 这两项只在设置里改，截图过程中保存样式时不能用会话里的旧值覆盖。
            rememberLastAnnotationTool: appState?.settings.screenshotStyle.rememberLastAnnotationTool ?? true,
            defaultAnnotationTool: appState?.settings.screenshotStyle.defaultAnnotationTool ?? .rectangle,
            toolSizesByDisplay: toolSizesByDisplay,
            annotationColor: annotationColor,
            customAnnotationColor: customAnnotationColor,
            elementSnapDelayMilliseconds: appState?.settings.screenshotStyle.elementSnapDelayMilliseconds
                ?? ScreenshotStyle.defaultElementSnapDelayMilliseconds,
            postSelectionAction: appState?.settings.screenshotStyle.postSelectionAction ?? .annotate,
            highlighterStyle: highlighterStyle,
            highlighterOpacity: highlighterOpacity,
            eraserMode: eraserMode,
            hdrToneMappingEnabled: appState?.settings.screenshotStyle.hdrToneMappingEnabled ?? true,
            captureOccludedWindows: appState?.settings.screenshotStyle.captureOccludedWindows ?? false,
            backdropPreset: liveBackdropPreset,
            windowChrome: liveWindowChrome,
            cardBorderEnabled: liveCardBorderEnabled,
            backdropAspectRatio: liveBackdropAspectRatio
        )
    }

    private func applySessionStyle(_ style: ScreenshotStyle) {
        liveCornerRadius = style.cornerRadius
        liveShadowEnabled = style.shadowEnabled
        liveShadowBlur = style.shadowBlur
        liveContentPadding = style.contentPadding
        liveBackdropPreset = style.backdropPreset
        liveWindowChrome = style.windowChrome
        liveCardBorderEnabled = style.cardBorderEnabled
        liveBackdropAspectRatio = style.backdropAspectRatio
        mosaicBlockSize = style.mosaicBlockSize
        numberedTextEnabled = style.numberedTextEnabled
        arrowCurved = style.arrowCurved
        lineStyle = style.lineStyle
        rectangleCornerRadius = style.rectangleCornerRadius
        highlighterStyle = style.highlighterStyle
        highlighterOpacity = style.highlighterOpacity
        eraserMode = style.eraserMode
        rememberedAnnotationTool = style.lastAnnotationTool
        toolSizesByDisplay = style.toolSizesByDisplay
        annotationColor = style.annotationColor
        customAnnotationColor = style.customAnnotationColor
        let sizes = style.toolSizes(forDisplay: toolSizeDisplayKey)
        strokeWidthNormalized = sizes.strokeWidthNormalized
        textFontNormalized = sizes.textFontNormalized
    }

    private func ensureMosaicPreviewReady() {
        let needsRebuild: Bool
        if isEditingPin || isLongImageSession || displaySnapshots.isEmpty {
            needsRebuild = mosaicPreviewImage == nil
        } else {
            needsRebuild = mosaicPreviewImage == nil || displaySnapshots.contains(where: { $0.mosaicPreviewImage == nil })
        }
        if needsRebuild {
            _ = rebuildMosaicPreviews(blockSize: mosaicBlockSize)
        }
    }

    @discardableResult
    private func rebuildMosaicPreviews(blockSize: Double) -> Bool {
        if isEditingPin, let baseImage = editingBaseCGImage, let selection {
            let logical = CGRect(x: 0, y: 0, width: selection.width, height: selection.height)
            guard let preview = ScreenshotRenderer.mosaicPreviewImage(
                source: baseImage,
                screenFrame: logical,
                blockSizePoints: blockSize
            ) else { return false }
            mosaicPreviewImage = preview
            return true
        }
        if isLongImageSession || displaySnapshots.isEmpty {
            guard let preview = makeMosaicPreview(blockSize: blockSize) else { return false }
            mosaicPreviewImage = preview
            return true
        }
        var updated: [ScreenshotDisplaySnapshot] = []
        updated.reserveCapacity(displaySnapshots.count)
        for var snap in displaySnapshots {
            guard let preview = ScreenshotRenderer.mosaicPreviewImage(
                source: snap.cgImage,
                screenFrame: snap.frame,
                blockSizePoints: blockSize
            ) else {
                return false
            }
            snap.mosaicPreviewImage = preview
            updated.append(snap)
        }
        displaySnapshots = updated
        mosaicPreviewImage = updated.first?.mosaicPreviewImage
        return true
    }

    func previewImage(for displayID: CGDirectDisplayID) -> NSImage? {
        if isLongImageSession {
            return screenPreviewImage
        }
        return displaySnapshots.first(where: { $0.displayID == displayID })?.previewImage
            ?? screenPreviewImage
    }

    func mosaicPreviewImage(for displayID: CGDirectDisplayID) -> NSImage? {
        if isLongImageSession || isEditingPin {
            return mosaicPreviewImage
        }
        return displaySnapshots.first(where: { $0.displayID == displayID })?.mosaicPreviewImage
            ?? mosaicPreviewImage
    }

    private func displayDescriptors() -> [ScreenshotDisplayDescriptor] {
        displaySnapshots.map {
            ScreenshotDisplayDescriptor(
                displayID: $0.displayID,
                frame: ScreenshotRect(
                    x: Double($0.frame.minX),
                    y: Double($0.frame.minY),
                    width: Double($0.frame.width),
                    height: Double($0.frame.height)
                ),
                backingScaleFactor: Double($0.backingScaleFactor),
                pixelWidth: $0.cgImage.width,
                pixelHeight: $0.cgImage.height
            )
        }
    }

    private func primaryDisplayID(for rect: ScreenshotRect?) -> CGDirectDisplayID? {
        guard !displaySnapshots.isEmpty else { return nil }
        guard let rect else { return displaySnapshots.first?.displayID }
        let mouse = NSEvent.mouseLocation
        return ScreenshotMultiDisplayGeometry.primaryDisplayID(
            for: rect,
            in: displayDescriptors(),
            pointer: (Double(mouse.x), Double(mouse.y))
        ) ?? displaySnapshots.first?.displayID
    }

    private func activeScreen(for rect: ScreenshotRect?) -> NSScreen? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        if let targetID = primaryDisplayID(for: rect),
           let matched = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? CGDirectDisplayID) == targetID }) {
            return matched
        }
        if let rect {
            let center = NSPoint(x: rect.midX, y: rect.midY)
            if let matched = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return matched
            }
        }
        return panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    func shouldRenderToolbar(on displayID: CGDirectDisplayID) -> Bool {
        guard let selection else { return false }
        guard displaySnapshots.count > 1 else { return true }
        return primaryDisplayID(for: selection) == displayID
    }

    func shouldRenderColorPickHUD(on displayID: CGDirectDisplayID) -> Bool {
        guard displaySnapshots.count > 1 else { return true }
        if let snap = displaySnapshots.first(where: { $0.frame.contains(pickPointerLocation) }) {
            return snap.displayID == displayID
        }
        return displaySnapshots.first?.displayID == displayID
    }

    func shouldRenderHoverHint(on displayID: CGDirectDisplayID, rect: ScreenshotRect) -> Bool {
        guard displaySnapshots.count > 1 else { return true }
        let pt = NSPoint(x: rect.midX, y: rect.midY)
        if let snap = displaySnapshots.first(where: { $0.frame.contains(pt) }) {
            return snap.displayID == displayID
        }
        return displaySnapshots.first?.displayID == displayID
    }

    func shouldRenderStatusMessage(on displayID: CGDirectDisplayID) -> Bool {
        guard displaySnapshots.count > 1 else { return true }
        if let selection {
            return primaryDisplayID(for: selection) == displayID
        }
        let mouse = NSEvent.mouseLocation
        if let snap = displaySnapshots.first(where: { $0.frame.contains(mouse) }) {
            return snap.displayID == displayID
        }
        return displaySnapshots.first?.displayID == displayID
    }

    private func makeMosaicPreview(blockSize: Double) -> NSImage? {
        guard let screenImage, screenFrame.width > 0, screenFrame.height > 0 else { return nil }
        if isLongImageSession, let selection {
            let logical = CGRect(x: 0, y: 0, width: selection.width, height: selection.height)
            return ScreenshotRenderer.mosaicPreviewImage(
                source: screenImage,
                screenFrame: logical,
                blockSizePoints: blockSize
            )
        }
        return ScreenshotRenderer.mosaicPreviewImage(
            source: screenImage,
            screenFrame: screenFrame,
            blockSizePoints: blockSize
        )
    }

    @discardableResult
    private static func writePNGToPasteboard(_ data: Data) -> Bool {
        ClipboardCoordinator.shared.writePNG(
            data,
            policy: .ingestOnce(.image(data: data, fileExtension: "png"))
        )
    }

    private func annotation(
        kind: ScreenshotAnnotationKind,
        from start: (x: Double, y: Double),
        to end: (x: Double, y: Double),
        in selection: ScreenshotRect
    ) -> ScreenshotAnnotation {
        let w = max(selection.width, 1)
        let h = max(selection.height, 1)
        // Normalized with top-left origin for consistent drawing in overlay & renderer.
        let startX = (start.x - selection.minX) / w
        let startY = 1 - (start.y - selection.minY) / h
        let endX = (end.x - selection.minX) / w
        let endY = 1 - (end.y - selection.minY) / h
        let curvature = kind == .arrow && arrowCurved
            ? ScreenshotCurvedArrowGeometry.curvature(
                startX: startX * w,
                startY: startY * h,
                endX: endX * w,
                endY: endY * h
            )
            : 0
        let lineWidth = kind == .mosaic
            ? ScreenshotStyle.defaultStrokeWidthNormalized
            : ScreenshotStyle.annotationLineWidth(
                strokeWidth: kind == .highlighter ? strokeWidthNormalized * 2.5 : strokeWidthNormalized,
                selectionShortSide: min(w, h)
            )
        let sequence: Int? = {
            if kind == .stepStamp {
                return ScreenshotAnnotationNumbering.nextNumber(in: annotations)
            }
            if numberedTextEnabled && kind.drawsSequenceBadge {
                return ScreenshotAnnotationNumbering.nextNumber(in: annotations)
            }
            return nil
        }()
        return ScreenshotAnnotation(
            kind: kind,
            startX: startX,
            startY: startY,
            endX: endX,
            endY: endY,
            lineWidthNormalized: lineWidth,
            color: annotationColor,
            // 拖动中的草稿还没进 annotations，所以每次算出来都是同一个序号。
            sequenceNumber: sequence,
            lineStyle: (kind == .line || kind == .ellipse) ? lineStyle : .solid,
            curvature: curvature,
            cornerRadiusNormalized: kind == .rectangle
                ? ScreenshotStyle.annotationCornerRadius(
                    radius: rectangleCornerRadius,
                    selectionShortSide: min(w, h)
                )
                : 0,
            highlighterStyle: kind == .highlighter ? highlighterStyle : .freehand,
            highlighterOpacity: highlighterOpacity
        )
    }

    /// 屏幕点换算到选区内的归一化坐标（左上为原点）。
    private func normalizedPoint(x: Double, y: Double, in selection: ScreenshotRect) -> ScreenshotPoint {
        ScreenshotPoint(
            x: (x - selection.minX) / max(selection.width, 1),
            y: 1 - (y - selection.minY) / max(selection.height, 1)
        )
    }

    private func penAnnotation(points: [ScreenshotPoint], in selection: ScreenshotRect) -> ScreenshotAnnotation {
        ScreenshotAnnotation(
            kind: .pen,
            startX: 0,
            startY: 0,
            endX: 0,
            endY: 0,
            lineWidthNormalized: ScreenshotStyle.annotationLineWidth(
                strokeWidth: strokeWidthNormalized,
                selectionShortSide: min(selection.width, selection.height)
            ),
            color: annotationColor,
            lineStyle: lineStyle,
            points: points
        )
    }

    private func highlighterFreehandAnnotation(
        points: [ScreenshotPoint],
        in selection: ScreenshotRect
    ) -> ScreenshotAnnotation {
        ScreenshotAnnotation(
            kind: .highlighter,
            startX: 0,
            startY: 0,
            endX: 0,
            endY: 0,
            lineWidthNormalized: ScreenshotStyle.annotationLineWidth(
                strokeWidth: strokeWidthNormalized * 2.5,
                selectionShortSide: min(selection.width, selection.height)
            ),
            color: annotationColor,
            points: points,
            highlighterStyle: .freehand,
            highlighterOpacity: highlighterOpacity
        )
    }

    private func restoreMaskAnnotation(
        points: [ScreenshotPoint],
        in selection: ScreenshotRect
    ) -> ScreenshotAnnotation {
        ScreenshotAnnotation(
            kind: .eraser,
            startX: 0,
            startY: 0,
            endX: 0,
            endY: 0,
            lineWidthNormalized: ScreenshotStyle.annotationLineWidth(
                strokeWidth: strokeWidthNormalized * 2.5,
                selectionShortSide: min(selection.width, selection.height)
            ),
            points: points
        )
    }

    private func persistSessionStyle() {
        let session = currentSessionStyle
        appState?.updateSettings { settings in
            // 仅持久化标注工具习惯，保留用户已保存的输出外观默认设置（外观通过「设为默认」显式保存）。
            var updated = session
            updated.cornerRadius = settings.screenshotStyle.cornerRadius
            updated.shadowEnabled = settings.screenshotStyle.shadowEnabled
            updated.shadowBlur = settings.screenshotStyle.shadowBlur
            updated.contentPadding = settings.screenshotStyle.contentPadding
            updated.backdropPreset = settings.screenshotStyle.backdropPreset
            updated.windowChrome = settings.screenshotStyle.windowChrome
            updated.cardBorderEnabled = settings.screenshotStyle.cardBorderEnabled
            updated.backdropAspectRatio = settings.screenshotStyle.backdropAspectRatio
            settings.screenshotStyle = updated
        }
    }

    private nonisolated static func captureDisplayStatic(
        request: CaptureDisplayRequest,
        excludedSnapshot: ScreenshotHDRCapture.ExcludedWindowsSnapshot? = nil
    ) async -> CGImage? {
        guard let hdrInput = request.hdrInput, hdrInput.isHDREnabled else {
            return await captureDisplaySDRStatic(request: request, excludedSnapshot: excludedSnapshot)
        }
        // Active EDR headroom only means the display *can* show highlights (MacBook displays report it whenever
        // brightness is below maximum). Take the exact SDR frame alongside the float capture and keep it unless
        // the frame really holds HDR highlights; tone mapping SDR content would turn white into gray (243).
        async let sdrImage = captureDisplaySDRStatic(request: request, excludedSnapshot: excludedSnapshot)
        if let hdrMapped = await ScreenshotHDRCapture.captureAndToneMapHDR(
            input: hdrInput,
            excludedSnapshot: excludedSnapshot
        ) {
            return hdrMapped
        }
        return await sdrImage
    }

    private nonisolated static func captureDisplaySDRStatic(
        request: CaptureDisplayRequest,
        excludedSnapshot: ScreenshotHDRCapture.ExcludedWindowsSnapshot?
    ) async -> CGImage? {
        // When recording chrome windows must be excluded, capture via ScreenCaptureKit first so the
        // red region frame & recording HUD do not leak into the screenshot without flickering on screen.
        if let excludedSnapshot, !excludedSnapshot.excludedWindows.isEmpty {
            if let image = await captureDisplayWithScreenCaptureKitStatic(
                request: request,
                excludedSnapshot: excludedSnapshot
            ) {
                return imageWithFallbackColorSpace(image, fallback: request.fallbackColorSpace)
            }
        }
        // SDR fast path: Quartz native display buffer (zero float buffers, zero tone mapping).
        let quartzStart = CFAbsoluteTimeGetCurrent()
        if let image = CGDisplayCreateImage(request.displayID) {
            let quartzMs = Int((CFAbsoluteTimeGetCurrent() - quartzStart) * 1000)
            DiagnosticLogger.info(
                .screenshot,
                "capture quartz size=\(image.width)x\(image.height) scale=\(request.backingScaleFactor) ms=\(quartzMs)"
            )
            return imageWithFallbackColorSpace(image, fallback: request.fallbackColorSpace)
        }
        // Fallback to ScreenCaptureKit 32BGRA if Quartz returns nil.
        if let image = await captureDisplayWithScreenCaptureKitStatic(
            request: request,
            excludedSnapshot: excludedSnapshot
        ) {
            return imageWithFallbackColorSpace(image, fallback: request.fallbackColorSpace)
        }
        return nil
    }

    /// SCK 或长截图桥接可能省略 ICC；只替换元数据，不改动原始像素。
    private func imageWithDisplayColorSpace(_ image: CGImage, for screen: NSScreen) -> CGImage {
        let colorSpace = screen.colorSpace?.cgColorSpace
            ?? screen.colorSpace?.iccProfileData.flatMap({ CGColorSpace(iccData: $0 as CFData) })
        return Self.imageWithFallbackColorSpace(image, fallback: colorSpace)
    }

    private nonisolated static func imageWithFallbackColorSpace(
        _ image: CGImage,
        fallback colorSpace: CGColorSpace?
    ) -> CGImage {
        let imageHasICC = image.colorSpace.map {
            $0.copyICCData() != nil
        } ?? false
        guard !imageHasICC,
              let colorSpace,
              colorSpace.model == .rgb,
              let provider = image.dataProvider else {
            return image
        }

        return CGImage(
            width: image.width,
            height: image.height,
            bitsPerComponent: image.bitsPerComponent,
            bitsPerPixel: image.bitsPerPixel,
            bytesPerRow: image.bytesPerRow,
            space: colorSpace,
            bitmapInfo: image.bitmapInfo,
            provider: provider,
            decode: image.decode,
            shouldInterpolate: false,
            intent: image.renderingIntent
        ) ?? image
    }

    /// 原生像素、以显示器为参考的静态截图；取样器读取原始像素后再转 sRGB。
    private nonisolated static func captureDisplayWithScreenCaptureKitStatic(
        request: CaptureDisplayRequest,
        excludedSnapshot: ScreenshotHDRCapture.ExcludedWindowsSnapshot? = nil
    ) async -> CGImage? {
        do {
            let resolvedDisplay: SCDisplay?
            if let provided = excludedSnapshot?.displaysByID[request.displayID] {
                resolvedDisplay = provided
            } else {
                resolvedDisplay = try await ScreenshotHDRCapture.resolveCachedDisplay(for: request.displayID)
            }
            guard let display = resolvedDisplay else {
                return nil
            }
            let filter = SCContentFilter(
                display: display,
                excludingWindows: excludedSnapshot?.excludedWindows ?? []
            )
            let scale = Double(request.backingScaleFactor)
            let pixels = ScreenCaptureGeometry.nativePixelSize(
                pointWidth: Double(request.frame.width),
                pointHeight: Double(request.frame.height),
                backingScale: scale
            )
            let config = SCStreamConfiguration()
            config.width = pixels.width
            config.height = pixels.height
            config.showsCursor = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            DiagnosticLogger.info(
                .screenshot,
                "capture sck size=\(image.width)x\(image.height) scale=\(scale) points=\(display.width)x\(display.height)"
            )
            return image
        } catch {
            DiagnosticLogger.warn(
                .screenshot,
                "sck capture failed=\(error.localizedDescription)"
            )
            return nil
        }
    }

    private func displayUUID(for screen: NSScreen) -> String? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let displayID = screen.deviceDescription[key] as? CGDirectDisplayID,
              let unmanagedUUID = CGDisplayCreateUUIDFromDisplayID(displayID),
              let value = CFUUIDCreateString(kCFAllocatorDefault, unmanagedUUID.takeRetainedValue()) else {
            return nil
        }
        return value as NSString as String
    }

    private func screen(matchingDisplayUUID displayUUID: String?) -> NSScreen? {
        guard let displayUUID else { return nil }
        return NSScreen.screens.first { self.displayUUID(for: $0) == displayUUID }
    }

    private static func currentSnappableSelfWindowIDs() -> Set<CGWindowID> {
        Set(
            NSApp.windows.compactMap { window in
                guard window.isVisible,
                      !window.isMiniaturized,
                      window.windowNumber > 0,
                      window.level == .normal,
                      window.styleMask.contains(.titled),
                      !window.ignoresMouseEvents else {
                    return nil
                }
                return CGWindowID(window.windowNumber)
            }
        )
    }

    private nonisolated static func collectWindowCandidates(
        screenRects: [ScreenshotRect],
        primaryTop: Double,
        snappableSelfWindowIDs: Set<CGWindowID>,
        excludedWindowIDs: Set<CGWindowID> = [],
        allowSelfSnap: Bool
    ) -> [ScreenshotWindowCandidate] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let maxSelfSnapLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let unionRect = ScreenshotMultiDisplayGeometry.unionBounds(of: screenRects)

        var result: [ScreenshotWindowCandidate] = []
        for window in info {
            guard (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let windowNumber = window[kCGWindowNumber as String] as? Int,
                  windowNumber > 0,
                  let ownerPID = window[kCGWindowOwnerPID as String] as? Int,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  ScreenshotWindowHitTest.shouldIncludeCandidateWindow(
                      windowID: CGWindowID(windowNumber),
                      ownerPID: pid_t(ownerPID),
                      ownPID: ownPID,
                      layer: layer,
                      snappableSelfWindowIDs: snappableSelfWindowIDs,
                      excludedWindowIDs: excludedWindowIDs,
                      allowSelfSnap: allowSelfSnap,
                      maxSelfSnapLayer: maxSelfSnapLayer
                  ),
                  let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let quartzFrame = CGRect(dictionaryRepresentation: boundsDictionary),
                  quartzFrame.width >= 40,
                  quartzFrame.height >= 40 else {
                continue
            }
            // Skip menu bar / full desktop-sized desktop windows lightly.
            let appKitFrame = ScreenshotRect(
                x: Double(quartzFrame.minX),
                y: Double(primaryTop - quartzFrame.maxY),
                width: Double(quartzFrame.width),
                height: Double(quartzFrame.height)
            )
            guard screenRects.contains(where: { ($0.intersection(with: appKitFrame)?.area ?? 0) >= 40 * 40 }),
                  let clipped = appKitFrame.intersection(with: unionRect),
                  clipped.area >= 40 * 40 else {
                continue
            }
            // Skip nearly full-screen wallpaper-like layers that match the screen exactly when tiny title.
            result.append(
                ScreenshotWindowCandidate(
                    windowID: CGWindowID(windowNumber),
                    rect: clipped,
                    unclippedRect: appKitFrame,
                    processID: pid_t(ownerPID)
                )
            )
        }
        return result
    }

    // MARK: - Occluded window independent capture & fake x-ray preview

    private var isOccludedWindowCaptureEnabled: Bool {
        appState?.settings.screenshotStyle.captureOccludedWindows == true
    }

    private func resetOccludedWindowSessionState(cancelInFlightTasks: Bool = true) {
        if cancelInFlightTasks {
            shareableWindowsTask?.cancel()
            for task in occludedWindowTasks.values {
                task.cancel()
            }
        }
        shareableWindowsTask = nil
        occludedWindowTasks.removeAll(keepingCapacity: false)
        occludedWindowCache.removeAll(keepingCapacity: false)
        lockedOccludedWindowID = nil
        hoverState.setOccludedPreview(nil)
    }

    private func syncOccludedHoverPreview(for target: ScreenshotHoverTarget?) {
        guard isOccludedWindowCaptureEnabled,
              phase == .selecting,
              dragSession == nil,
              let target,
              target.kind != .fullScreen,
              let windowID = currentHoverWindowID,
              spatialIndex.isOccluded(windowID: windowID) else {
            hoverState.setOccludedPreview(nil)
            return
        }

        if let cached = occludedWindowCache[windowID] {
            if spatialIndex.isOccluded(windowID: windowID, in: target.rect) {
                hoverState.setOccludedPreview(cached)
            } else {
                hoverState.setOccludedPreview(nil)
            }
            return
        }

        hoverState.setOccludedPreview(nil)
        _ = ensureOccludedWindowCaptureTask(windowID: windowID)
    }

    private struct SendableSCDisplay: @unchecked Sendable {
        let display: SCDisplay
    }

    private struct SendableShareableSnapshot: Sendable {
        let windows: [CGWindowID: SendableSCWindow]
        let displays: [CGDirectDisplayID: SendableSCDisplay]

        static let empty = SendableShareableSnapshot(windows: [:], displays: [:])
    }

    private struct OccludedDisplayCaptureTarget: Sendable {
        let displayID: CGDirectDisplayID
        let displayRect: ScreenshotRect
        let localSourceRect: ScreenshotRect
        let globalAppKitRect: ScreenshotRect
        let backingScale: Double
    }

    private func ensureShareableWindowsTask() -> Task<SendableShareableSnapshot, Never> {
        if let existing = shareableWindowsTask {
            return existing
        }
        let task = Task.detached(priority: .userInitiated) { () -> SendableShareableSnapshot in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    true,
                    onScreenWindowsOnly: true
                )
                var windowsMap: [CGWindowID: SendableSCWindow] = [:]
                windowsMap.reserveCapacity(content.windows.count)
                for window in content.windows {
                    windowsMap[window.windowID] = SendableSCWindow(window: window)
                }
                var displaysMap: [CGDirectDisplayID: SendableSCDisplay] = [:]
                displaysMap.reserveCapacity(content.displays.count)
                for display in content.displays {
                    displaysMap[display.displayID] = SendableSCDisplay(display: display)
                }
                return SendableShareableSnapshot(windows: windowsMap, displays: displaysMap)
            } catch {
                DiagnosticLogger.warn(.screenshot, "occluded window list failed=\(error.localizedDescription)")
                return .empty
            }
        }
        shareableWindowsTask = task
        return task
    }

    @discardableResult
    private func ensureOccludedWindowCaptureTask(
        windowID: CGWindowID
    ) -> Task<CapturedOccludedWindowImage?, Never>? {
        if let existing = occludedWindowTasks[windowID] {
            return existing
        }
        guard let candidate = windowCandidates.first(where: { $0.windowID == windowID }) else {
            return nil
        }
        let sourceSnapshots = baselineDisplaySnapshots.isEmpty ? displaySnapshots : baselineDisplaySnapshots
        let displayTargets: [OccludedDisplayCaptureTarget] = sourceSnapshots.compactMap { snap in
            let dispRect = ScreenshotRect(
                x: Double(snap.frame.minX),
                y: Double(snap.frame.minY),
                width: Double(snap.frame.width),
                height: Double(snap.frame.height)
            )
            guard let mapped = ScreenshotMultiDisplayGeometry.displayLocalTopLeftSourceRect(
                windowRect: candidate.unclippedRect,
                displayRect: dispRect
            ) else {
                return nil
            }
            return OccludedDisplayCaptureTarget(
                displayID: snap.displayID,
                displayRect: dispRect,
                localSourceRect: mapped.localSourceRect,
                globalAppKitRect: mapped.globalAppKitRect,
                backingScale: max(1.0, Double(snap.backingScaleFactor))
            )
        }
        guard !displayTargets.isEmpty else {
            return nil
        }
        let dominantScale = ScreenshotMultiDisplayGeometry.dominantBackingScale(
            for: candidate.unclippedRect,
            in: sourceSnapshots.map {
                (
                    frame: ScreenshotRect(
                        x: Double($0.frame.minX),
                        y: Double($0.frame.minY),
                        width: Double($0.frame.width),
                        height: Double($0.frame.height)
                    ),
                    backingScaleFactor: Double($0.backingScaleFactor)
                )
            }
        )
        let shareableTask = ensureShareableWindowsTask()
        let sessionID = captureSessionID
        let unclippedRect = candidate.unclippedRect

        let task = Task.detached(priority: .userInitiated) { () -> CapturedOccludedWindowImage? in
            guard !Task.isCancelled else { return nil }
            let shareable = await shareableTask.value
            guard !Task.isCancelled,
                  let wrapped = shareable.windows[windowID] else {
                return nil
            }
            var slices: [CapturedOccludedWindowSlice] = []
            slices.reserveCapacity(displayTargets.count)
            for target in displayTargets {
                guard !Task.isCancelled else { return nil }
                if let scDisplay = shareable.displays[target.displayID]?.display,
                   let sliceImage = await Self.captureWindowOnDisplayStatic(
                       window: wrapped.window,
                       display: scDisplay,
                       localSourceRect: target.localSourceRect,
                       backingScale: target.backingScale
                   ) {
                    slices.append(
                        CapturedOccludedWindowSlice(
                            displayID: target.displayID,
                            cgImage: sliceImage,
                            appKitRect: target.globalAppKitRect
                        )
                    )
                } else if let fallbackImage = await Self.captureIndependentWindowStatic(
                    window: wrapped.window,
                    unclippedRect: unclippedRect,
                    backingScale: dominantScale
                ) {
                    // Fallback: map full window capture via unclippedRect onto this display.
                    slices.append(
                        CapturedOccludedWindowSlice(
                            displayID: target.displayID,
                            cgImage: fallbackImage,
                            appKitRect: unclippedRect
                        )
                    )
                }
            }
            guard !slices.isEmpty else { return nil }
            return CapturedOccludedWindowImage(
                windowID: windowID,
                slices: slices
            )
        }
        occludedWindowTasks[windowID] = task

        Task { @MainActor [weak self] in
            let captured = await task.value
            guard let self, self.captureSessionID == sessionID else { return }
            self.occludedWindowTasks[windowID] = nil
            guard let captured else { return }
            let preview = self.makeOccludedPreview(from: captured)
            self.occludedWindowCache[windowID] = preview
            if self.phase == .selecting, self.currentHoverWindowID == windowID {
                self.syncOccludedHoverPreview(for: self.hoverSnapTarget)
            }
        }
        return task
    }

    private func makeOccludedPreview(from captured: CapturedOccludedWindowImage) -> ScreenshotOccludedWindowPreview {
        var slicesByDisplay: [CGDirectDisplayID: ScreenshotOccludedWindowPreview.Slice] = [:]
        slicesByDisplay.reserveCapacity(captured.slices.count)
        for slice in captured.slices {
            let preview = NSImage(
                cgImage: slice.cgImage,
                size: NSSize(width: slice.appKitRect.width, height: slice.appKitRect.height)
            )
            slicesByDisplay[slice.displayID] = ScreenshotOccludedWindowPreview.Slice(
                displayID: slice.displayID,
                cgImage: slice.cgImage,
                previewImage: preview,
                appKitRect: slice.appKitRect
            )
        }
        return ScreenshotOccludedWindowPreview(
            windowID: captured.windowID,
            slicesByDisplayID: slicesByDisplay
        )
    }

    private func applyOccludedWindowToDisplaySnapshots(_ occluded: ScreenshotOccludedWindowPreview) {
        let baseSnapshots = baselineDisplaySnapshots.isEmpty ? displaySnapshots : baselineDisplaySnapshots
        guard !baseSnapshots.isEmpty else { return }

        let primaryID = baseSnapshots.first(where: { $0.cgImage === baselineScreenImage })?.displayID
            ?? baseSnapshots.first?.displayID
        var updated: [ScreenshotDisplaySnapshot] = []
        updated.reserveCapacity(baseSnapshots.count)
        var didCompositeAny = false

        for snap in baseSnapshots {
            if let slice = occluded.slice(for: snap.displayID),
               let composited = Self.compositeWindowImage(
                   slice.cgImage,
                   windowRect: slice.appKitRect,
                   onto: snap.cgImage,
                   displayFrame: snap.frame
               ) {
                didCompositeAny = true
                updated.append(
                    ScreenshotDisplaySnapshot(
                        displayID: snap.displayID,
                        displayUUID: snap.displayUUID,
                        frame: snap.frame,
                        backingScaleFactor: snap.backingScaleFactor,
                        cgImage: composited,
                        previewImage: nsImage(from: composited, screenFrame: snap.frame),
                        mosaicPreviewImage: nil
                    )
                )
            } else {
                var cleanSnap = snap
                cleanSnap.mosaicPreviewImage = nil
                updated.append(cleanSnap)
            }
        }

        guard didCompositeAny else { return }
        displaySnapshots = updated
        if let primarySnap = updated.first(where: { $0.displayID == primaryID }) ?? updated.first {
            screenImage = primarySnap.cgImage
            screenPreviewImage = updated.count == 1 ? primarySnap.previewImage : nil
        }
        let hadMosaic = mosaicPreviewImage != nil
        mosaicPreviewImage = nil
        if hadMosaic || annotationTool == .mosaic || annotations.contains(where: { $0.kind == .mosaic }) {
            rebuildMosaicPreviews(blockSize: mosaicBlockSize)
        }
        displaySnapshotRevision &+= 1
    }

    private nonisolated static func compositeDisplaySources(
        from baseSnapshots: [ScreenshotDisplaySnapshot],
        captured: CapturedOccludedWindowImage
    ) -> [ScreenshotRenderer.DisplaySource] {
        var slicesByDisplay: [CGDirectDisplayID: CapturedOccludedWindowSlice] = [:]
        for slice in captured.slices {
            slicesByDisplay[slice.displayID] = slice
        }
        return baseSnapshots.map { snap in
            let cgImage: CGImage
            if let slice = slicesByDisplay[snap.displayID],
               let composited = compositeWindowImage(
                   slice.cgImage,
                   windowRect: slice.appKitRect,
                   onto: snap.cgImage,
                   displayFrame: snap.frame
               ) {
                cgImage = composited
            } else {
                cgImage = snap.cgImage
            }
            return ScreenshotRenderer.DisplaySource(
                displayID: snap.displayID,
                frame: snap.frame,
                backingScaleFactor: Double(snap.backingScaleFactor),
                cgImage: cgImage
            )
        }
    }

    private nonisolated static func compositeWindowImage(
        _ windowImage: CGImage,
        windowRect: ScreenshotRect,
        onto baseImage: CGImage,
        displayFrame: CGRect
    ) -> CGImage? {
        guard displayFrame.width > 0, displayFrame.height > 0,
              baseImage.width > 0, baseImage.height > 0 else {
            return nil
        }
        let displayRect = ScreenshotRect(
            x: Double(displayFrame.minX),
            y: Double(displayFrame.minY),
            width: Double(displayFrame.width),
            height: Double(displayFrame.height)
        )
        guard windowRect.intersection(with: displayRect) != nil else {
            return nil
        }
        let colorSpace = baseImage.colorSpace
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: baseImage.width,
            height: baseImage.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(baseImage, in: CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height))

        let scaleX = Double(baseImage.width) / Double(displayFrame.width)
        let scaleY = Double(baseImage.height) / Double(displayFrame.height)
        let dstRect = CGRect(
            x: (windowRect.minX - Double(displayFrame.minX)) * scaleX,
            y: (windowRect.minY - Double(displayFrame.minY)) * scaleY,
            width: windowRect.width * scaleX,
            height: windowRect.height * scaleY
        )
        context.draw(windowImage, in: dstRect)
        return context.makeImage()
    }

    /// Captures a single window in `display`'s native compositor coordinate space and backing scale,
    /// avoiding `SCContentFilter(desktopIndependentWindow:)`'s full-screen framing/scale offset on
    /// mixed-DPI external monitors while still excluding all occluding windows above `window`.
    private nonisolated static func captureWindowOnDisplayStatic(
        window: SCWindow,
        display: SCDisplay,
        localSourceRect: ScreenshotRect,
        backingScale: Double
    ) async -> CGImage? {
        do {
            let filter = SCContentFilter(display: display, including: [window])
            let effectiveScale = max(1.0, backingScale)
            let pixels = ScreenCaptureGeometry.nativePixelSize(
                pointWidth: localSourceRect.width,
                pointHeight: localSourceRect.height,
                backingScale: effectiveScale
            )
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(
                x: localSourceRect.minX,
                y: localSourceRect.minY,
                width: localSourceRect.width,
                height: localSourceRect.height
            )
            config.width = pixels.width
            config.height = pixels.height
            config.showsCursor = false
            config.backgroundColor = .clear
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.captureResolution = .best
            config.scalesToFit = true
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } catch {
            DiagnosticLogger.warn(
                .screenshot,
                "occluded window display-sck capture failed id=\(window.windowID) display=\(display.displayID) err=\(error.localizedDescription)"
            )
            return nil
        }
    }

    private nonisolated static func captureIndependentWindowStatic(
        window: SCWindow,
        unclippedRect: ScreenshotRect,
        backingScale: Double
    ) async -> CGImage? {
        do {
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let effectiveScale = max(1.0, backingScale)
            let pointWidth = unclippedRect.width > 0 ? unclippedRect.width : Double(window.frame.width)
            let pointHeight = unclippedRect.height > 0 ? unclippedRect.height : Double(window.frame.height)
            let pixels = ScreenCaptureGeometry.nativePixelSize(
                pointWidth: pointWidth,
                pointHeight: pointHeight,
                backingScale: effectiveScale
            )
            let config = SCStreamConfiguration()
            config.width = pixels.width
            config.height = pixels.height
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.captureResolution = .best
            config.scalesToFit = true
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
        } catch {
            DiagnosticLogger.warn(
                .screenshot,
                "occluded window sck capture failed id=\(window.windowID) err=\(error.localizedDescription)"
            )
            return nil
        }
    }

    private func nsImage(from cgImage: CGImage, screenFrame: CGRect) -> NSImage {
        NSImage(cgImage: cgImage, size: screenFrame.size)
    }

    private var allOverlayPanels: [ScreenshotOverlayPanel] {
        if !overlayPanels.isEmpty {
            return overlayPanels
        }
        return panel.map { [$0] } ?? []
    }

    private var activeOverlayPanel: ScreenshotOverlayPanel? {
        allOverlayPanels.first(where: { $0 === NSApp.keyWindow }) ?? panel ?? overlayPanels.first
    }

    private func setAllOverlayPanelsLevel(_ level: NSWindow.Level) {
        for overlay in allOverlayPanels {
            overlay.level = level
        }
    }

    private func restoreAllOverlayPanelsLevel(_ level: NSWindow.Level) {
        for overlay in allOverlayPanels {
            overlay.level = level
            overlay.orderFrontRegardless()
        }
    }

    private func suspendOverlayForModalDialog() -> (() -> Void) {
        guard !allOverlayPanels.isEmpty else { return {} }
        modalOverlaySuspensionDepth += 1
        if modalOverlaySuspensionDepth == 1 {
            setAllOverlayPanelsLevel(.normal)
            recordSettingsPanel?.level = .normal
        }
        var didRestore = false
        return { [weak self] in
            guard !didRestore, let self else { return }
            didRestore = true
            guard self.modalOverlaySuspensionDepth > 0 else { return }
            self.modalOverlaySuspensionDepth -= 1
            guard self.modalOverlaySuspensionDepth == 0, !self.allOverlayPanels.isEmpty else { return }
            self.restoreAllOverlayPanelsLevel(.screenSaver)
            if let settingsPanel = self.recordSettingsPanel {
                settingsPanel.level = .screenSaver
                settingsPanel.orderFrontRegardless()
            }
        }
    }

    private func closeAllOverlayWindows() {
        for overlay in overlayPanels {
            overlay.contentView = nil
            overlay.orderOut(nil)
            overlay.close()
        }
        if let panel, !overlayPanels.contains(where: { $0 === panel }) {
            panel.contentView = nil
            panel.orderOut(nil)
            panel.close()
        }
        overlayPanels.removeAll()
        panel = nil
    }

    /// 每个阶段只接受当前交互窗口的按键，所有监听入口共用这一归属判断。
    private var keyboardEventWindow: NSWindow? {
        if showRecordPopover { return recordSettingsPanel }
        switch phase {
        case .idle:
            return nil
        case .scrollingCapture:
            return recordHUDPanel
        case .exporting where scrollingSession != nil || preScrollScreenImage != nil:
            return recordHUDPanel
        case .selecting, .annotating, .exporting:
            return activeOverlayPanel
        }
    }

    private func installMonitors() {
        removeMonitors()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .mouseMoved, .scrollWheel]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handleMouse(event)
        }
    }

    /// 在转换坐标前校验事件归属，避免其他窗口的点击落入截图选区。
    private func handleMouse(_ event: NSEvent) -> NSEvent? {
        let targetPanel = allOverlayPanels.first(where: { $0 === event.window }) ?? activeOverlayPanel
        guard let targetPanel,
              activeSavePanel == nil,
              !showRecordPopover,
              !targetPanel.ignoresMouseEvents,
              PanelEventRouting.accepts(event, in: targetPanel) else { return event }
        if event.type == .leftMouseDown, !targetPanel.isKeyWindow {
            targetPanel.makeKey()
        }
        let location = event.locationInWindow
        // Convert to screen coordinates.
        let screenPoint = targetPanel.convertToScreen(NSRect(origin: location, size: .zero)).origin
        // No text inputs exist during `.selecting`; skip full view-tree hitTest on 120 Hz mouse moves.
        let isOverTextInput = phase == .selecting ? false : PanelEventRouting.isOverTextInput(event)
        // 空的文字标注框允许双击完成，其余文本操作仍交给原生控件。
        if event.type == .leftMouseDown, event.clickCount >= 2,
           !isOverTextInput || textDraft != nil,
           handleAnnotatingDoubleClick(at: screenPoint) {
            return nil
        }
        guard !isOverTextInput else { return event }
        switch event.type {
        case .mouseMoved:
            pointerMoved(to: screenPoint)
        case .leftMouseDown:
            if isPickingColor {
                pointerDown(at: screenPoint)
                // Swallow so toolbar buttons don't also toggle the picker.
                return nil
            }
            pointerDown(at: screenPoint)
        case .leftMouseDragged:
            if isPickingColor { return nil }
            pointerDragged(to: screenPoint)
        case .leftMouseUp:
            if isPickingColor { return nil }
            pointerUp(at: screenPoint)
        case .rightMouseDown:
            if handleRightMouseDown(at: screenPoint) {
                return nil
            }
            return event
        case .scrollWheel:
            if phase == .selecting,
               dragSession == nil,
               !isPickingColor,
               !isOCRPresented,
               !isRestoringSnapshot {
                handleSelectingScrollWheel(event, at: screenPoint)
                return nil
            }
            return event
        default:
            break
        }
        return event
    }

    private func handleRightMouseDown(at screenPoint: NSPoint) -> Bool {
        if isPickingColor {
            stopColorPicker(copy: false)
            return true
        }
        guard textDraft == nil, !isOCRPresented, !showRecordPopover else {
            return false
        }
        if isPointerOverAnnotationChrome(x: Double(screenPoint.x), y: Double(screenPoint.y)) {
            return false
        }
        switch phase {
        case .selecting:
            cancel()
            return true
        case .annotating:
            guard !isEditingPin,
                  annotations.isEmpty,
                  draftAnnotation == nil,
                  dragSession == nil else {
                return false
            }
            cancel()
            return true
        case .idle, .exporting, .scrollingCapture:
            return false
        }
    }

    private func removeMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func tearDownSession(preservePendingDirectWindowTask: Bool = false, caller: String = #function) {
        logSessionEnd(caller: caller)
        captureSessionID = UUID()
        modalOverlaySuspensionDepth = 0
        let savePanel = activeSavePanel
        activeSavePanel = nil
        savePanel?.cancel(nil)
        imageRenderTask?.cancel()
        imageRenderTask = nil
        savePrerenderTask?.cancel()
        savePrerenderTask = nil
        invalidateOCRCache()
        removeMonitors()
        dismissRecordPopover()
        dismissFramingPopover()
        autoBackdropTask?.cancel()
        autoBackdropTask = nil
        liveAutoBackdropStops = nil
        framingSavedFeedbackTask?.cancel()
        framingSavedFeedbackTask = nil
        framingDefaultSavedFeedback = false
        agentDockTask?.cancel()
        agentDockTask = nil
        isAgentDockPresented = false
        agentSession.reset()
        agentUndoBaseSnapshot = nil
        recordFramePanel?.orderOut(nil)
        recordFramePanel?.close()
        recordFramePanel = nil
        recordHUDPanel?.orderOut(nil)
        recordHUDPanel?.close()
        recordHUDPanel = nil
        recordHUDHostingView = nil
        scrollingSession?.cancel()
        scrollingSession = nil
        clearPreScrollSnapshot()
        isLongImageSession = false
        scrollStripCount = 0
        scrollEstimatedHeight = 0
        scrollStatusHint = nil
        scrollComposePreviewImage = nil
        hideScrollPreviewPanel()
        closeAllOverlayWindows()
        if let abandonedPinID = editingPinID {
            ScreenshotPinBoard.shared.setPinHiddenForEdit(abandonedPinID, hidden: false)
        }
        editingPinID = nil
        isEditingPin = false
        editingBaseCGImage = nil
        editingBasePreviewImage = nil
        annotationToolbarFrame = .zero
        annotationToolbarDragHandleFrame = .zero
        agentQuickBubbleFrame = .zero
        agentDockFrame = .zero
        agentWorkingBadgeFrame = .zero
        toolbarManualCenter = nil
        agentDockManualOrigin = nil
        isDraggingToolbar = false
        pendingPostSelectionAction = .none
        activeQuickPreset = nil
        highlighterRawPoints = []
        snapshotRestoreID = UUID()
        isRestoringSnapshot = false
        screenImage = nil
        screenPreviewImage = nil
        displaySnapshots = []
        baselineDisplaySnapshots = []
        resetOccludedWindowSessionState(cancelInFlightTasks: !preservePendingDirectWindowTask)
        baselineScreenImage = nil
        baselineScreenFrame = .zero
        baselineDisplayUUID = nil
        currentDisplayUUID = nil
        mosaicPreviewImage = nil
        windowCandidates = []
        windows = []
        spatialIndex.reset()
        axSessionContext = .empty
        selection = nil
        draftSelection = nil
        draftAnnotation = nil
        textDraft = nil
        hoverWindow = nil
        ScreenshotUIElementDetector.restoreAwakenedProcesses()
        resetUIElementRecognition()
        if hoverTarget != .none {
            hoverTarget = .none
        }
        annotationInteractionState.isToolbarDimmedForInteraction = false
        isDraggingMove = false
        annotations = []
        undoStack = []
        redoStack = []
        isPickingColor = false
        pickedPreview = nil
        pickLoupePixels = []
        regionHistoryIndex = -1
        activeRegionEntryID = nil
        phase = .idle
        dragSession = nil
        activeCursorKind = nil
        NSCursor.arrow.set()
        ProcessMemory.scheduleFreedMemoryRelief()
    }

    /// 记录截图会话由哪条路径结束（右键取消、复制、直接保存……）及当时的内存占用，
    /// 用于排查会话结束后进程退出的问题。没有会话时（重复拆除）不记。
    private func logSessionEnd(caller: String) {
        guard phase != .idle || !overlayPanels.isEmpty || panel != nil else { return }
        let durationMs = sessionBeganAt.map { Int((CFAbsoluteTimeGetCurrent() - $0) * 1000) }
        sessionBeganAt = nil
        var message = "session end via=\(caller) phase=\(phase) annotations=\(annotations.count)"
        message += " pin=\(isEditingPin) longImage=\(isLongImageSession)"
        message += " durationMs=\(durationMs.map(String.init) ?? "?")"
        message += " footprintMB=\(ProcessMemory.footprintMB().map(String.init) ?? "?")"
        DiagnosticLogger.info(.screenshot, message)
    }

    private func formattedTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

// MARK: - Recording chrome (separate windows; border/countdown are click-through)

struct RecordRegionFrameView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(
                PanelDesign.accent,
                lineWidth: 2.5
            )
            .background(Color.clear)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RecordCountdownView: View {
    let value: Int

    var body: some View {
        Text("\(value)")
            .font(.system(size: 72, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 8, x: 0, y: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.clear)
    }
}

struct RecordSessionHUDView: View {
    @ObservedObject var controller: ScreenRecordController
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        let isUnlimited = controller.recordTotalDuration <= 0
        let total = max(controller.recordTotalDuration, 0.1)
        let elapsed: TimeInterval = isUnlimited
            ? max(controller.recordElapsed, 0)
            : min(max(controller.recordElapsed, 0), total)
        let progress: CGFloat = {
            switch controller.phase {
            case .exporting:
                return 1
            case .recording:
                return isUnlimited ? 0 : CGFloat(min(max(elapsed / total, 0), 1))
            default:
                return 0
            }
        }()
        let label: String = {
            switch controller.phase {
            case .countdown:
                if let n = controller.recordCountdownValue {
                    return L("准备中 · \(n)", "Starting · \(n)")
                }
                return L("准备中…", "Starting…")
            case .exporting:
                // Export steps (auto zoom render, saving) report their progress here.
                if let message = controller.statusMessage, !message.isEmpty {
                    return message
                }
                return L("导出中…", "Exporting…")
            case .recording:
                if isUnlimited {
                    return ScreenRecordSettings.formatElapsedClock(elapsed)
                }
                let current = ScreenRecordSettings.formatClock(elapsed)
                let limit = ScreenRecordSettings.formatClock(total)
                return "\(current) / \(limit)"
            default:
                return L("录屏", "Record")
            }
        }()

        HStack(spacing: 10) {
            if controller.phase == .recording && isUnlimited {
                Circle()
                    .fill(PanelDesign.danger)
                    .frame(width: 10, height: 10)
                    .frame(width: 16, height: 16)
                    .accessibilityLabel(L("录制中", "Recording"))
            } else if controller.phase == .recording || controller.phase == .exporting {
                RecordProgressRing(progress: progress, tint: PanelDesign.danger)
            } else {
                Circle()
                    .fill(controller.phase == .countdown ? PanelDesign.warning : PanelDesign.danger)
                    .frame(width: 16, height: 16)
                    .opacity(controller.phase == .countdown ? 1 : 0.4)
            }
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(ScreenshotToolbarChrome.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if controller.phase == .recording {
                Button(L("停止", "Stop")) {
                    controller.stopRecordingEarly()
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PanelDesign.accentForeground)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(PanelDesign.accent))
                .buttonStyle(.plain)
                .help(L("提前结束并导出（空格）", "Stop and export early (Space)"))
            }
            Button {
                controller.cancelRecording()
            } label: {
                Image(appSymbol: "xmark", pointSize: 10)
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .help(L("取消（Esc）", "Cancel (Esc)"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            ZStack {
                RecordHUDWindowDragView()
                ScreenshotChromeBackground(shape: Capsule())
                    .allowsHitTesting(false)
            }
            .clipShape(Capsule())
        )
        .overlay(Capsule().strokeBorder(ScreenshotToolbarChrome.panelStroke, lineWidth: 1))
        .colorScheme(PanelTheme.preferredColorScheme)
        .tint(PanelDesign.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .background(KeyboardHandlingView(onKeyDown: controller.handleKey))
    }
}

private struct RecordProgressRing: View {
    var progress: CGFloat
    var tint: Color
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        ZStack {
            Circle()
                .stroke(ScreenshotToolbarChrome.trackIdle, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(L("录制进度", "Recording progress"))
        .accessibilityValue("\(Int((min(max(progress, 0), 1) * 100).rounded()))%")
    }
}

struct ScrollingCaptureHUDView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        let isExporting = controller.phase == .exporting
        let heightPt = max(controller.scrollEstimatedHeight, 0)
        let label: String = {
            if isExporting {
                return L("正在拼接…", "Stitching…")
            }
            if controller.scrollStripCount <= 1 {
                return L("长截图 · 滚动内容", "Scroll Capture · Scroll")
            }
            return L("已捕获 \(controller.scrollStripCount) 段 · 约 \(heightPt)px", "\(controller.scrollStripCount) strips · ~\(heightPt)px")
        }()

        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Image(appSymbol: "arrow.up.and.down", pointSize: 12)
                    .foregroundStyle(PanelDesign.accent)
                Text(label)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ScreenshotToolbarChrome.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if !isExporting {
                    Button(L("完成", "Done")) {
                        controller.finishScrollingCapture()
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelDesign.accentForeground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(PanelDesign.accent))
                    .buttonStyle(.plain)
                    .help(L("完成拼接（回车）", "Finish stitching (Return)"))
                }
                Button {
                    controller.cancelScrollingCapture()
                } label: {
                    Image(appSymbol: "xmark", pointSize: 10)
                        .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .help(L("取消（Esc）", "Cancel (Esc)"))
            }
            if let hint = controller.scrollStatusHint, !isExporting {
                Text(hint)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            ScreenshotChromeBackground(shape: Capsule())
        )
        .overlay(Capsule().strokeBorder(ScreenshotToolbarChrome.panelStroke, lineWidth: 1))
        .colorScheme(PanelTheme.preferredColorScheme)
        .tint(PanelDesign.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .background(KeyboardHandlingView(onKeyDown: controller.handleKey))
    }
}

/// Side panel: complete stitched thumbnail that grows and follows the newest bottom edge.
struct ScrollingCapturePreviewView: View {
    @ObservedObject var controller: ScreenshotCaptureController
    @ObservedObject private var themeController = PanelThemeController.shared
    private static let bottomAnchor = "scrolling-capture-preview-bottom"

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: 8) {
            Text(L("拼接预览", "Stitch Preview"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)

            Group {
                if let compose = controller.scrollComposePreviewImage {
                    GeometryReader { geometry in
                        ScrollViewReader { proxy in
                            ScrollView(.vertical, showsIndicators: false) {
                                VStack(spacing: 0) {
                                    Image(nsImage: compose)
                                        .resizable()
                                        .interpolation(.medium)
                                        .frame(
                                            width: geometry.size.width,
                                            height: previewHeight(
                                                image: compose,
                                                width: geometry.size.width
                                            )
                                        )

                                    Color.clear
                                        .frame(height: 1)
                                        .id(Self.bottomAnchor)
                                }
                            }
                            .onAppear {
                                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                            }
                            .onChange(of: controller.scrollStripCount) {
                                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ScreenshotToolbarChrome.isLight ? PanelDesign.bgHighlight : Color.black.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ScreenshotToolbarChrome.chipFill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(
                            Text(L("向下滚动以延伸", "Scroll down to extend"))
                                .font(.system(size: 10))
                                .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                                .multilineTextAlignment(.center)
                                .padding(8)
                        )
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ScreenshotChromeBackground(shape: RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ScreenshotToolbarChrome.panelStroke, lineWidth: 1)
        )
        .colorScheme(PanelTheme.preferredColorScheme)
    }

    private func previewHeight(image: NSImage, width: CGFloat) -> CGFloat {
        guard image.size.width > 0 else { return 1 }
        return max(1, width * image.size.height / image.size.width)
    }
}

struct RecordHUDDragHandle: View {
    @ObservedObject private var themeController = PanelThemeController.shared

    var body: some View {
        let _ = themeController.revision
        RecordHUDWindowDragView()
            .frame(width: 18, height: 28)
            .overlay(
                Image(appSymbol: "line.3.horizontal", pointSize: 11)
                    .foregroundStyle(ScreenshotToolbarChrome.labelMuted)
                    .allowsHitTesting(false)
            )
            .help(L("拖动面板", "Drag panel"))
            .accessibilityLabel(L("拖动录屏面板", "Drag recording panel"))
    }
}

struct RecordHUDWindowDragView: NSViewRepresentable {
    func makeNSView(context: Context) -> RecordHUDWindowDragNSView {
        RecordHUDWindowDragNSView()
    }

    func updateNSView(_ nsView: RecordHUDWindowDragNSView, context: Context) {}
}

@MainActor
final class RecordHUDWindowDragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { self }

    /// Explicit window drag so moving works even when background-drag is not honoured.
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

@MainActor
final class RecordHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Overlay panel

@MainActor
final class ScreenshotOverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: true)
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        alphaValue = 1
        appearance = PanelTheme.nsAppearance
        // Avoid system window animations that read as a flash/jitter on appear.
        disableSnapshotRestoration()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 文字标注输入框需要 ⌘X/C/V/A；截图面板与抽屉面板共用同一套编辑快捷键分发。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            return true
        }
        return performStandardEditKeyEquivalent(event)
    }

    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0 }

    func setContent<Content: View>(_ content: Content) {
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        contentView = hosting
    }

    func show() {
        // Instant present — no fade.
        alphaValue = 1
        orderFrontRegardless()
        makeKey()
    }
}

#if PASTEPLUS_DEBUG_TOOLS
// MARK: - Self-Debug & Real L2 Self-Capture Demo Session

extension ScreenshotCaptureController {
    func debugWindowSnapshots() -> [(key: String, windowNumber: Int, level: Int, frame: NSRect)] {
        var list: [(key: String, windowNumber: Int, level: Int, frame: NSRect)] = []
        for (idx, p) in allOverlayPanels.enumerated() where p.isVisible {
            let suffix = idx == 0 ? "" : "-\(idx + 1)"
            list.append(("screenshot-overlay\(suffix)", p.windowNumber, p.level.rawValue, p.frame))
        }
        if let p = recordSettingsPanel, p.isVisible {
            list.append(("record-settings", p.windowNumber, p.level.rawValue, p.frame))
        }
        if let p = recordHUDPanel, p.isVisible {
            list.append(("record-hud", p.windowNumber, p.level.rawValue, p.frame))
        }
        if let p = scrollPreviewPanel, p.isVisible {
            list.append(("scroll-preview", p.windowNumber, p.level.rawValue, p.frame))
        }
        return list
    }

    /// Launches the REAL `ScreenshotOverlayPanel` + `ScreenshotOverlayView` on `screen`
    /// over a clean deterministic Retina canvas so L2 `SCScreenshotManager` captures genuine
    /// PastePlus screenshot/annotation/record/OCR/long-capture UI without leaking user desktop windows.
    func startDemoSession(on screen: NSScreen, mode: String) async -> Bool {
        cancel()

        let scale = screen.backingScaleFactor
        let pixelW = Int((screen.frame.width * scale).rounded())
        let pixelH = Int((screen.frame.height * scale).rounded())
        guard let cgImage = Self.makeDemoCanvasCGImage(
            pixelWidth: pixelW,
            pixelHeight: pixelH,
            scale: scale,
            mode: mode
        ) else {
            return false
        }

        screenImage = cgImage
        baselineScreenImage = cgImage
        mosaicPreviewImage = nil
        captureSessionID = UUID()
        demoCaptureSessionID = captureSessionID
        screenFrame = screen.frame
        baselineScreenFrame = screen.frame
        baselineDisplayUUID = displayUUID(for: screen)
        currentDisplayUUID = baselineDisplayUUID
        toolSizeDisplayKey = Self.toolSizeDisplayKey(for: screen)
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let did = (screen.deviceDescription[key] as? CGDirectDisplayID) ?? CGMainDisplayID()
        let preview = nsImage(from: cgImage, screenFrame: screen.frame)
        screenPreviewImage = preview
        displaySnapshots = [
            ScreenshotDisplaySnapshot(
                displayID: did,
                displayUUID: baselineDisplayUUID,
                frame: screen.frame,
                backingScaleFactor: max(1, scale),
                cgImage: cgImage,
                previewImage: preview,
                mosaicPreviewImage: nil
            )
        ]
        windowCandidates = []
        windows = []
        spatialIndex.reset()
        axSessionContext = .empty
        applySessionStyle(appState?.settings.screenshotStyle ?? .default)

        // Centered selection matching the demo document card drawn on the canvas.
        let selW = min(920.0, screen.frame.width - 260.0)
        let selH = min(540.0, screen.frame.height - 220.0)
        let selX = Double(screen.frame.minX) + (Double(screen.frame.width) - selW) / 2.0
        let selY = Double(screen.frame.minY) + (Double(screen.frame.height) - selH) / 2.0 + 26.0
        let demoSelection: ScreenshotRect
        if mode == "recordPopover" {
            let rw = min(740.0, screen.frame.width - 420.0)
            let rh = min(480.0, screen.frame.height - 240.0)
            demoSelection = ScreenshotRect(
                x: Double(screen.frame.minX) + 90.0,
                y: Double(screen.frame.minY) + (Double(screen.frame.height) - rh) / 2.0 + 20.0,
                width: rw,
                height: rh
            )
        } else if mode.hasPrefix("ocr") {
            let ow = min(660.0, screen.frame.width - 440.0)
            let oh = min(440.0, screen.frame.height - 240.0)
            demoSelection = ScreenshotRect(
                x: Double(screen.frame.minX) + 96.0,
                y: Double(screen.frame.minY) + (Double(screen.frame.height) - oh) / 2.0 + 24.0,
                width: ow,
                height: oh
            )
        } else if mode == "longCapture" {
            let lw = min(760.0, screen.frame.width - 360.0)
            let lh = min(580.0, screen.frame.height - 200.0)
            demoSelection = ScreenshotRect(
                x: Double(screen.frame.minX) + 110.0,
                y: Double(screen.frame.minY) + (Double(screen.frame.height) - lh) / 2.0 + 24.0,
                width: lw,
                height: lh
            )
        } else {
            demoSelection = ScreenshotRect(x: selX, y: selY, width: selW, height: selH)
        }

        selection = demoSelection
        phase = .annotating
        annotations = []
        selectedAnnotationID = nil
        isPickingColor = false
        pickedPreview = nil
        pickLoupePixels = []
        isOCRPresented = false
        ocrState = .idle
        ocrResult = nil
        translationState = .idle
        translationResult = nil

        let overlay = ScreenshotOverlayPanel(screen: screen)
        self.panel = overlay
        self.overlayPanels = [overlay]
        overlay.setContent(
            ScreenshotOverlayView(
                controller: self,
                displayID: did,
                displayFrame: screen.frame,
                previewImage: screenPreviewImage ?? nsImage(from: cgImage, screenFrame: screen.frame)
            )
        )
        overlay.show()

        switch mode {
        case "annotate":
            liveCornerRadius = 14
            liveShadowEnabled = true
            liveContentPadding = 20
            annotationTool = .arrow
            arrowCurved = true
            numberedTextEnabled = true
            annotations = [
                ScreenshotAnnotation(
                    kind: .rectangle,
                    startX: 0.06, startY: 0.21, endX: 0.35, endY: 0.44,
                    lineWidthNormalized: 0.009,
                    color: ScreenshotAnnotationColor.presets[0],
                    sequenceNumber: 1,
                    cornerRadiusNormalized: 0.025
                ),
                ScreenshotAnnotation(
                    kind: .arrow,
                    startX: 0.37, startY: 0.32, endX: 0.54, endY: 0.45,
                    lineWidthNormalized: 0.011,
                    color: ScreenshotAnnotationColor.presets[1],
                    sequenceNumber: 2,
                    curvature: -0.22
                ),
                ScreenshotAnnotation(
                    kind: .text,
                    startX: 0.56, startY: 0.43, endX: 0.56, endY: 0.43,
                    lineWidthNormalized: 0.042,
                    text: L("弧度箭头与共享序号", "Curved arrow & step numbering"),
                    color: ScreenshotAnnotationColor.presets[0],
                    sequenceNumber: 3
                ),
                ScreenshotAnnotation(
                    kind: .line,
                    startX: 0.08, startY: 0.72, endX: 0.44, endY: 0.72,
                    lineWidthNormalized: 0.009,
                    color: ScreenshotAnnotationColor.presets[1],
                    lineStyle: .dashed
                ),
                ScreenshotAnnotation(
                    kind: .line,
                    startX: 0.53, startY: 0.78, endX: 0.87, endY: 0.78,
                    lineWidthNormalized: 0.009,
                    color: ScreenshotAnnotationColor.presets[3],
                    lineStyle: .wavy
                )
            ]

        case "recordPopover":
            openRecordPopover()

        case "ocr":
            toggleOCR()
            // Wait up to 2.5s for real Apple VisionKit OCR to finish on the English demo card.
            for _ in 0..<25 {
                if ocrState == .ready || ocrState == .empty { break }
                if case .failed = ocrState { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if ocrResult != nil {
                let reqID = UUID()
                let language = AppLocalization.current
                let isEnglish = language == .en
                let enText = "PastePlus for macOS\nInstant clipboard history, pixel-accurate annotation, and smart screen recording built natively with SwiftUI.\nZero cloud sync required — all history stays locally on your Mac."
                let zhHansText = "PastePlus macOS 版\n使用 SwiftUI 原生打造的即时剪贴板历史、像素级截图标注与智能区域录屏工具。\n无需云端同步——所有历史记录均安全保存在你的 Mac 本地。"
                let zhText = language == .zhHant ? TraditionalChineseConverter.convert(zhHansText) : zhHansText
                let pair = ScreenshotTranslationPair.defaultForCurrentLanguage
                translationResult = ScreenshotTranslationResult(
                    requestID: reqID,
                    sourceText: isEnglish ? zhHansText : enText,
                    translatedText: isEnglish ? enText : zhText,
                    scope: .fullTranscript,
                    pair: pair,
                    segments: []
                )
                translationState = .ready(.fullTranscript)
            }

        case "ocrTranslateLive":
            // 走真实的全文翻译流程（逐行识别 → 翻译服务），用来自截图核对识别阶段和用时显示。
            toggleOCR()
            for _ in 0..<25 {
                if ocrState == .ready || ocrState == .empty { break }
                if case .failed = ocrState { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if ocrResult != nil {
                requestFullTranslation()
            }

        case "agentLive":
            // 走真实的 AI 助手流程（识别截图文字 → 调用当前引擎），用来自截图核对识别阶段和用时显示。
            if let appState {
                isAgentDockPresented = true
                agentSession.submit(
                    typedText: "只回复 OK 两个字母，不要添加任何标注。",
                    controller: self,
                    appState: appState
                )
            }

        case "colorPicker":
            isPickingColor = true
            let samplePoint = CGPoint(
                x: demoSelection.x + demoSelection.width * 0.24,
                y: demoSelection.y + demoSelection.height * 0.22
            )
            pickPointerLocation = samplePoint
            let sampled = PickedColor(r: 99, g: 102, b: 241)
            pickedPreview = sampled
            pickedFormat = .hex
            let count = pickLoupeSide * pickLoupeSide
            pickLoupePixels = Array(repeating: sampled, count: count)

        case "longCapture":
            phase = .scrollingCapture
            scrollStripCount = 5
            scrollEstimatedHeight = 3240
            scrollStatusHint = L("向下缓慢滚动内容，完成后按回车或点「完成」", "Scroll down slowly; press Enter or click Done when finished")
            scrollComposePreviewImage = Self.makeDemoLongStitchedPreview()
            showScrollingHUDPanel()
            showScrollPreviewPanel(selection: demoSelection)
            let aboveOverlay = NSWindow.Level(rawValue: overlay.level.rawValue + 2)
            recordHUDPanel?.level = aboveOverlay
            recordHUDPanel?.orderFrontRegardless()
            scrollPreviewPanel?.level = aboveOverlay
            scrollPreviewPanel?.orderFrontRegardless()

        default:
            break
        }

        return true
    }

    private static func makeDemoCanvasCGImage(
        pixelWidth: Int,
        pixelHeight: Int,
        scale: CGFloat,
        mode: String
    ) -> CGImage? {
        let ptW = CGFloat(pixelWidth) / max(1, scale)
        let ptH = CGFloat(pixelHeight) / max(1, scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: ptW, height: ptH)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = ctx

        // Soft desktop wallpaper backdrop (no fake macOS menu bar).
        let bg = NSGradient(colors: [
            NSColor(red: 0.89, green: 0.93, blue: 0.99, alpha: 1),
            NSColor(red: 0.95, green: 0.93, blue: 0.98, alpha: 1),
            NSColor(red: 0.97, green: 0.95, blue: 0.95, alpha: 1)
        ])
        bg?.draw(in: NSRect(x: 0, y: 0, width: ptW, height: ptH), angle: -25)

        // Centered clean document card inside the selection area.
        let cardW: CGFloat = mode.hasPrefix("ocr") ? min(640, ptW - 460) : (mode == "recordPopover" ? min(720, ptW - 440) : min(900, ptW - 280))
        let cardH: CGFloat = mode.hasPrefix("ocr") ? min(420, ptH - 260) : (mode == "longCapture" ? min(560, ptH - 220) : min(520, ptH - 240))
        let cardX: CGFloat = (mode.hasPrefix("ocr") || mode == "recordPopover" || mode == "longCapture") ? 104 : (ptW - cardW) / 2
        let cardY: CGFloat = (ptH - cardH) / 2 + 24
        let cardRect = NSRect(x: cardX, y: cardY, width: cardW, height: cardH)

        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 16, yRadius: 16)
        NSColor.white.setFill()
        cardPath.fill()
        NSColor(white: 0.88, alpha: 1).setStroke()
        cardPath.lineWidth = 1
        cardPath.stroke()

        let isEnglish = AppLocalization.isEnglish
        if mode.hasPrefix("ocr") {
            let banner = NSRect(x: cardRect.minX + 36, y: cardRect.maxY - 104, width: cardRect.width - 72, height: 64)
            NSColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 1).setFill()
            NSBezierPath(roundedRect: banner, xRadius: 12, yRadius: 12).fill()
            let bannerTitle = isEnglish ? "PastePlus macOS 版" : "PastePlus for macOS"
            (bannerTitle as NSString).draw(
                at: NSPoint(x: banner.minX + 24, y: banner.minY + 18),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 24, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
            )
            let body = isEnglish
                ? "使用 SwiftUI 原生打造的即时剪贴板历史、像素级截图标注与智能区域录屏工具。\n\n无需云端同步——所有历史记录均安全保存在你的 Mac 本地。"
                : "Instant clipboard history, pixel-accurate annotation, and smart screen recording built natively with SwiftUI.\n\nZero cloud sync required — all history stays locally on your Mac."
            (body as NSString).draw(
                in: NSRect(x: cardRect.minX + 36, y: cardRect.minY + 110, width: cardRect.width - 72, height: 180),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 18, weight: .medium),
                    .foregroundColor: NSColor(white: 0.16, alpha: 1)
                ]
            )
            // Color swatch pills for eyedropper demonstration.
            let pill1 = NSRect(x: cardRect.minX + 36, y: cardRect.minY + 42, width: 156, height: 42)
            NSColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 1).setFill()
            NSBezierPath(roundedRect: pill1, xRadius: 10, yRadius: 10).fill()
            ("#6366F1" as NSString).draw(at: NSPoint(x: pill1.minX + 34, y: pill1.minY + 11), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])

            let pill2 = NSRect(x: pill1.maxX + 18, y: cardRect.minY + 42, width: 156, height: 42)
            NSColor(red: 0.06, green: 0.72, blue: 0.51, alpha: 1).setFill()
            NSBezierPath(roundedRect: pill2, xRadius: 10, yRadius: 10).fill()
            ("#10B981" as NSString).draw(at: NSPoint(x: pill2.minX + 34, y: pill2.minY + 11), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
        } else {
            // Clean product dashboard / release note card for annotate, recordPopover, and longCapture.
            let heading = L("产品发布看板 · PastePlus", "Release Dashboard · PastePlus")
            (heading as NSString).draw(
                at: NSPoint(x: cardRect.minX + 36, y: cardRect.maxY - 64),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .bold),
                    .foregroundColor: NSColor(white: 0.12, alpha: 1)
                ]
            )
            let kpis = [
                (L("剪贴板类型", "Record Types"), L("文本 / 图 / 文件", "Text / Img / File")),
                (L("本地主题", "Built-in Themes"), L("6 套可选", "6 Themes")),
                (L("数据存储", "Storage"), L("100% 本地", "100% Local"))
            ]
            let boxW = (cardRect.width - 72 - 32) / 3
            for (i, kpi) in kpis.enumerated() {
                let bx = cardRect.minX + 36 + CGFloat(i) * (boxW + 16)
                let box = NSRect(x: bx, y: cardRect.maxY - 178, width: boxW, height: 92)
                NSColor(white: 0.97, alpha: 1).setFill()
                NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
                (kpi.0 as NSString).draw(at: NSPoint(x: box.minX + 16, y: box.maxY - 30), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor(white: 0.46, alpha: 1)])
                (kpi.1 as NSString).draw(at: NSPoint(x: box.minX + 16, y: box.minY + 18), withAttributes: [.font: NSFont.systemFont(ofSize: 19, weight: .bold), .foregroundColor: NSColor(red: 0.39, green: 0.40, blue: 0.95, alpha: 1)])
            }
            // Bar chart on bottom-left.
            let bars: [CGFloat] = [70, 110, 92, 136, 154, 120, 170]
            for (i, h) in bars.enumerated() {
                let bx = cardRect.minX + 44 + CGFloat(i) * 44
                let r = NSRect(x: bx, y: cardRect.minY + 46, width: 30, height: h)
                NSColor(red: 0.45, green: 0.47, blue: 0.95, alpha: 0.85).setFill()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            }
            // Checklist on bottom-right.
            let items = [
                L("核对截图圆角与外边距阴影效果", "Check rounded corners, padding & shadow"),
                L("验证弧度箭头与共享序号顺延", "Verify curved arrows & step numbering"),
                L("检查虚线与波浪线在 Retina 屏清晰度", "Inspect dashed & wavy strokes on Retina"),
                L("确认所有导出与历史均保留在本地", "Confirm all exports & history stay local")
            ]
            for (i, item) in items.enumerated() {
                let iy = cardRect.minY + 188 - CGFloat(i) * 40
                ("• \(item)" as NSString).draw(
                    at: NSPoint(x: cardRect.midX + 16, y: iy),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: NSColor(white: 0.25, alpha: 1)]
                )
            }
        }

        return rep.cgImage
    }

    private static func makeDemoLongStitchedPreview() -> NSImage {
        let size = NSSize(width: 320, height: 960)
        let img = NSImage(size: size)
        img.lockFocus()
        defer { img.unlockFocus() }
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let sections = [
            L("01 安装与授权", "01 Setup & Permissions"),
            L("02 剪贴板历史", "02 Clipboard History"),
            L("03 收藏夹与收集", "03 Folders & Collecting"),
            L("04 截图与标注", "04 Annotate & Styles"),
            L("05 长截图拼接", "05 Long Capture Stitch")
        ]
        for (i, title) in sections.enumerated() {
            let y = size.height - CGFloat(i + 1) * 182
            let card = NSRect(x: 16, y: y + 12, width: size.width - 32, height: 158)
            NSColor(white: 0.96, alpha: 1).setFill()
            NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10).fill()
            (title as NSString).draw(
                at: NSPoint(x: 28, y: card.maxY - 34),
                withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor(white: 0.15, alpha: 1)]
            )
            for row in 0..<3 {
                let line = NSRect(x: 28, y: card.maxY - CGFloat(66 + row * 24), width: card.width - 36 - CGFloat(row * 24), height: 10)
                NSColor(white: 0.86, alpha: 1).setFill()
                NSBezierPath(roundedRect: line, xRadius: 4, yRadius: 4).fill()
            }
        }
        return img
    }
}
#endif
