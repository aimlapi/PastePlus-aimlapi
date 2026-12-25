import CoreGraphics
import CoreVideo
import PastePlusCore
import Foundation
import ImageIO

struct ScreenRecordFrameFile: Sendable {
    let url: URL
    let presentationTime: TimeInterval
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let bitmapInfo: UInt32
}

struct ScreenRecordFrameSpoolResult: Sendable {
    let frames: [ScreenRecordFrameFile]
    let directory: URL
}

/// Disk-backed GIF source frames with bounded backpressure.
/// Stores normalized opaque sRGB pixels so palette analysis and export use identical values
/// without decoding every temporary frame twice.
final class ScreenRecordFrameSpool: @unchecked Sendable {
    enum SpoolError: LocalizedError {
        case noFrames
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noFrames:
                return L("录制未捕获到画面。", "No frames were captured during recording.")
            case let .writeFailed(message):
                return message
            }
        }
    }

    private struct RetainedPixelBuffer: @unchecked Sendable {
        let value: CVPixelBuffer
    }

    private let queue = DispatchQueue(label: "local.pasteplus.screenrecord.gif-spool")
    private let frameGate = BoundedWorkGate(capacity: 2, initiallyOpen: true)
    private let directory: URL

    // Accessed only on queue.
    private var files: [ScreenRecordFrameFile] = []
    private var firstWriteError: Error?
    private var isFinished = false

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-GIF-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    /// Reserve before converting a capture buffer so dropped frames never allocate a CGImage.
    func reserveFrame() -> Bool {
        frameGate.tryAcquire()
    }

    func releaseReservedFrame() {
        frameGate.release()
    }

    func appendReserved(image: CGImage, presentationTime: TimeInterval, maxEdge: Double) {
        queue.async { [self] in
            defer { frameGate.release() }
            guard !isFinished, firstWriteError == nil else { return }

            autoreleasepool {
                guard let prepared = ScreenRecordGIFPixels.prepare(image, maxEdge: maxEdge) else {
                    firstWriteError = firstWriteError
                        ?? SpoolError.writeFailed(L("无法归一化 GIF 帧。", "Could not normalize GIF frame."))
                    return
                }
                writePreparedFrame(prepared, presentationTime: presentationTime)
            }
        }
    }

    /// Direct CVPixelBuffer path: normalizes and composites overlays in a single pass without
    /// copying the full frame into an intermediate Data + CGImage on the capture queue.
    func appendReserved(
        pixelBuffer: CVPixelBuffer,
        presentationTime: TimeInterval,
        maxEdge: Double,
        selectionWidth: Double,
        selectionHeight: Double,
        pulses: [(ScreenRecordClickPulse, Double)],
        keys: [(ScreenRecordKeyChip, Double)],
        accent: ScreenRecordAccent
    ) {
        let retained = RetainedPixelBuffer(value: pixelBuffer)
        queue.async { [self] in
            defer { frameGate.release() }
            guard !isFinished, firstWriteError == nil else { return }

            autoreleasepool {
                guard let prepared = ScreenRecordGIFPixels.prepare(
                    retained.value,
                    maxEdge: maxEdge,
                    selectionWidth: selectionWidth,
                    selectionHeight: selectionHeight,
                    pulses: pulses,
                    keys: keys,
                    accent: accent
                ) else {
                    firstWriteError = firstWriteError
                        ?? SpoolError.writeFailed(L("无法归一化 GIF 帧。", "Could not normalize GIF frame."))
                    return
                }
                writePreparedFrame(prepared, presentationTime: presentationTime)
            }
        }
    }

    private func writePreparedFrame(_ prepared: ScreenRecordGIFPixels.Prepared, presentationTime: TimeInterval) {
        let url = directory.appendingPathComponent(
            String(format: "%06d.raw", files.count),
            isDirectory: false
        )
        guard FileManager.default.createFile(
            atPath: url.path,
            contents: prepared.pixelData,
            attributes: [.posixPermissions: 0o600]
        ) else {
            try? FileManager.default.removeItem(at: url)
            firstWriteError = firstWriteError
                ?? SpoolError.writeFailed(L("无法写入 GIF 临时帧。", "Could not write temporary GIF frame."))
            return
        }
        files.append(
            ScreenRecordFrameFile(
                url: url,
                presentationTime: presentationTime,
                width: prepared.width,
                height: prepared.height,
                bytesPerRow: prepared.bytesPerRow,
                bitmapInfo: prepared.bitmapInfo
            )
        )
    }

    func finish() async throws -> ScreenRecordFrameSpoolResult {
        frameGate.close()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                isFinished = true
                if let firstWriteError {
                    continuation.resume(throwing: firstWriteError)
                } else if files.isEmpty {
                    continuation.resume(throwing: SpoolError.noFrames)
                } else {
                    continuation.resume(
                        returning: ScreenRecordFrameSpoolResult(frames: files, directory: directory)
                    )
                }
            }
        }
    }

    /// Stops accepting immediately; queued cleanup runs after at most two in-flight writes.
    func cancel() {
        frameGate.close()
        queue.async { [self] in
            isFinished = true
            files.removeAll(keepingCapacity: false)
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

// MARK: - Opaque sRGB prep for GIF quantizer

enum ScreenRecordGIFPixels {
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let deviceRGBColorSpace = CGColorSpaceCreateDeviceRGB()
    private static let orderedDither8x8: [Int] = [
         0, 48, 12, 60,  3, 51, 15, 63,
        32, 16, 44, 28, 35, 19, 47, 31,
         8, 56,  4, 52, 11, 59,  7, 55,
        40, 24, 36, 20, 43, 27, 39, 23,
         2, 50, 14, 62,  1, 49, 13, 61,
        34, 18, 46, 30, 33, 17, 45, 29,
        10, 58,  6, 54,  9, 57,  5, 53,
        42, 26, 38, 22, 41, 25, 37, 21
    ]

    enum PixelError: LocalizedError {
        case invalidFrame
        case paletteFailed

        var errorDescription: String? {
            switch self {
            case .invalidFrame:
                return L("GIF 临时帧数据无效。", "Invalid temporary GIF frame data.")
            case .paletteFailed:
                return L("无法生成稳定的 GIF 调色板。", "Could not generate a stable GIF color palette.")
            }
        }
    }

    struct Prepared: Sendable {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let bitmapInfo: UInt32
        let pixelData: Data
    }

    struct StablePalette: Sendable {
        let colorTable: [UInt8]

        var colorCount: Int { colorTable.count / 3 }
    }

    /// RGB → 调色板下标的映射。
    ///
    /// 用覆盖全部 2^24 种颜色的平铺表（16 MiB 下标 + 2 MiB 已算标记）代替字典：
    /// 每个像素只做一次数组寻址，不再逐像素哈希；同一颜色永远映射到同一下标。
    struct ColorMapper {
        let palette: StablePalette

        private let colors: [(red: Int, green: Int, blue: Int)]
        private var lookup: [UInt8]
        private var resolved: [UInt64]

        init(palette: StablePalette) {
            self.palette = palette
            var paletteColors: [(red: Int, green: Int, blue: Int)] = []
            paletteColors.reserveCapacity(palette.colorCount)
            for offset in stride(from: 0, to: palette.colorTable.count, by: 3) {
                let red = Int(palette.colorTable[offset])
                let green = Int(palette.colorTable[offset + 1])
                let blue = Int(palette.colorTable[offset + 2])
                paletteColors.append((red, green, blue))
            }
            colors = paletteColors
            lookup = [UInt8](repeating: 0, count: 1 << 24)
            resolved = [UInt64](repeating: 0, count: (1 << 24) / 64)
        }

        @inline(__always)
        mutating func index(red: UInt8, green: UInt8, blue: UInt8) -> UInt8 {
            let key = Int(red) << 16 | Int(green) << 8 | Int(blue)
            let word = key >> 6
            let bit = UInt64(1) << UInt64(key & 63)
            if resolved[word] & bit != 0 {
                return lookup[key]
            }
            let result = nearest(red: Int(red), green: Int(green), blue: Int(blue))
            lookup[key] = result
            resolved[word] |= bit
            return result
        }

        private func nearest(red: Int, green: Int, blue: Int) -> UInt8 {
            var bestIndex = 0
            var bestDistance = Int.max
            for (index, color) in colors.enumerated() {
                let redDelta = red - color.red
                let greenDelta = green - color.green
                let blueDelta = blue - color.blue
                let distance = redDelta * redDelta * 2
                    + greenDelta * greenDelta * 3
                    + blueDelta * blueDelta
                if distance < bestDistance {
                    bestDistance = distance
                    bestIndex = index
                }
            }
            return UInt8(bestIndex)
        }
    }

    private struct HistogramColor {
        let key: Int
        let red: Int
        let green: Int
        let blue: Int
        let count: UInt64
    }

    private struct HistogramBox {
        let colors: [HistogramColor]
        let totalCount: UInt64
        let redRange: Int
        let greenRange: Int
        let blueRange: Int

        init(colors: [HistogramColor]) {
            self.colors = colors
            var count: UInt64 = 0
            var minR = Int.max, maxR = Int.min
            var minG = Int.max, maxG = Int.min
            var minB = Int.max, maxB = Int.min
            for color in colors {
                count += color.count
                if color.red < minR { minR = color.red }
                if color.red > maxR { maxR = color.red }
                if color.green < minG { minG = color.green }
                if color.green > maxG { maxG = color.green }
                if color.blue < minB { minB = color.blue }
                if color.blue > maxB { maxB = color.blue }
            }
            totalCount = count
            redRange = colors.isEmpty ? 0 : maxR - minR
            greenRange = colors.isEmpty ? 0 : maxG - minG
            blueRange = colors.isEmpty ? 0 : maxB - minB
        }

        var score: UInt64 {
            totalCount * UInt64(max(redRange, greenRange, blueRange))
        }

        var splitChannel: Int {
            if greenRange >= redRange, greenRange >= blueRange { return 1 }
            if redRange >= blueRange { return 0 }
            return 2
        }
    }

    /// Opaque sRGB frame for the GIF quantizer (same role as 0.4.0 `gifReadyImage`).
    static func prepare(_ image: CGImage, maxEdge: Double) -> Prepared? {
        prepareScaled(
            sourceWidth: image.width,
            sourceHeight: image.height,
            maxEdge: maxEdge
        ) { context, width, height in
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    static func prepare(
        _ pixelBuffer: CVPixelBuffer,
        maxEdge: Double,
        selectionWidth: Double,
        selectionHeight: Double,
        pulses: [(ScreenRecordClickPulse, Double)],
        keys: [(ScreenRecordKeyChip, Double)],
        accent: ScreenRecordAccent
    ) -> Prepared? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            return nil
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let srcWidth = CVPixelBufferGetWidth(pixelBuffer)
        let srcHeight = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard srcWidth > 0, srcHeight > 0, bytesPerRow > 0,
              let base = CVPixelBufferGetBaseAddress(pixelBuffer),
              let provider = CGDataProvider(
                dataInfo: nil,
                data: base,
                size: bytesPerRow * srcHeight,
                releaseData: { _, _, _ in }
              ),
              let sourceImage = CGImage(
                width: srcWidth,
                height: srcHeight,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: deviceRGBColorSpace,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }

        return prepareScaled(
            sourceWidth: srcWidth,
            sourceHeight: srcHeight,
            maxEdge: maxEdge
        ) { context, width, height in
            context.draw(sourceImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            if !pulses.isEmpty || !keys.isEmpty {
                ScreenRecordCompositor.drawOverlays(
                    in: context,
                    width: width,
                    height: height,
                    selectionWidthPoints: selectionWidth,
                    selectionHeightPoints: selectionHeight,
                    pulses: pulses,
                    keys: keys,
                    accent: accent
                )
            }
        }
    }

    private static func prepareScaled(
        sourceWidth: Int,
        sourceHeight: Int,
        maxEdge: Double,
        draw: (CGContext, Int, Int) -> Void
    ) -> Prepared? {
        let fit = ScreenRecordExportScale.fit(
            width: Double(sourceWidth),
            height: Double(sourceHeight),
            maxEdge: maxEdge
        )
        let width = max(1, fit.width)
        let height = max(1, fit.height)
        // Opaque RGB prevents transparent edge colors from entering the GIF palette.
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue
            | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGBColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        // Avoid adding high-quality filter ringing before reducing the frame to 256 colors.
        let oneToOne = sourceWidth == width && sourceHeight == height
        context.interpolationQuality = oneToOne ? .none : .medium
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context, width, height)
        // 直接拷出位图上下文的像素，省掉 makeImage 再经 dataProvider 复制的一整帧。
        guard let base = context.data else { return nil }
        let bpr = context.bytesPerRow
        return Prepared(
            width: width,
            height: height,
            bytesPerRow: bpr,
            bitmapInfo: context.bitmapInfo.rawValue,
            pixelData: Data(bytes: base, count: bpr * height)
        )
    }

    static func loadPrepared(from frame: ScreenRecordFrameFile) -> Prepared? {
        let ext = frame.url.pathExtension.lowercased()
        if ext == "raw" {
            guard let data = try? Data(contentsOf: frame.url, options: [.mappedIfSafe]),
                  frame.width > 0,
                  frame.height > 0,
                  frame.bytesPerRow > 0,
                  frame.bytesPerRow >= frame.width * 4,
                  frame.height <= data.count / frame.bytesPerRow else {
                return nil
            }
            return Prepared(
                width: frame.width,
                height: frame.height,
                bytesPerRow: frame.bytesPerRow,
                bitmapInfo: frame.bitmapInfo != 0
                    ? frame.bitmapInfo
                    : CGImageAlphaInfo.noneSkipLast.rawValue,
                pixelData: data
            )
        }
        // Legacy PNG spool: force opaque sRGB again before GIF encode.
        guard let source = CGImageSourceCreateWithURL(frame.url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return prepare(image, maxEdge: ScreenRecordSettings.gifMaxEdge)
    }

    /// Builds one adaptive palette for the complete recording. Identical RGB input therefore
    /// always maps to the same index, regardless of motion elsewhere in a frame. This removes
    /// the frame-relative error diffusion that looks like moving water stains in screen GIFs.
    /// Per-pixel hot path: bundles are built for size, so this one function stays optimized for speed.
    @_optimize(speed)
    static func makeStablePalette(
        for frames: [ScreenRecordFrameFile],
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) throws -> StablePalette {
        guard !frames.isEmpty else { throw PixelError.paletteFailed }
        let estimatedPixels = frames.reduce(Int64(0)) { total, frame in
            let width = max(frame.width, 800)
            let height = max(frame.height, 450)
            return total + Int64(width) * Int64(height)
        }
        let targetSamples = 500_000.0
        let sampleStride = max(
            1,
            Int(ceil(sqrt(Double(estimatedPixels) / targetSamples)))
        )
        var histogram: [UInt32: UInt32] = [:]
        histogram.reserveCapacity(Int(min(targetSamples, Double(estimatedPixels))))

        for (frameIndex, frame) in frames.enumerated() {
            try Task.checkCancellation()
            guard let prepared = loadPrepared(from: frame),
                  prepared.width > 0,
                  prepared.height > 0,
                  prepared.bytesPerRow >= prepared.width * 4,
                  prepared.height <= prepared.pixelData.count / prepared.bytesPerRow else {
                throw PixelError.invalidFrame
            }
            prepared.pixelData.withUnsafeBytes { rawBuffer in
                guard let source = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return
                }
                let yOffset = frameIndex % sampleStride
                for y in stride(from: yOffset, to: prepared.height, by: sampleStride) {
                    let xOffset = (frameIndex * 7 + y) % sampleStride
                    let row = source.advanced(by: y * prepared.bytesPerRow)
                    for x in stride(from: xOffset, to: prepared.width, by: sampleStride) {
                        let pixel = row.advanced(by: x * 4)
                        let key = UInt32(pixel[0]) << 16
                            | UInt32(pixel[1]) << 8
                            | UInt32(pixel[2])
                        let count = histogram[key, default: 0]
                        if count < UInt32.max {
                            histogram[key] = count + 1
                        }
                    }
                }
            }
            onProgress(Double(frameIndex + 1) / Double(frames.count))
        }

        let colors = histogram.map { key, count in
            HistogramColor(
                key: Int(key),
                red: Int((key >> 16) & 0xFF),
                green: Int((key >> 8) & 0xFF),
                blue: Int(key & 0xFF),
                count: UInt64(count)
            )
        }
        guard !colors.isEmpty else { throw PixelError.paletteFailed }

        var boxes = [HistogramBox(colors: colors)]
        while boxes.count < 256 {
            var candidateIndex: Int?
            for index in boxes.indices where boxes[index].colors.count > 1 {
                guard let current = candidateIndex else {
                    candidateIndex = index
                    continue
                }
                if boxes[index].score > boxes[current].score {
                    candidateIndex = index
                }
            }
            guard let candidateIndex else { break }
            let box = boxes.remove(at: candidateIndex)
            let channel = box.splitChannel
            let sorted = box.colors.sorted { left, right in
                let leftValue = channel == 0 ? left.red : (channel == 1 ? left.green : left.blue)
                let rightValue = channel == 0 ? right.red : (channel == 1 ? right.green : right.blue)
                return leftValue == rightValue ? left.key < right.key : leftValue < rightValue
            }
            let midpoint = max(UInt64(1), box.totalCount / 2)
            var cumulative: UInt64 = 0
            var splitIndex = 1
            for index in 0..<(sorted.count - 1) {
                cumulative += sorted[index].count
                splitIndex = index + 1
                if cumulative >= midpoint { break }
            }
            boxes.append(HistogramBox(colors: Array(sorted[..<splitIndex])))
            boxes.append(HistogramBox(colors: Array(sorted[splitIndex...])))
        }

        var paletteColors: [(red: Int, green: Int, blue: Int)] = boxes.map { box in
            let divisor = max(UInt64(1), box.totalCount)
            let red = box.colors.reduce(UInt64(0)) { $0 + UInt64($1.red) * $1.count } / divisor
            let green = box.colors.reduce(UInt64(0)) { $0 + UInt64($1.green) * $1.count } / divisor
            let blue = box.colors.reduce(UInt64(0)) { $0 + UInt64($1.blue) * $1.count } / divisor
            return (Int(red), Int(green), Int(blue))
        }
        if paletteColors.count == 1 {
            paletteColors.append(paletteColors[0])
        }
        guard paletteColors.count <= 256 else { throw PixelError.paletteFailed }

        let colorTable = paletteColors.flatMap { color in
            [UInt8(color.red), UInt8(color.green), UInt8(color.blue)]
        }
        return StablePalette(colorTable: colorTable)
    }

    static func makeIndexedCGImage(
        _ prepared: Prepared,
        mapper: inout ColorMapper
    ) throws -> CGImage? {
        guard prepared.width > 0,
              prepared.height > 0,
              prepared.bytesPerRow >= prepared.width * 4,
              prepared.height <= prepared.pixelData.count / prepared.bytesPerRow,
              (2...256).contains(mapper.palette.colorCount) else {
            throw PixelError.invalidFrame
        }
        guard prepared.width <= Int.max / prepared.height else {
            throw PixelError.invalidFrame
        }
        var indices = Data(count: prepared.width * prepared.height)
        try prepared.pixelData.withUnsafeBytes { sourceBuffer in
            try indices.withUnsafeMutableBytes { destinationBuffer in
                guard let source = sourceBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let destination = destinationBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    throw PixelError.invalidFrame
                }
                for y in 0..<prepared.height {
                    if y.isMultiple(of: 32) { try Task.checkCancellation() }
                    let row = source.advanced(by: y * prepared.bytesPerRow)
                    let outputRow = destination.advanced(by: y * prepared.width)
                    for x in 0..<prepared.width {
                        let pixel = row.advanced(by: x * 4)
                        // Fixed screen-space dithering smooths palette contours without letting
                        // motion elsewhere in the frame move the dither pattern like a ripple.
                        let threshold = orderedDither8x8[(y & 7) * 8 + (x & 7)]
                        let offset = threshold * 7 / 64 - 3
                        outputRow[x] = mapper.index(
                            red: UInt8(clamping: Int(pixel[0]) + offset),
                            green: UInt8(clamping: Int(pixel[1]) + offset),
                            blue: UInt8(clamping: Int(pixel[2]) + offset)
                        )
                    }
                }
            }
        }

        guard let indexedSpace = mapper.palette.colorTable.withUnsafeBytes({ bytes -> CGColorSpace? in
            guard let baseAddress = bytes.baseAddress else { return nil }
            return CGColorSpace(
                indexedBaseSpace: sRGBColorSpace,
                last: mapper.palette.colorCount - 1,
                colorTable: baseAddress
            )
        }),
        let provider = CGDataProvider(data: indices as CFData) else {
            return nil
        }
        return CGImage(
            width: prepared.width,
            height: prepared.height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: prepared.width,
            space: indexedSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
