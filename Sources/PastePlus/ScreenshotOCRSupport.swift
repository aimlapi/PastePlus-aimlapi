import AppKit
import PastePlusCore
import SwiftUI
import VisionKit

struct ScreenshotOCRResult {
    let analysis: ImageAnalysis
    let transcript: String
    let blocks: [StructuredOCRBlock]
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
        guard ImageAnalyzer.isSupported else {
            throw ScreenshotOCRError.unsupported
        }

        var configuration = ImageAnalyzer.Configuration([.text])
        let supported = Set(ImageAnalyzer.supportedTextRecognitionLanguages)
        configuration.locales = preferredLocales.filter { supported.contains($0) }

        let analysis = try await ImageAnalyzer().analyze(
            image,
            orientation: .up,
            configuration: configuration
        )
        struct SendableCGImage: @unchecked Sendable { let image: CGImage }
        let stored = SendableCGImage(image: image)
        let blocks: [StructuredOCRBlock] = await Task.detached(priority: .userInitiated) {
            return AgentRuntimeHost.recognizeTextBoxes(in: stored.image).map { entry in
                StructuredOCRBlock(
                    text: entry.text,
                    x: Double(entry.box.minX),
                    y: Double(entry.box.minY),
                    width: Double(entry.box.width),
                    height: Double(entry.box.height)
                )
            }
        }.value
        return ScreenshotOCRResult(
            analysis: analysis,
            transcript: analysis.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
            blocks: blocks
        )
    }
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

