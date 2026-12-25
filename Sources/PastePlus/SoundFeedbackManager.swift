import AppKit
import Foundation
import PastePlusCore

struct SoundFeedbackCatalog: Equatable, Sendable {
    let systemSounds: [String]
    let coreAudioSounds: [CoreAudioSoundEntry]
    let userSounds: [String]
    private let collidingUserSoundStems: Set<String>

    init(
        systemSounds: [String],
        coreAudioSounds: [CoreAudioSoundEntry],
        userSounds: [String]
    ) {
        self.systemSounds = systemSounds
        self.coreAudioSounds = coreAudioSounds
        self.userSounds = userSounds

        var stemCounts: [String: Int] = [:]
        for fileName in userSounds {
            let stem = URL(fileURLWithPath: fileName)
                .deletingPathExtension()
                .lastPathComponent
                .lowercased()
            if !stem.isEmpty {
                stemCounts[stem, default: 0] += 1
            }
        }
        self.collidingUserSoundStems = Set(stemCounts.compactMap { $0.value > 1 ? $0.key : nil })
    }

    static let empty = SoundFeedbackCatalog(
        systemSounds: [],
        coreAudioSounds: [],
        userSounds: []
    )

    func contains(_ choice: SoundChoice) -> Bool {
        switch choice {
        case .none:
            return true
        case let .system(name):
            return systemSounds.contains(name)
        case let .coreAudioSystem(fileName):
            return coreAudioSounds.contains { $0.fileName == fileName }
        case let .userSound(fileName):
            return userSounds.contains(fileName)
        }
    }

    func displayName(forUserSound fileName: String) -> String {
        let base = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        guard !base.isEmpty else { return fileName }
        if collidingUserSoundStems.contains(base.lowercased()) {
            return fileName
        }
        return base
    }
}

@MainActor
final class SoundFeedbackManager: ObservableObject {
    static let shared = SoundFeedbackManager()

    private static let maxTemplateCacheCount = 32
    private static let maxActiveSounds = 6
    nonisolated private static let maxUserSoundBytes: Int64 = 10 * 1024 * 1024

    private final class PlaybackDelegate: NSObject, NSSoundDelegate, @unchecked Sendable {
        var onFinish: (@Sendable (ObjectIdentifier) -> Void)?

        func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
            let id = ObjectIdentifier(sound)
            onFinish?(id)
        }
    }

    @Published private(set) var catalog: SoundFeedbackCatalog = .empty
    private(set) var settings: SoundFeedbackSettings = .default
    private(set) var isRecordingSuppressed = false

    private var cooldown = SoundFeedbackCooldownTracker()
    private var templateCache: [SoundChoice: NSSound] = [:]
    private var templateCacheOrder: [SoundChoice] = []
    private var activeSounds: [ObjectIdentifier: NSSound] = [:]
    private var activeSoundOrder: [ObjectIdentifier] = []
    private var activeEventSoundIDs: [SoundFeedbackEvent: ObjectIdentifier] = [:]
    private var activeAuditionID: ObjectIdentifier?
    private var catalogScanTask: Task<Void, Never>?
    private var prewarmTask: Task<Void, Never>?
    private let playbackDelegate = PlaybackDelegate()

    private struct StaticCatalogCache: Sendable {
        let systemSounds: [String]
        let coreAudioSounds: [CoreAudioSoundEntry]
    }
    nonisolated(unsafe) private static var cachedStaticCatalog: StaticCatalogCache?
    nonisolated private static let staticCatalogLock = NSLock()

    private init() {
        playbackDelegate.onFinish = { [weak self] id in
            Task { @MainActor [weak self] in
                self?.handleSoundFinished(id: id)
            }
        }
    }

    func updateSettings(_ newSettings: SoundFeedbackSettings) {
        let clamped = newSettings.clamped()
        let wasEnabled = settings.isEnabled
        settings = clamped
        if wasEnabled && !clamped.isEnabled {
            prewarmTask?.cancel()
            prewarmTask = nil
            stopAudition()
            stopAllActiveSounds()
            templateCache.removeAll(keepingCapacity: false)
            templateCacheOrder.removeAll(keepingCapacity: false)
        } else if clamped.isEnabled {
            prewarmConfiguredTemplates(for: clamped)
        }
    }

    private struct RetainedSound: @unchecked Sendable {
        let choice: SoundChoice
        let sound: NSSound
    }

    private func prewarmConfiguredTemplates(for settings: SoundFeedbackSettings) {
        var missingChoices: [(SoundChoice, SoundFeedbackEvent)] = []
        var seen: Set<SoundChoice> = []
        for event in SoundFeedbackEvent.allCases {
            let choice = settings.choice(for: event)
            guard choice != .none,
                  seen.insert(choice).inserted,
                  templateCache[choice] == nil else {
                continue
            }
            missingChoices.append((choice, event))
        }
        guard !missingChoices.isEmpty else { return }

        let targets = missingChoices
        prewarmTask?.cancel()
        prewarmTask = Task { @MainActor [weak self] in
            let loaded = await Task.detached(priority: .utility) { () -> [RetainedSound] in
                var results: [RetainedSound] = []
                for (choice, event) in targets {
                    if Task.isCancelled { break }
                    if let sound = Self.loadTemplateOffMain(for: choice) {
                        results.append(RetainedSound(choice: choice, sound: sound))
                    } else if let fallback = SoundFeedbackResolution.fallbackChoice(for: choice, event: event),
                              let sound = Self.loadTemplateOffMain(for: fallback) {
                        results.append(RetainedSound(choice: fallback, sound: sound))
                    }
                }
                return results
            }.value
            guard let self, !Task.isCancelled, self.settings.isEnabled else { return }
            for entry in loaded where self.templateCache[entry.choice] == nil {
                self.insertCachedTemplate(entry.sound, for: entry.choice)
            }
            self.prewarmTask = nil
        }
    }

    func setRecordingSuppressed(_ suppressed: Bool) {
        isRecordingSuppressed = suppressed
    }

    func reloadCatalog() {
        catalogScanTask?.cancel()
        evictUserSoundTemplates()
        catalogScanTask = Task { @MainActor [weak self] in
            let scanned = await Task.detached(priority: .userInitiated) {
                Self.scanCatalog()
            }.value
            guard let self, !Task.isCancelled else { return }
            self.evictUserSoundTemplates()
            self.catalog = scanned
            self.catalogScanTask = nil
        }
    }

    private func evictUserSoundTemplates() {
        for key in Array(templateCache.keys) {
            if case .userSound = key {
                templateCache.removeValue(forKey: key)
                templateCacheOrder.removeAll { $0 == key }
            }
        }
    }

    @discardableResult
    func play(_ event: SoundFeedbackEvent) -> Bool {
        guard settings.isEnabled else { return false }
        let volume = settings.volume
        guard volume > 0.001 else { return false }

        let choice = settings.choice(for: event)
        guard choice != .none else { return false }

        let now = ProcessInfo.processInfo.systemUptime
        guard cooldown.shouldPlay(
            event: event,
            now: now,
            isRecordingSuppressed: isRecordingSuppressed
        ) else {
            return false
        }

        guard let template = resolveTemplate(for: choice, fallbackEvent: event) else {
            DiagnosticLogger.info(
                .settings,
                "sound feedback skipped event=\(event.rawValue) reason=unresolved"
            )
            return false
        }

        guard startPlayback(template: template, volume: volume, event: event, isAudition: false) else {
            DiagnosticLogger.info(
                .settings,
                "sound feedback skipped event=\(event.rawValue) reason=playFailed"
            )
            return false
        }
        return true
    }

    func audition(
        _ choice: SoundChoice,
        volume: Double? = nil,
        fallbackEvent: SoundFeedbackEvent? = nil
    ) {
        stopAudition()
        guard choice != .none else { return }

        let rawVolume = volume ?? settings.volume
        let clampedVolume = rawVolume.isFinite ? min(max(rawVolume, 0.0), 1.0) : SoundFeedbackSettings.defaultVolume
        guard clampedVolume > 0.001 else { return }

        guard let template = resolveTemplate(for: choice, fallbackEvent: fallbackEvent) else {
            DiagnosticLogger.info(
                .settings,
                "sound audition skipped reason=unresolved"
            )
            return
        }

        if !startPlayback(template: template, volume: clampedVolume, event: nil, isAudition: true) {
            DiagnosticLogger.info(
                .settings,
                "sound audition skipped reason=playFailed"
            )
        }
    }

    func stopAudition() {
        guard let id = activeAuditionID else { return }
        stopSound(id: id)
    }

    private func stopAllActiveSounds() {
        let ids = Array(activeSounds.keys)
        for id in ids {
            stopSound(id: id)
        }
        activeSoundOrder.removeAll()
        activeEventSoundIDs.removeAll()
        activeAuditionID = nil
    }

    private func stopSound(id: ObjectIdentifier) {
        activeSoundOrder.removeAll { $0 == id }
        if activeAuditionID == id {
            activeAuditionID = nil
        }
        for (event, eventID) in activeEventSoundIDs where eventID == id {
            activeEventSoundIDs.removeValue(forKey: event)
        }
        if let sound = activeSounds.removeValue(forKey: id) {
            sound.delegate = nil
            sound.stop()
        }
    }

    private func startPlayback(
        template: NSSound,
        volume: Double,
        event: SoundFeedbackEvent?,
        isAudition: Bool
    ) -> Bool {
        if let event, let existingID = activeEventSoundIDs[event] {
            stopSound(id: existingID)
        }
        while activeSoundOrder.count >= Self.maxActiveSounds, let oldestID = activeSoundOrder.first {
            stopSound(id: oldestID)
        }

        guard let copy = template.copy() as? NSSound else {
            return false
        }
        copy.volume = Float(volume)
        copy.delegate = playbackDelegate
        let id = ObjectIdentifier(copy)
        activeSounds[id] = copy
        activeSoundOrder.append(id)
        if let event {
            activeEventSoundIDs[event] = id
        }
        if isAudition {
            activeAuditionID = id
        }
        guard copy.play() else {
            stopSound(id: id)
            return false
        }
        return true
    }

    private func handleSoundFinished(id: ObjectIdentifier) {
        activeSoundOrder.removeAll { $0 == id }
        if activeAuditionID == id {
            activeAuditionID = nil
        }
        for (event, eventID) in activeEventSoundIDs where eventID == id {
            activeEventSoundIDs.removeValue(forKey: event)
        }
        if let sound = activeSounds.removeValue(forKey: id) {
            sound.delegate = nil
        }
    }

    private func resolveTemplate(
        for choice: SoundChoice,
        fallbackEvent: SoundFeedbackEvent?
    ) -> NSSound? {
        if let template = loadTemplate(for: choice) {
            return template
        }
        if let fallbackEvent,
           let fallback = SoundFeedbackResolution.fallbackChoice(for: choice, event: fallbackEvent) {
            return loadTemplate(for: fallback)
        }
        return nil
    }

    private func loadTemplate(for choice: SoundChoice) -> NSSound? {
        if let cached = templateCache[choice] {
            return cached
        }
        guard let loaded = Self.loadTemplateOffMain(for: choice) else { return nil }
        insertCachedTemplate(loaded, for: choice)
        return loaded
    }

    private func insertCachedTemplate(_ sound: NSSound, for choice: SoundChoice) {
        if templateCache[choice] != nil {
            templateCacheOrder.removeAll { $0 == choice }
            templateCacheOrder.append(choice)
            templateCache[choice] = sound
            return
        }
        if templateCache.count >= Self.maxTemplateCacheCount {
            let activeChoices = Set(SoundFeedbackEvent.allCases.map { settings.choice(for: $0) })
            let evictKey = templateCacheOrder.first { !activeChoices.contains($0) } ?? templateCacheOrder.first
            if let evictKey {
                templateCache.removeValue(forKey: evictKey)
                templateCacheOrder.removeAll { $0 == evictKey }
            }
        }
        templateCache[choice] = sound
        templateCacheOrder.append(choice)
    }

    nonisolated private static func loadTemplateOffMain(for choice: SoundChoice) -> NSSound? {
        switch choice {
        case .none:
            return nil
        case let .system(name):
            return loadSystemSound(named: name)
        case let .coreAudioSystem(fileName):
            let path = coreAudioFilePath(for: fileName)
            return loadSoundFile(atPath: path)
        case let .userSound(fileName):
            return loadUserSound(fileName: fileName)
        }
    }

    nonisolated private static func loadSystemSound(named name: String) -> NSSound? {
        if let sound = NSSound(named: NSSound.Name(name)) {
            return sound
        }
        let directoryURL = URL(fileURLWithPath: SoundFeedbackCatalogSpec.systemSoundsDirectoryPath, isDirectory: true)
        for ext in ["aiff", "aif", "caf", "wav"] {
            let candidate = directoryURL.appendingPathComponent("\(name).\(ext)").path
            if let sound = loadSoundFile(atPath: candidate) {
                return sound
            }
        }
        return nil
    }

    nonisolated private static func loadUserSound(fileName: String) -> NSSound? {
        // Prevent path traversal; only plain file names inside standard Sounds directories are allowed.
        guard !fileName.isEmpty,
              !fileName.contains("/"),
              !fileName.contains("\\"),
              fileName != ".",
              fileName != ".." else {
            return nil
        }
        let userDir = userSoundsDirectoryURL(fileManager: FileManager.default)
        let userPath = userDir.appendingPathComponent(fileName).path
        if let sound = loadSoundFile(atPath: userPath, maxBytes: maxUserSoundBytes) {
            return sound
        }
        let localDir = URL(fileURLWithPath: SoundFeedbackCatalogSpec.localLibrarySoundsDirectoryPath, isDirectory: true)
        let localPath = localDir.appendingPathComponent(fileName).path
        return loadSoundFile(atPath: localPath, maxBytes: maxUserSoundBytes)
    }

    nonisolated private static func loadSoundFile(atPath path: String, maxBytes: Int64? = nil) -> NSSound? {
        let fileManager = FileManager.default
        guard fileManager.isReadableFile(atPath: path) else {
            return nil
        }
        if let maxBytes {
            guard let attributes = try? fileManager.attributesOfItem(atPath: path),
                  let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
                  fileSize <= maxBytes else {
                DiagnosticLogger.warn(.settings, "sound file skipped reason=tooLargeOrUnreadable")
                return nil
            }
        }
        return NSSound(contentsOfFile: path, byReference: true)
    }

    nonisolated static func scanCatalog() -> SoundFeedbackCatalog {
        let fileManager = FileManager()
        let staticCatalog: StaticCatalogCache = staticCatalogLock.withLock {
            if let cached = cachedStaticCatalog {
                return cached
            }
            let systemSounds = scanSystemSounds(fileManager: fileManager)
            let coreAudioSounds = SoundFeedbackCatalogSpec.coreAudioWhitelist.filter { entry in
                let path = coreAudioFilePath(for: entry.fileName)
                return fileManager.isReadableFile(atPath: path)
            }
            let built = StaticCatalogCache(systemSounds: systemSounds, coreAudioSounds: coreAudioSounds)
            cachedStaticCatalog = built
            return built
        }
        let userSounds = scanUserSounds(fileManager: fileManager)
        return SoundFeedbackCatalog(
            systemSounds: staticCatalog.systemSounds,
            coreAudioSounds: staticCatalog.coreAudioSounds,
            userSounds: userSounds
        )
    }

    nonisolated private static func coreAudioFilePath(for fileName: String) -> String {
        URL(fileURLWithPath: SoundFeedbackCatalogSpec.coreAudioDirectoryPath, isDirectory: true)
            .appendingPathComponent(fileName)
            .path
    }

    nonisolated private static func userSoundsDirectoryURL(fileManager: FileManager) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    nonisolated private static func scanSystemSounds(fileManager: FileManager) -> [String] {
        let dirURL = URL(fileURLWithPath: SoundFeedbackCatalogSpec.systemSoundsDirectoryPath, isDirectory: true)
        guard let urls = try? fileManager.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var seenLowercased: Set<String> = []
        var names: [String] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard SoundFeedbackCatalogSpec.supportedExtensions.contains(ext) else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let baseName = url.deletingPathExtension().lastPathComponent
            guard !baseName.isEmpty else { continue }
            let key = baseName.lowercased()
            if seenLowercased.insert(key).inserted {
                names.append(baseName)
            }
        }
        return names.stableSorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    nonisolated private static func scanUserSounds(fileManager: FileManager) -> [String] {
        let directories = [
            userSoundsDirectoryURL(fileManager: fileManager),
            URL(fileURLWithPath: SoundFeedbackCatalogSpec.localLibrarySoundsDirectoryPath, isDirectory: true)
        ]

        var seenLowercased: Set<String> = []
        var files: [String] = []

        for dirURL in directories {
            guard let urls = try? fileManager.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for url in urls {
                let ext = url.pathExtension.lowercased()
                guard SoundFeedbackCatalogSpec.supportedExtensions.contains(ext) else { continue }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true,
                      let fileSize = values.fileSize,
                      Int64(fileSize) <= maxUserSoundBytes else {
                    continue
                }
                let fileName = url.lastPathComponent
                guard !fileName.isEmpty else { continue }
                let key = fileName.lowercased()
                if seenLowercased.insert(key).inserted {
                    files.append(fileName)
                }
            }
        }
        return files.stableSorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
