import AppKit
import CoreImage
import CoreVideo
import PastePlusCore
import ScreenCaptureKit

/// Off-MainActor HDR/EDR display capture and perceptual tone mapping of real HDR highlights.
enum ScreenshotHDRCapture {
    private static let hdrCaptureTimeoutNanoseconds: UInt64 = 1_500_000_000
    /// Linear Display P3 keeps wide-gamut SDR colours of Apple displays inside `[0, 1]`, so only real HDR
    /// highlights exceed SDR white; in linear sRGB a saturated P3 red alone already reads 1.22.
    private static let extendedLinearDisplayP3: CGColorSpace? = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
    /// Display P3 shares the sRGB transfer curve that `HdrToneMapper` encodes with.
    private static let displayP3: CGColorSpace? = CGColorSpace(name: CGColorSpace.displayP3)
    private static let sharedCIContext: CIContext = {
        if let working = extendedLinearDisplayP3 {
            return CIContext(options: [
                .workingColorSpace: working,
                .cacheIntermediates: false
            ])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()

    private struct SendableSCDisplay: @unchecked Sendable {
        let display: SCDisplay
    }

    struct ExcludedWindowsSnapshot: @unchecked Sendable {
        let displaysByID: [CGDirectDisplayID: SCDisplay]
        let excludedWindows: [SCWindow]

        static func resolve(excludingWindowIDs: Set<CGWindowID>) async -> ExcludedWindowsSnapshot? {
            guard !excludingWindowIDs.isEmpty else { return nil }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    true,
                    onScreenWindowsOnly: true
                )
                let displays = Dictionary(
                    uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) }
                )
                let excluded = content.windows.filter { excludingWindowIDs.contains($0.windowID) }
                return ExcludedWindowsSnapshot(displaysByID: displays, excludedWindows: excluded)
            } catch {
                DiagnosticLogger.warn(.screenshot, "excluded windows sck lookup failed=\(error.localizedDescription)")
                return nil
            }
        }
    }

    private struct RawCapturePayload: @unchecked Sendable {
        let image: CGImage
        let lookupMs: Int
        let sckMs: Int
    }

    private final class CancellationBag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var tasks: [Task<Void, Never>] = []

        func register(_ task: Task<Void, Never>) {
            lock.lock()
            let shouldCancel = cancelled
            if !shouldCancel {
                tasks.append(task)
            }
            lock.unlock()
            if shouldCancel {
                task.cancel()
            }
        }

        func cancelAll() {
            lock.lock()
            cancelled = true
            let toCancel = tasks
            tasks.removeAll()
            lock.unlock()
            for task in toCancel {
                task.cancel()
            }
        }
    }

    private actor SCDisplayCache {
        static let shared = SCDisplayCache()

        private static let screenChangeObserverInstalled: Bool = {
            _ = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: nil
            ) { _ in
                Task {
                    await SCDisplayCache.shared.invalidate()
                }
            }
            return true
        }()

        private var displaysByID: [CGDirectDisplayID: SendableSCDisplay]?
        private var inFlightRefresh: Task<[CGDirectDisplayID: SendableSCDisplay], Error>?

        func display(for displayID: CGDirectDisplayID, forceRefresh: Bool = false) async throws -> SendableSCDisplay? {
            _ = Self.screenChangeObserverInstalled
            if !forceRefresh, let cached = displaysByID?[displayID] {
                return cached
            }
            if forceRefresh {
                displaysByID = nil
            }
            if let refresh = inFlightRefresh {
                let map = try await refresh.value
                return map[displayID]
            }
            let refreshTask = Task<[CGDirectDisplayID: SendableSCDisplay], Error> {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    true,
                    onScreenWindowsOnly: true
                )
                return Dictionary(
                    uniqueKeysWithValues: content.displays.map { ($0.displayID, SendableSCDisplay(display: $0)) }
                )
            }
            inFlightRefresh = refreshTask
            do {
                let map = try await refreshTask.value
                displaysByID = map
                inFlightRefresh = nil
                return map[displayID]
            } catch {
                inFlightRefresh = nil
                throw error
            }
        }

        func invalidate() {
            displaysByID = nil
        }
    }

    static func resolveCachedDisplay(for displayID: CGDirectDisplayID) async throws -> SCDisplay? {
        try await SCDisplayCache.shared.display(for: displayID)?.display
    }

    static func invalidateDisplayCache() async {
        await SCDisplayCache.shared.invalidate()
    }

    struct ScreenCaptureInput: Sendable {
        let displayID: CGDirectDisplayID
        let pointWidth: Double
        let pointHeight: Double
        let backingScaleFactor: Double
        let isHDREnabled: Bool
        let maximumEDR: Double
        let referenceEDR: Double

        @MainActor
        init?(screen: NSScreen, hdrToneMappingEnabled: Bool) {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let displayID = screen.deviceDescription[key] as? CGDirectDisplayID else {
                return nil
            }
            let maxEDR = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
            let refEDR = Double(screen.maximumReferenceExtendedDynamicRangeColorComponentValue)
            self.displayID = displayID
            self.pointWidth = Double(screen.frame.width)
            self.pointHeight = Double(screen.frame.height)
            self.backingScaleFactor = max(1, Double(screen.backingScaleFactor))
            self.isHDREnabled = hdrToneMappingEnabled && maxEDR > 1.0
            self.maximumEDR = maxEDR
            self.referenceEDR = refEDR
        }
    }

    private final class TimeoutContinuationBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(value: T?, timedOut: Bool), Never>?
        private var pendingResult: (value: T?, timedOut: Bool)?
        private var finished = false

        func setContinuation(_ continuation: CheckedContinuation<(value: T?, timedOut: Bool), Never>) {
            lock.lock()
            if let result = pendingResult {
                pendingResult = nil
                lock.unlock()
                continuation.resume(returning: result)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func resolve(value: T?, timedOut: Bool) -> Bool {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return false
            }
            finished = true
            if let cont = continuation {
                continuation = nil
                lock.unlock()
                cont.resume(returning: (value, timedOut))
                return true
            }
            pendingResult = (value, timedOut)
            lock.unlock()
            return true
        }
    }

    private static func runWithTimeout<T: Sendable>(
        nanoseconds: UInt64,
        operation: @escaping @Sendable () async -> T?
    ) async -> (value: T?, timedOut: Bool) {
        let box = TimeoutContinuationBox<T>()
        let bag = CancellationBag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.setContinuation(continuation)
                let opTask = Task.detached(priority: .userInitiated) {
                    let value = await operation()
                    if box.resolve(value: value, timedOut: false) {
                        bag.cancelAll()
                    }
                }
                let timeoutTask = Task.detached(priority: .userInitiated) {
                    try? await Task.sleep(nanoseconds: nanoseconds)
                    if box.resolve(value: nil, timedOut: true) {
                        bag.cancelAll()
                    }
                }
                bag.register(opTask)
                bag.register(timeoutTask)
            }
        } onCancel: {
            if box.resolve(value: nil, timedOut: false) {
                bag.cancelAll()
            }
        }
    }

    /// Captures an active EDR/HDR display using floating-point ScreenCaptureKit and tone-maps its HDR highlights
    /// to 8-bit Display P3 off MainActor. EDR headroom alone does not mean HDR content: MacBook displays report it
    /// whenever brightness is below maximum. Returns `nil` if the display is SDR, HDR tone mapping is disabled,
    /// floating-point capture is unavailable, or the frame holds no HDR highlights worth compressing; callers
    /// then keep the exact 8-bit SDR capture so SDR white stays 255.
    static func captureAndToneMapHDR(
        input: ScreenCaptureInput,
        display: SCDisplay? = nil,
        excludedSnapshot: ExcludedWindowsSnapshot? = nil
    ) async -> CGImage? {
        guard input.isHDREnabled else { return nil }
        let startTime = CFAbsoluteTimeGetCurrent()
        let providedDisplay = (display ?? excludedSnapshot?.displaysByID[input.displayID])
            .flatMap { $0.displayID == input.displayID ? SendableSCDisplay(display: $0) : nil }

        let (payload, timedOut) = await runWithTimeout(nanoseconds: hdrCaptureTimeoutNanoseconds) { () async -> RawCapturePayload? in
            let lookupStart = CFAbsoluteTimeGetCurrent()
            let usedCache: Bool
            let resolvedDisplay: SCDisplay
            do {
                if let providedDisplay {
                    resolvedDisplay = providedDisplay.display
                    usedCache = false
                } else {
                    guard let cached = try await SCDisplayCache.shared.display(for: input.displayID) else {
                        return nil
                    }
                    resolvedDisplay = cached.display
                    usedCache = true
                }
            } catch {
                if !Task.isCancelled {
                    DiagnosticLogger.warn(.screenshot, "hdr sck display lookup failed=\(error.localizedDescription)")
                }
                return nil
            }
            let lookupMs = Int((CFAbsoluteTimeGetCurrent() - lookupStart) * 1000)
            guard !Task.isCancelled else { return nil }

            let filter = SCContentFilter(
                display: resolvedDisplay,
                excludingWindows: excludedSnapshot?.excludedWindows ?? []
            )
            let pixels = ScreenCaptureGeometry.nativePixelSize(
                pointWidth: input.pointWidth,
                pointHeight: input.pointHeight,
                backingScale: input.backingScaleFactor
            )
            let config = SCStreamConfiguration()
            config.width = pixels.width
            config.height = pixels.height
            config.showsCursor = false
            config.pixelFormat = kCVPixelFormatType_64RGBAHalf
            if let extendedLinear = extendedLinearDisplayP3, let name = extendedLinear.name {
                config.colorSpaceName = name
            }
            config.captureResolution = .best
            if #available(macOS 15.0, *) {
                config.captureDynamicRange = .hdrCanonicalDisplay
            }

            let sckStart = CFAbsoluteTimeGetCurrent()
            do {
                let rawHDRImage = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                let sckMs = Int((CFAbsoluteTimeGetCurrent() - sckStart) * 1000)
                return RawCapturePayload(
                    image: rawHDRImage,
                    lookupMs: lookupMs,
                    sckMs: sckMs
                )
            } catch {
                if usedCache {
                    await SCDisplayCache.shared.invalidate()
                }
                if !Task.isCancelled {
                    DiagnosticLogger.warn(.screenshot, "hdr sck capture failed=\(error.localizedDescription)")
                }
                return nil
            }
        }

        if timedOut {
            let timeoutMs = Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000)
            DiagnosticLogger.warn(
                .screenshot,
                "hdr sck capture timeout=\(timeoutMs)ms display=\(input.displayID) fallback=quartz"
            )
            return nil
        }

        guard !Task.isCancelled, let payload else {
            return nil
        }

        let toneStart = CFAbsoluteTimeGetCurrent()
        let outcome = await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                toneMapHighlights(payload.image)
            }
        }.value
        let toneMs = Int((CFAbsoluteTimeGetCurrent() - toneStart) * 1000)

        guard !Task.isCancelled, let outcome else {
            return nil
        }
        let maxEDR = String(format: "%.2f", input.maximumEDR)
        switch outcome {
        case let .sdrOnly(highlightPixels, path):
            DiagnosticLogger.info(
                .screenshot,
                "capture hdr skipped=noHighlights highlights=\(highlightPixels) maxEDR=\(maxEDR) lookup=\(payload.lookupMs)ms sck=\(payload.sckMs)ms scan=\(toneMs)ms path=\(path)"
            )
            return nil
        case let .mapped(image, highlightPixels, path):
            DiagnosticLogger.info(
                .screenshot,
                "capture hdr size=\(image.width)x\(image.height) maxEDR=\(maxEDR) highlights=\(highlightPixels) lookup=\(payload.lookupMs)ms sck=\(payload.sckMs)ms toneMap=\(toneMs)ms path=\(path)"
            )
            return image
        }
    }

    private enum ToneMapOutcome {
        /// Nothing above SDR white worth compressing; the exact 8-bit capture is better.
        case sdrOnly(highlightPixels: Int, path: String)
        case mapped(CGImage, highlightPixels: Int, path: String)
    }

    private static func toneMapHighlights(
        _ image: CGImage,
        sdrHeadroomScale: Double = HdrToneMapper.defaultSdrHeadroomScale
    ) -> ToneMapOutcome? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let extendedLinear = extendedLinearDisplayP3 else { return nil }

        // Fast direct path: already 16-bit float RGBA in linear extended Display P3.
        let isFloat16 = image.bitsPerComponent == 16
            && image.bitsPerPixel == 64
            && image.bitmapInfo.contains(.floatComponents)
        if isFloat16,
           let space = image.colorSpace,
           space.name == CGColorSpace.extendedLinearDisplayP3,
           let cfData = image.dataProvider?.data,
           let srcPtr = CFDataGetBytePtr(cfData) {
            let srcLength = CFDataGetLength(cfData)
            let srcBuffer = UnsafeRawBufferPointer(start: srcPtr, count: srcLength)
            if let outcome = toneMapRGBA16F(
                source: srcBuffer,
                sourceBytesPerRow: image.bytesPerRow,
                width: width,
                height: height,
                sdrHeadroomScale: sdrHeadroomScale,
                path: "direct"
            ) {
                return outcome
            }
        }

        // General path for >8-bit or extended/PQ/HLG/sRGB HDR CGImages:
        // convert via CoreImage into linear extended Display P3 RGBA16F, then run HdrToneMapper.
        let ciImage = CIImage(cgImage: image)
        let bytesPerRow = width * 8
        let byteCount = bytesPerRow * height
        var halfData = Data(count: byteCount)
        return halfData.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return nil }
            sharedCIContext.render(
                ciImage,
                toBitmap: base,
                rowBytes: bytesPerRow,
                bounds: CGRect(x: 0, y: 0, width: width, height: height),
                format: .RGBAh,
                colorSpace: extendedLinear
            )
            return toneMapRGBA16F(
                source: UnsafeRawBufferPointer(start: base, count: byteCount),
                sourceBytesPerRow: bytesPerRow,
                width: width,
                height: height,
                sdrHeadroomScale: sdrHeadroomScale,
                path: "ci"
            )
        }
    }

    private static func toneMapRGBA16F(
        source: UnsafeRawBufferPointer,
        sourceBytesPerRow: Int,
        width: Int,
        height: Int,
        sdrHeadroomScale: Double,
        path: String
    ) -> ToneMapOutcome? {
        guard let highlightPixels = HdrToneMapper.countHighlightPixelsRGBA16F(
            source: source,
            sourceBytesPerRow: sourceBytesPerRow,
            width: width,
            height: height,
            sdrHeadroomScale: sdrHeadroomScale
        ) else {
            return nil
        }
        guard HdrToneMapper.shouldToneMap(highlightPixelCount: highlightPixels, width: width, height: height) else {
            return .sdrOnly(highlightPixels: highlightPixels, path: path)
        }
        guard let image = makeImageFromRGBA16F(
            source: source,
            sourceBytesPerRow: sourceBytesPerRow,
            width: width,
            height: height,
            sdrHeadroomScale: sdrHeadroomScale
        ) else {
            return nil
        }
        return .mapped(image, highlightPixels: highlightPixels, path: path)
    }

    private static func makeImageFromRGBA16F(
        source: UnsafeRawBufferPointer,
        sourceBytesPerRow: Int,
        width: Int,
        height: Int,
        sdrHeadroomScale: Double
    ) -> CGImage? {
        guard let displayP3 else { return nil }
        let dstBytesPerRow = width * 4
        let byteCount = dstBytesPerRow * height
        guard let cfData = CFDataCreateMutable(kCFAllocatorDefault, byteCount) else {
            return nil
        }
        CFDataSetLength(cfData, byteCount)
        guard let dstPtr = CFDataGetMutableBytePtr(cfData) else {
            return nil
        }
        let dstRaw = UnsafeMutableRawBufferPointer(start: dstPtr, count: byteCount)
        let ok = HdrToneMapper.convertRGBA16FToRGBA8(
            source: source,
            sourceBytesPerRow: sourceBytesPerRow,
            destination: dstRaw,
            destinationBytesPerRow: dstBytesPerRow,
            width: width,
            height: height,
            sdrHeadroomScale: sdrHeadroomScale
        )
        guard ok, let provider = CGDataProvider(data: cfData) else {
            return nil
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: dstBytesPerRow,
            space: displayP3,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
