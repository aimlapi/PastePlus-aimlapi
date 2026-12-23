import AppKit
import PastePlusCore
import SwiftUI
import VisionKit

struct ScreenshotOCRResult {
    /// 在画面上直接选字用，要整张识别才有；分块识别的图先出文字，由截图面板随后补上，系统不收整张时就没有。
    var analysis: ImageAnalysis?
    let transcript: String
    /// 分块识别时已经拼好的逐行文字和位置。
    let lines: [StructuredOCRBlock]?
}

enum ScreenshotOCRState: Equatable {
    case idle
    case recognizing
    case ready
    case empty
    case failed(String)
}

enum ScreenshotOCRError: LocalizedError {
    case unsupported

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return L("此 Mac 不支持系统文字识别。", "Live Text recognition is not supported on this Mac.")
        }
    }
}

@MainActor
enum ScreenshotOCRService {
    static var isSupported: Bool {
        ImageAnalyzer.isSupported
    }

    static var defaultPreferredLocales: [String] {
        var values = AppLocalization.current == .zhHant
            ? ["en-US", "zh-Hant", "zh-Hans"]
            : ["en-US", "zh-Hans", "zh-Hant"]
        values.append(contentsOf: Locale.preferredLanguages)
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    static func recognize(_ image: CGImage, preferredLocales: [String]) async throws -> ScreenshotOCRResult {
        var pending = LiveTextLineLayout.tiles(width: image.width, height: image.height)
        if pending.count == 1 {
            let result = whole(try await analyze(image, preferredLocales: preferredLocales))
            guard result.transcript.isEmpty, let halves = LiveTextLineLayout.halves(of: pending[0]) else { return result }
            pending = halves
        }

        var tiles: [(frame: CGRect, lines: [LiveTextLine])] = []
        while let frame = pending.first {
            pending.removeFirst()
            try Task.checkCancellation()
            guard let tile = image.cropping(to: frame) else { continue }
            let analysis = try await analyze(tile, preferredLocales: preferredLocales)
            guard let blocks = blocks(in: analysis) else {
                // 取不到位置就没法拼，退回整张识别。
                return whole(try await analyze(image, preferredLocales: preferredLocales))
            }
            if blocks.isEmpty, let halves = LiveTextLineLayout.halves(of: frame) {
                pending = halves + pending
            } else {
                tiles.append((frame, LiveTextLineLayout.lines(blocks, in: analysis.transcript)))
            }
        }
        let lines = LiveTextLineLayout.merge(tiles, canvas: CGSize(width: image.width, height: image.height))
        return ScreenshotOCRResult(
            analysis: nil,
            transcript: LiveTextLineLayout.transcript(of: lines),
            lines: lines.map(\.block)
        )
    }

    private static func whole(_ analysis: ImageAnalysis) -> ScreenshotOCRResult {
        ScreenshotOCRResult(
            analysis: analysis,
            transcript: analysis.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
            lines: nil
        )
    }

    /// 整张识别。高图可能漏字、什么都认不出，边长到 8192 还会报错；要文字请用 `recognize`。
    static func analyze(_ image: CGImage, preferredLocales: [String]) async throws -> ImageAnalysis {
        guard ImageAnalyzer.isSupported else {
            throw ScreenshotOCRError.unsupported
        }

        var configuration = ImageAnalyzer.Configuration([.text])
        let supported = Set(ImageAnalyzer.supportedTextRecognitionLanguages)
        configuration.locales = preferredLocales.filter { supported.contains($0) }
        return try await ImageAnalyzer().analyze(image, orientation: .up, configuration: configuration)
    }

    /// 识别一张图，返回逐行文字和位置（左上角原点，0...1）。
    ///
    /// 实时文本用的是系统进程里现成的模型，几百毫秒内完成。只有它用不了时（此 Mac 不支持、取不到位置）
    /// 才改用 `OCRTextBoxService`，那条路要先编译模型，可能要等几十秒。
    static func recognizeLines(in image: CGImage) async -> [StructuredOCRBlock] {
        if let result = try? await recognize(image, preferredLocales: defaultPreferredLocales),
           let lines = lines(in: result) {
            return lines
        }
        return await recognizeLinesWithVision(in: image)
    }

    private static func recognizeLinesWithVision(in image: CGImage) async -> [StructuredOCRBlock] {
        guard !Task.isCancelled else { return [] }
        DiagnosticLogger.warn(.screenshot, "live text lines unavailable size=\(image.width)x\(image.height); using Vision helper")
        return await Task.detached(priority: .userInitiated) {
            OCRTextBoxService.recognize(in: image).map { box in
                StructuredOCRBlock(text: box.text, x: box.x, y: box.y, width: box.width, height: box.height)
            }
        }.value
    }

    /// 从已有的识别结果里取逐行文字和位置，不重新识别；取不到位置时返回 nil。
    static func lines(in result: ScreenshotOCRResult) -> [StructuredOCRBlock]? {
        result.lines ?? result.analysis.flatMap { blocks(in: $0) }
    }

    /// `ImageAnalysis` 只公开纯文字，位置要向 `ImageAnalysisOverlayView` 的无障碍文字接口要。
    private static func blocks(in analysis: ImageAnalysis) -> [StructuredOCRBlock]? {
        guard !analysis.transcript.allSatisfy(\.isWhitespace) else { return [] }
        let (window, view) = lineReader
        view.analysis = analysis
        defer { view.analysis = nil }
        // 不先布局的话，取到的位置全是 0。
        view.layoutSubtreeIfNeeded()

        let elements = (view.accessibilityChildren() ?? []).compactMap { child -> LiveTextElement? in
            guard let element = child as? NSAccessibilityProtocol,
                  let text = element.accessibilityValue() as? String else { return nil }
            return LiveTextElement(
                text: text,
                rangeOfLine: { element.accessibilityRange(forLine: $0) },
                // 整块只有一行时用它自带的外框。按范围每查一次，系统都要把整张图的结果复制一遍，格子一多就要好几秒。
                frameOfRange: { range in
                    window.convertFromScreen(
                        range.length == (text as NSString).length
                            ? element.accessibilityFrame()
                            : element.accessibilityFrame(for: range)
                    )
                }
            )
        }
        guard let blocks = LiveTextLineLayout.blocks(from: elements, canvas: view.bounds.size),
              !blocks.isEmpty else { return nil }
        return blocks
    }

    /// 只用来换算坐标，不会显示出来。必须一直复用：每新建一个 `ImageAnalysisOverlayView`，系统就有约 2MB 不释放。
    private static let lineReader: (window: NSWindow, view: ImageAnalysisOverlayView) = {
        let view = ImageAnalysisOverlayView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1000))
        view.preferredInteractionTypes = [.textSelection]
        view.setSupplementaryInterfaceHidden(true, animated: false)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return (window, view)
    }()
}

struct ScreenshotLiveTextOverlay: NSViewRepresentable {
    let analysis: ImageAnalysis
    let translationAvailable: Bool
    let translationEnabled: Bool
    let onCopySelection: (String) -> Void
    let onTranslateSelection: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            translationAvailable: translationAvailable,
            translationEnabled: translationEnabled,
            onCopySelection: onCopySelection,
            onTranslateSelection: onTranslateSelection
        )
    }

    func makeNSView(context: Context) -> ImageAnalysisOverlayView {
        let view = ImageAnalysisOverlayView(context.coordinator)
        view.preferredInteractionTypes = [.textSelection]
        view.selectableItemsHighlighted = false
        view.setSupplementaryInterfaceHidden(true, animated: false)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.analysis = analysis
        return view
    }

    func updateNSView(_ nsView: ImageAnalysisOverlayView, context: Context) {
        context.coordinator.translationAvailable = translationAvailable
        context.coordinator.translationEnabled = translationEnabled
        context.coordinator.onCopySelection = onCopySelection
        context.coordinator.onTranslateSelection = onTranslateSelection
        if nsView.analysis !== analysis {
            nsView.analysis = analysis
        }
        nsView.setContentsRectNeedsUpdate()
    }

    static func dismantleNSView(_ nsView: ImageAnalysisOverlayView, coordinator: Coordinator) {
        nsView.resetSelection()
        nsView.analysis = nil
        nsView.delegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, ImageAnalysisOverlayViewDelegate {
        var translationAvailable: Bool
        var translationEnabled: Bool
        var onCopySelection: (String) -> Void
        var onTranslateSelection: (String) -> Void

        init(
            translationAvailable: Bool,
            translationEnabled: Bool,
            onCopySelection: @escaping (String) -> Void,
            onTranslateSelection: @escaping (String) -> Void
        ) {
            self.translationAvailable = translationAvailable
            self.translationEnabled = translationEnabled
            self.onCopySelection = onCopySelection
            self.onTranslateSelection = onTranslateSelection
        }

        func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
            CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        func overlayView(
            _ overlayView: ImageAnalysisOverlayView,
            shouldHandleKeyDownEvent event: NSEvent
        ) -> Bool {
            let modifiers = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .intersection([.command, .option, .control, .shift])
            guard modifiers.contains(.command),
                  !modifiers.contains(.option),
                  !modifiers.contains(.control),
                  event.charactersIgnoringModifiers?.lowercased() == "c" else {
                return true
            }

            let selectedText = overlayView.selectedText
            guard !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return true
            }
            onCopySelection(selectedText)
            return false
        }

        func overlayView(
            _ overlayView: ImageAnalysisOverlayView,
            updatedMenuFor menu: NSMenu,
            for event: NSEvent,
            at point: CGPoint
        ) -> NSMenu {
            let selectedText = overlayView.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let copyItem = NSMenuItem(
                title: L("复制所选文字", "Copy Selected Text"),
                action: #selector(copySelectedText(_:)),
                keyEquivalent: "c"
            )
            copyItem.keyEquivalentModifierMask = [.command]
            copyItem.target = self
            copyItem.representedObject = selectedText
            copyItem.isEnabled = !selectedText.isEmpty

            let title = translationAvailable
                ? L("在 PastePlus 中翻译为简体中文", "在 PastePlus 中翻譯為繁體中文", "Translate to English in PastePlus")
                : L("翻译需要 macOS 15+，或在「设置 → 截图」选择模型端点", "Requires macOS 15+ or a model endpoint in Settings → Screenshot")
            let item = NSMenuItem(
                title: title,
                action: #selector(translateSelectedText(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = selectedText
            item.isEnabled = translationAvailable && translationEnabled && !selectedText.isEmpty

            let recommendedIndex = menu.indexOfItem(
                withTag: ImageAnalysisOverlayView.MenuTag.recommendedAppItems
            )
            if recommendedIndex >= 0 {
                menu.insertItem(copyItem, at: recommendedIndex)
                menu.insertItem(item, at: recommendedIndex + 1)
            } else {
                menu.addItem(copyItem)
                menu.addItem(item)
            }
            return menu
        }

        @objc
        private func copySelectedText(_ sender: NSMenuItem) {
            guard let text = sender.representedObject as? String, !text.isEmpty else { return }
            onCopySelection(text)
        }

        @objc
        private func translateSelectedText(_ sender: NSMenuItem) {
            guard translationAvailable,
                  let text = sender.representedObject as? String,
                  !text.isEmpty else { return }
            onTranslateSelection(text)
        }
    }
}

struct ScreenshotSelectableTextView: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let textColor: Color
    let accessibilityLabel: String
    let onCopySelection: (String) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.wantsLayer = true
        scrollView.contentView.layer?.backgroundColor = NSColor.clear.cgColor

        let textView = CopyableTextView(frame: NSRect(origin: .zero, size: scrollView.contentSize))
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.minSize = NSSize(width: 0, height: scrollView.contentSize.height)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )
        // Avoid AppKit injecting a default field-style fill under dark themes.
        textView.wantsLayer = true
        textView.layer?.backgroundColor = NSColor.clear.cgColor
        scrollView.documentView = textView
        update(textView)
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        nsView.drawsBackground = false
        nsView.backgroundColor = .clear
        nsView.contentView.drawsBackground = false
        guard let textView = nsView.documentView as? CopyableTextView else { return }
        update(textView)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Void) {
        (nsView.documentView as? CopyableTextView)?.onCopySelection = nil
    }

    private func update(_ textView: CopyableTextView) {
        if textView.string != text {
            textView.string = text
        }
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = NSColor(textColor)
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.onCopySelection = onCopySelection
        textView.setAccessibilityLabel(accessibilityLabel)
    }

    @MainActor
    final class CopyableTextView: NSTextView {
        var onCopySelection: ((String) -> Void)?

        override func copy(_ sender: Any?) {
            let range = selectedRange()
            guard range.location != NSNotFound,
                  range.length > 0,
                  let stringRange = Range(range, in: string) else { return }
            onCopySelection?(String(string[stringRange]))
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .intersection([.command, .option, .control, .shift])
            if modifiers == .command,
               event.charactersIgnoringModifiers?.lowercased() == "c",
               selectedRange().length > 0 {
                copy(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}

