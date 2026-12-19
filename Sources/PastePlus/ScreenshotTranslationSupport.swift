import Foundation
import PastePlusCore
import SwiftUI

#if canImport(Translation)
@preconcurrency import Translation
#endif

struct ScreenshotTranslationLanguage: Hashable, Sendable {
    let identifier: String

    static let english = ScreenshotTranslationLanguage(identifier: "en")
    static let simplifiedChinese = ScreenshotTranslationLanguage(identifier: "zh-Hans")
    static let traditionalChinese = ScreenshotTranslationLanguage(identifier: "zh-Hant")
}

struct ScreenshotTranslationPair: Equatable, Sendable {
    let source: ScreenshotTranslationLanguage
    let target: ScreenshotTranslationLanguage

    static let englishToSimplifiedChinese = ScreenshotTranslationPair(
        source: .english,
        target: .simplifiedChinese
    )

    static let simplifiedChineseToEnglish = ScreenshotTranslationPair(
        source: .simplifiedChinese,
        target: .english
    )

    static let englishToTraditionalChinese = ScreenshotTranslationPair(
        source: .english,
        target: .traditionalChinese
    )

    static let traditionalChineseToEnglish = ScreenshotTranslationPair(
        source: .traditionalChinese,
        target: .english
    )

    static var defaultForCurrentLanguage: ScreenshotTranslationPair {
        switch AppLocalization.current {
        case .zhHans:
            return .englishToSimplifiedChinese
        case .zhHant:
            return .englishToTraditionalChinese
        case .en:
            return .simplifiedChineseToEnglish
        }
    }
}

enum ScreenshotTranslationScope: Equatable, Sendable {
    case selection
    case fullTranscript

    var displayName: String {
        switch self {
        case .selection:
            return L("所选文字", "Selection")
        case .fullTranscript:
            return L("全文", "Full Text")
        }
    }
}

struct ScreenshotTranslationSegment: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceText: String
}

struct ScreenshotTranslatedSegment: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceText: String
    let translatedText: String
}

struct ScreenshotTranslationRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let scope: ScreenshotTranslationScope
    let pair: ScreenshotTranslationPair
    let segments: [ScreenshotTranslationSegment]

    init(
        id: UUID = UUID(),
        text: String,
        scope: ScreenshotTranslationScope,
        pair: ScreenshotTranslationPair = .defaultForCurrentLanguage,
        segments: [ScreenshotTranslationSegment] = []
    ) {
        self.id = id
        self.text = text
        self.scope = scope
        self.pair = pair
        self.segments = segments
    }
}

struct ScreenshotTranslationResult: Equatable, Sendable {
    let requestID: UUID
    let sourceText: String
    let translatedText: String
    let scope: ScreenshotTranslationScope
    let pair: ScreenshotTranslationPair
    let segments: [ScreenshotTranslatedSegment]
}

enum ScreenshotTranslationState: Equatable {
    case idle
    case translating(ScreenshotTranslationScope)
    case ready(ScreenshotTranslationScope)
    case failed(String)
}

@MainActor
protocol ScreenshotTranslationProviding {
    func translate(_ request: ScreenshotTranslationRequest) async throws -> ScreenshotTranslationResult
}

enum ScreenshotTranslationProviderKind: Equatable, Sendable {
    case appleSystem
    case localAgent(LocalAgentTarget)
}

enum ScreenshotTranslationProviderResolver {
    static var isAppleSystemAvailable: Bool {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            return true
        }
        #endif
        return false
    }

    static var preferredProvider: ScreenshotTranslationProviderKind? {
        isAppleSystemAvailable ? .appleSystem : nil
    }

    static func resolve(settings: AppSettings) -> ScreenshotTranslationProviderKind? {
        let configuredID = settings.screenshotTranslationProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configuredID.isEmpty {
            if let cliAgentID = LocalAgentProviderID.parseCLIID(from: configuredID),
               LocalAgentRuntime.shared.supportedCLIIDs.contains(cliAgentID),
               let descriptor = AgentRegistry.descriptor(id: cliAgentID, custom: settings.customAgentDescriptors),
               AgentOutboundService.executableURL(for: descriptor) != nil {
                return .localAgent(.cli(descriptor))
            }
            if let endpoint = settings.agentEndpoints.first(where: { $0.id == configuredID }) {
                return .localAgent(.endpoint(endpoint))
            }
        }
        return preferredProvider
    }
}

enum LocalAgentTranslationService {
    static func translateTexts(
        _ texts: [String],
        sourceLanguage: String,
        targetLanguage: String,
        target: LocalAgentTarget,
        preference: LocalAgentCLIPreference? = nil
    ) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        let payloadData = try JSONSerialization.data(withJSONObject: ["texts": texts], options: [])
        let payloadJSON = String(data: payloadData, encoding: .utf8) ?? "{\"texts\":[]}"

        let systemPrompt = """
        You are a precise UI/document translator.
        Translate every string in the input JSON array from \(sourceLanguage) to \(targetLanguage).
        Preserve code snippets, identifiers, numbers, and line breaks naturally.
        Return ONLY valid JSON in the exact shape (no markdown fences, no commentary):
        {"translations": ["translated string 1", ...]}
        The `translations` array MUST contain exactly \(texts.count) strings in the same order as `texts`.
        """

        let result = try await LocalAgentRuntime.shared.run(
            target: target,
            request: LocalAgentTurnRequest(
                systemPrompt: systemPrompt,
                userPrompt: payloadJSON,
                imagePNGData: nil,
                timeoutSeconds: 60
            ).applying(preference)
        )

        if let parsed = LocalAgentTranslationParser.parse(result.text, expectedCount: texts.count) {
            return parsed
        }
        throw ModelChatClientError.malformedResponse
    }
}

#if canImport(Translation)
@available(macOS 15.0, *)
@MainActor
private final class AppleScreenshotTranslationProvider: ScreenshotTranslationProviding {
    private let session: TranslationSession
    private let setPreparingLanguages: @MainActor (Bool) -> Void

    init(
        session: TranslationSession,
        setPreparingLanguages: @escaping @MainActor (Bool) -> Void
    ) {
        self.session = session
        self.setPreparingLanguages = setPreparingLanguages
    }

    func translate(_ request: ScreenshotTranslationRequest) async throws -> ScreenshotTranslationResult {
        setPreparingLanguages(true)
        do {
            try await session.prepareTranslation()
            setPreparingLanguages(false)
        } catch {
            setPreparingLanguages(false)
            throw error
        }

        if !request.segments.isEmpty {
            let batch = request.segments.map {
                TranslationSession.Request(
                    sourceText: $0.sourceText,
                    clientIdentifier: $0.id.uuidString
                )
            }
            var responses: [TranslationSession.Response] = []
            for try await response in session.translate(batch: batch) {
                responses.append(response)
            }
            let responsesByID = Dictionary(
                uniqueKeysWithValues: responses.compactMap { response in
                    response.clientIdentifier.map { ($0, response) }
                }
            )
            let translatedSegments = request.segments.map { segment in
                ScreenshotTranslatedSegment(
                    id: segment.id,
                    sourceText: segment.sourceText,
                    translatedText: responsesByID[segment.id.uuidString]?.targetText ?? segment.sourceText
                )
            }
            return ScreenshotTranslationResult(
                requestID: request.id,
                sourceText: request.text,
                translatedText: translatedSegments.map(\.translatedText).joined(separator: "\n"),
                scope: request.scope,
                pair: request.pair,
                segments: translatedSegments
            )
        }

        let response = try await session.translate(request.text)
        return ScreenshotTranslationResult(
            requestID: request.id,
            sourceText: request.text,
            translatedText: response.targetText,
            scope: request.scope,
            pair: request.pair,
            segments: []
        )
    }
}

@available(macOS 15.0, *)
struct ScreenshotAppleTranslationTaskHost: View {
    let request: ScreenshotTranslationRequest
    let setPreparingLanguages: @MainActor (Bool) -> Void
    let onCompletion: @MainActor (Result<ScreenshotTranslationResult, Error>) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(
                source: Locale.Language(identifier: request.pair.source.identifier),
                target: Locale.Language(identifier: request.pair.target.identifier)
            ) { session in
                let provider = AppleScreenshotTranslationProvider(
                    session: session,
                    setPreparingLanguages: setPreparingLanguages
                )
                do {
                    let result = try await provider.translate(request)
                    guard !Task.isCancelled else { return }
                    onCompletion(.success(result))
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    onCompletion(.failure(error))
                }
            }
    }
}
#endif
