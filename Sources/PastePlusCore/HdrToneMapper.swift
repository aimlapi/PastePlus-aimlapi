import Foundation

/// Pure portable HDR-to-sRGB perceptual knee tone mapper matching PastePlus Windows (`HdrToneMapper.cs`).
///
/// Pipeline:
/// 1. Sanitize NaN / negative / +Inf inputs and anti-normalize by `sdrHeadroomScale`.
/// 2. Keep the SDR band `[0, knee]` strictly 1:1 linear with zero hue or saturation shift.
/// 3. Apply peak-preserving C1-smooth Reinhard shoulder compression above `knee` toward `1.0`.
/// 4. Encode via exact IEC 61966-2-1 sRGB OETF and quantize to 8-bit sRGB `[0, 255]`.
///
/// Channels are handled independently of their primaries: macOS feeds linear Display P3, which shares the
/// sRGB transfer curve. The shoulder also dims SDR white (1.0 -> 243), so callers only tone-map frames that
/// `shouldToneMap` accepts and keep a plain 8-bit capture for everything else.
public enum HdrToneMapper {
    public static let defaultSdrHeadroomScale: Double = 1.0
    public static let defaultKnee: Float = 0.80
    /// A channel counts as an HDR highlight only above this multiple of SDR white. Colour conversion can
    /// leave SDR white a half-float step above 1.0, and anything within 1 % clips to the same 8-bit white.
    public static let highlightThresholdScale: Float = 1.01
    /// Share of the frame that highlights must cover before compressing them is worth dimming every
    /// SDR pixel; a few stray bright pixels are clipped instead.
    public static let minimumHighlightFraction: Double = 0.001

    /// Computes inverse SDR headroom scale `1 / max(sdrHeadroomScale, 1.0)`.
    @inline(__always)
    public static func computeInverseSdrScale(sdrHeadroomScale: Double = defaultSdrHeadroomScale) -> Float {
        guard sdrHeadroomScale.isFinite, sdrHeadroomScale > 1.0 else {
            return 1.0
        }
        return Float(1.0 / sdrHeadroomScale)
    }

    /// Exact IEC 61966-2-1 sRGB OETF (`linear [0, 1]` -> `sRGB [0, 1]`).
    @inline(__always)
    public static func linearToSrgb(_ linear: Float) -> Float {
        if linear.isNaN || linear <= 0 { return 0 }
        if linear >= 1 { return 1 }
        return linear <= 0.0031308
            ? linear * 12.92
            : 1.055 * powf(linear, 1.0 / 2.4) - 0.055
    }

    /// Tone-maps a single linear RGB pixel into 8-bit sRGB `(r, g, b)`.
    @inline(__always)
    public static func toneMapPixel(
        r rawR: Float,
        g rawG: Float,
        b rawB: Float,
        sdrHeadroomScale: Double = defaultSdrHeadroomScale,
        knee: Float = defaultKnee
    ) -> (r: UInt8, g: UInt8, b: UInt8) {
        let invSdrScale = computeInverseSdrScale(sdrHeadroomScale: sdrHeadroomScale)
        let clampedKnee = clampKnee(knee)
        return toneMapPixelCore(
            rawR: rawR,
            rawG: rawG,
            rawB: rawB,
            invSdrScale: invSdrScale,
            knee: clampedKnee
        )
    }

    private struct SrgbQuantizeTables: Sendable {
        let thresholds: [Float]
        let lowerBoundLUT: [UInt8]
    }

    private struct RawBufferPointers: @unchecked Sendable {
        let srcBase: UnsafeRawPointer
        let dstBase: UnsafeMutableRawPointer
    }

    private struct HighlightScanPointers: @unchecked Sendable {
        let srcBase: UnsafeRawPointer
        let bandCounts: UnsafeMutablePointer<Int>
    }

    private static let parallelPixelThreshold = 65_536
    private static let minRowsPerBand = 64

    private static let srgbTables: SrgbQuantizeTables = {
        var thresholds = [Float](repeating: 1.0, count: 255)
        for q in 0..<255 {
            let y = (Float(q) + 0.5) / 255.0
            var candidate: Float = y <= 0.04045
                ? (y / 12.92)
                : powf((y + 0.055) / 1.055, 2.4)
            candidate = min(max(candidate, 0), 1)
            let target = UInt8(q + 1)
            while candidate < 1 && quantizeSrgbExact(candidate) < target {
                candidate = candidate.nextUp
            }
            while candidate > 0 && quantizeSrgbExact(candidate.nextDown) >= target {
                candidate = candidate.nextDown
            }
            thresholds[q] = candidate
        }

        var lowerBoundLUT = [UInt8](repeating: 0, count: 4096)
        for idx in 0..<4096 {
            let x = (Float(idx) / 4095.0).nextDown.nextDown
            lowerBoundLUT[idx] = quantizeSrgbExact(max(0, x))
        }

        return SrgbQuantizeTables(thresholds: thresholds, lowerBoundLUT: lowerBoundLUT)
    }()

    private static let halfToSrgbLUT: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 65_536)
        for bits in 0..<65_536 {
            let linear = sanitizeChannel(floatFromHalfBits(UInt16(bits)))
            table[bits] = quantizeSrgbExact(linear)
        }
        return table
    }()

    /// Converts a strided RGBA16F (IEEE 754 half-float, 8 bytes/pixel) buffer to RGBA8 (4 bytes/pixel, A = 255).
    public static func convertRGBA16FToRGBA8(
        source: UnsafeRawBufferPointer,
        sourceBytesPerRow: Int,
        destination: UnsafeMutableRawBufferPointer,
        destinationBytesPerRow: Int,
        width: Int,
        height: Int,
        sdrHeadroomScale: Double = defaultSdrHeadroomScale,
        knee: Float = defaultKnee
    ) -> Bool {
        guard width > 0, height > 0 else { return false }
        let minSrcStride = width * 8
        let minDstStride = width * 4
        guard sourceBytesPerRow >= minSrcStride,
              destinationBytesPerRow >= minDstStride,
              let srcBase = source.baseAddress,
              let dstBase = destination.baseAddress else {
            return false
        }
        let requiredSrcBytes = (height - 1) * sourceBytesPerRow + minSrcStride
        let requiredDstBytes = (height - 1) * destinationBytesPerRow + minDstStride
        guard source.count >= requiredSrcBytes, destination.count >= requiredDstBytes else {
            return false
        }

        let invSdrScale = computeInverseSdrScale(sdrHeadroomScale: sdrHeadroomScale)
        let clampedKnee = clampKnee(knee)
        let useDirectHalfLUT = (invSdrScale == 1.0)
        var kneeHalfBitsCandidate = halfBitsFromFloat(clampedKnee)
        while kneeHalfBitsCandidate > 0 && floatFromHalfBits(kneeHalfBitsCandidate) > clampedKnee {
            kneeHalfBitsCandidate -= 1
        }
        let kneeHalfBits = kneeHalfBitsCandidate
        let pointers = RawBufferPointers(srcBase: srcBase, dstBase: dstBase)

        let bandCount = parallelBandCount(width: width, height: height)
        if bandCount <= 1 {
            convertRGBA16FRows(
                pointers: pointers,
                sourceBytesPerRow: sourceBytesPerRow,
                destinationBytesPerRow: destinationBytesPerRow,
                width: width,
                rowStart: 0,
                rowEnd: height,
                invSdrScale: invSdrScale,
                clampedKnee: clampedKnee,
                useDirectHalfLUT: useDirectHalfLUT,
                kneeHalfBits: kneeHalfBits
            )
            return true
        }

        let rowsPerBand = (height + bandCount - 1) / bandCount
        DispatchQueue.concurrentPerform(iterations: bandCount) { band in
            let rowStart = band * rowsPerBand
            let rowEnd = min(height, rowStart + rowsPerBand)
            guard rowStart < rowEnd else { return }
            convertRGBA16FRows(
                pointers: pointers,
                sourceBytesPerRow: sourceBytesPerRow,
                destinationBytesPerRow: destinationBytesPerRow,
                width: width,
                rowStart: rowStart,
                rowEnd: rowEnd,
                invSdrScale: invSdrScale,
                clampedKnee: clampedKnee,
                useDirectHalfLUT: useDirectHalfLUT,
                kneeHalfBits: kneeHalfBits
            )
        }
        return true
    }

    /// Converts a tightly packed or strided RGBA32F (4 floats/pixel) buffer to RGBA8 (A = 255).
    public static func convertRGBAFloatToRGBA8(
        source: UnsafeRawBufferPointer,
        sourceBytesPerRow: Int,
        destination: UnsafeMutableRawBufferPointer,
        destinationBytesPerRow: Int,
        width: Int,
        height: Int,
        sdrHeadroomScale: Double = defaultSdrHeadroomScale,
        knee: Float = defaultKnee
    ) -> Bool {
        guard width > 0, height > 0 else { return false }
        let minSrcStride = width * 16
        let minDstStride = width * 4
        guard sourceBytesPerRow >= minSrcStride,
              destinationBytesPerRow >= minDstStride,
              let srcBase = source.baseAddress,
              let dstBase = destination.baseAddress else {
            return false
        }
        let requiredSrcBytes = (height - 1) * sourceBytesPerRow + minSrcStride
        let requiredDstBytes = (height - 1) * destinationBytesPerRow + minDstStride
        guard source.count >= requiredSrcBytes, destination.count >= requiredDstBytes else {
            return false
        }

        let invSdrScale = computeInverseSdrScale(sdrHeadroomScale: sdrHeadroomScale)
        let clampedKnee = clampKnee(knee)
        let pointers = RawBufferPointers(srcBase: srcBase, dstBase: dstBase)

        let bandCount = parallelBandCount(width: width, height: height)
        if bandCount <= 1 {
            convertRGBAFloatRows(
                pointers: pointers,
                sourceBytesPerRow: sourceBytesPerRow,
                destinationBytesPerRow: destinationBytesPerRow,
                width: width,
                rowStart: 0,
                rowEnd: height,
                invSdrScale: invSdrScale,
                clampedKnee: clampedKnee
            )
            return true
        }

        let rowsPerBand = (height + bandCount - 1) / bandCount
        DispatchQueue.concurrentPerform(iterations: bandCount) { band in
            let rowStart = band * rowsPerBand
            let rowEnd = min(height, rowStart + rowsPerBand)
            guard rowStart < rowEnd else { return }
            convertRGBAFloatRows(
                pointers: pointers,
                sourceBytesPerRow: sourceBytesPerRow,
                destinationBytesPerRow: destinationBytesPerRow,
                width: width,
                rowStart: rowStart,
                rowEnd: rowEnd,
                invSdrScale: invSdrScale,
                clampedKnee: clampedKnee
            )
        }
        return true
    }

    /// Counts pixels of a strided RGBA16F buffer whose brightest colour channel exceeds
    /// `highlightThresholdScale` times SDR white. Alpha, NaN and negative channels never count.
    /// Returns `nil` when the buffer is too small for the given geometry.
    public static func countHighlightPixelsRGBA16F(
        source: UnsafeRawBufferPointer,
        sourceBytesPerRow: Int,
        width: Int,
        height: Int,
        sdrHeadroomScale: Double = defaultSdrHeadroomScale
    ) -> Int? {
        guard width > 0, height > 0 else { return nil }
        let minSrcStride = width * 8
        guard sourceBytesPerRow >= minSrcStride, let srcBase = source.baseAddress else {
            return nil
        }
        let requiredSrcBytes = (height - 1) * sourceBytesPerRow + minSrcStride
        guard source.count >= requiredSrcBytes else { return nil }

        let sdrWhite = 1.0 / computeInverseSdrScale(sdrHeadroomScale: sdrHeadroomScale)
        let threshold = sdrWhite * highlightThresholdScale
        var thresholdBits = halfBitsFromFloat(threshold)
        while thresholdBits > 0 && floatFromHalfBits(thresholdBits) > threshold {
            thresholdBits -= 1
        }
        // Non-negative half floats sort like their bit patterns, so "value > threshold" is
        // "bits in (thresholdBits, +Inf]"; sign-bit and NaN patterns all fall above +Inf (0x7C00).
        let firstHighlightBits = thresholdBits &+ 1
        let highlightBitsSpan = 0x7C00 &- thresholdBits

        let bandCount = parallelBandCount(width: width, height: height)
        if bandCount <= 1 {
            return countHighlightRows(
                srcBase: srcBase,
                sourceBytesPerRow: sourceBytesPerRow,
                width: width,
                rowStart: 0,
                rowEnd: height,
                firstHighlightBits: firstHighlightBits,
                highlightBitsSpan: highlightBitsSpan
            )
        }

        let bandCounts = UnsafeMutablePointer<Int>.allocate(capacity: bandCount)
        bandCounts.initialize(repeating: 0, count: bandCount)
        defer { bandCounts.deallocate() }
        let pointers = HighlightScanPointers(srcBase: srcBase, bandCounts: bandCounts)
        let rowsPerBand = (height + bandCount - 1) / bandCount
        DispatchQueue.concurrentPerform(iterations: bandCount) { band in
            let rowStart = band * rowsPerBand
            let rowEnd = min(height, rowStart + rowsPerBand)
            guard rowStart < rowEnd else { return }
            pointers.bandCounts[band] = countHighlightRows(
                srcBase: pointers.srcBase,
                sourceBytesPerRow: sourceBytesPerRow,
                width: width,
                rowStart: rowStart,
                rowEnd: rowEnd,
                firstHighlightBits: firstHighlightBits,
                highlightBitsSpan: highlightBitsSpan
            )
        }
        var total = 0
        for band in 0..<bandCount {
            total += bandCounts[band]
        }
        return total
    }

    /// Whether a frame holds enough HDR highlights for tone mapping to beat a plain 8-bit capture.
    public static func shouldToneMap(highlightPixelCount: Int, width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, highlightPixelCount > 0 else { return false }
        let minimum = max(1, (Double(width) * Double(height) * minimumHighlightFraction).rounded(.up))
        return Double(highlightPixelCount) >= minimum
    }

    private static func countHighlightRows(
        srcBase: UnsafeRawPointer,
        sourceBytesPerRow: Int,
        width: Int,
        rowStart: Int,
        rowEnd: Int,
        firstHighlightBits: UInt16,
        highlightBitsSpan: UInt16
    ) -> Int {
        var count = 0
        for row in rowStart..<rowEnd {
            let srcRow = srcBase.advanced(by: row * sourceBytesPerRow)
                .assumingMemoryBound(to: UInt16.self)
            var idx = 0
            for _ in 0..<width {
                let r = srcRow[idx] &- firstHighlightBits
                let g = srcRow[idx + 1] &- firstHighlightBits
                let b = srcRow[idx + 2] &- firstHighlightBits
                if min(r, min(g, b)) < highlightBitsSpan {
                    count += 1
                }
                idx += 4
            }
        }
        return count
    }

    private static func parallelBandCount(width: Int, height: Int) -> Int {
        guard width * height >= parallelPixelThreshold, height >= minRowsPerBand else {
            return 1
        }
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        return min(cores, max(1, height / minRowsPerBand))
    }

    private static func convertRGBA16FRows(
        pointers: RawBufferPointers,
        sourceBytesPerRow: Int,
        destinationBytesPerRow: Int,
        width: Int,
        rowStart: Int,
        rowEnd: Int,
        invSdrScale: Float,
        clampedKnee: Float,
        useDirectHalfLUT: Bool,
        kneeHalfBits: UInt16
    ) {
        let tables = srgbTables
        halfToSrgbLUT.withUnsafeBufferPointer { halfLUT in
            tables.thresholds.withUnsafeBufferPointer { thresholdsPtr in
                tables.lowerBoundLUT.withUnsafeBufferPointer { lowerLUTPtr in
                    guard let halfBase = halfLUT.baseAddress,
                          let threshBase = thresholdsPtr.baseAddress,
                          let lowerBase = lowerLUTPtr.baseAddress else {
                        return
                    }
                    for row in rowStart..<rowEnd {
                        let srcRow = pointers.srcBase.advanced(by: row * sourceBytesPerRow)
                            .assumingMemoryBound(to: UInt16.self)
                        let dstRow = pointers.dstBase.advanced(by: row * destinationBytesPerRow)
                            .assumingMemoryBound(to: UInt8.self)

                        var srcIdx = 0
                        var dstIdx = 0
                        for _ in 0..<width {
                            let rBits = srcRow[srcIdx]
                            let gBits = srcRow[srcIdx + 1]
                            let bBits = srcRow[srcIdx + 2]
                            if useDirectHalfLUT
                                && rBits <= kneeHalfBits
                                && gBits <= kneeHalfBits
                                && bBits <= kneeHalfBits {
                                dstRow[dstIdx] = halfBase[Int(rBits)]
                                dstRow[dstIdx + 1] = halfBase[Int(gBits)]
                                dstRow[dstIdx + 2] = halfBase[Int(bBits)]
                                dstRow[dstIdx + 3] = 255
                            } else {
                                let mapped = toneMapPixelCoreFast(
                                    rawR: fastFloatFromHalfBits(rBits),
                                    rawG: fastFloatFromHalfBits(gBits),
                                    rawB: fastFloatFromHalfBits(bBits),
                                    invSdrScale: invSdrScale,
                                    knee: clampedKnee,
                                    thresholds: threshBase,
                                    lowerBoundLUT: lowerBase
                                )
                                dstRow[dstIdx] = mapped.r
                                dstRow[dstIdx + 1] = mapped.g
                                dstRow[dstIdx + 2] = mapped.b
                                dstRow[dstIdx + 3] = 255
                            }
                            srcIdx += 4
                            dstIdx += 4
                        }
                    }
                }
            }
        }
    }

    private static func convertRGBAFloatRows(
        pointers: RawBufferPointers,
        sourceBytesPerRow: Int,
        destinationBytesPerRow: Int,
        width: Int,
        rowStart: Int,
        rowEnd: Int,
        invSdrScale: Float,
        clampedKnee: Float
    ) {
        let tables = srgbTables
        tables.thresholds.withUnsafeBufferPointer { thresholdsPtr in
            tables.lowerBoundLUT.withUnsafeBufferPointer { lowerLUTPtr in
                guard let threshBase = thresholdsPtr.baseAddress,
                      let lowerBase = lowerLUTPtr.baseAddress else {
                    return
                }
                for row in rowStart..<rowEnd {
                    let srcRow = pointers.srcBase.advanced(by: row * sourceBytesPerRow)
                        .assumingMemoryBound(to: Float.self)
                    let dstRow = pointers.dstBase.advanced(by: row * destinationBytesPerRow)
                        .assumingMemoryBound(to: UInt8.self)

                    var srcIdx = 0
                    var dstIdx = 0
                    for _ in 0..<width {
                        let mapped = toneMapPixelCoreFast(
                            rawR: srcRow[srcIdx],
                            rawG: srcRow[srcIdx + 1],
                            rawB: srcRow[srcIdx + 2],
                            invSdrScale: invSdrScale,
                            knee: clampedKnee,
                            thresholds: threshBase,
                            lowerBoundLUT: lowerBase
                        )
                        dstRow[dstIdx] = mapped.r
                        dstRow[dstIdx + 1] = mapped.g
                        dstRow[dstIdx + 2] = mapped.b
                        dstRow[dstIdx + 3] = 255
                        srcIdx += 4
                        dstIdx += 4
                    }
                }
            }
        }
    }

    @inline(__always)
    private static func fastFloatFromHalfBits(_ bits: UInt16) -> Float {
        #if arch(arm64)
        return Float(Float16(bitPattern: bits))
        #else
        return floatFromHalfBits(bits)
        #endif
    }

    /// Portable IEEE-754 binary16 (`UInt16`) -> `Float` decoder (works on both arm64 and x86_64).
    @inline(__always)
    public static func floatFromHalfBits(_ bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exp = UInt32((bits >> 10) & 0x1F)
        let mant = UInt32(bits & 0x03FF)

        let f32Bits: UInt32
        if exp == 0 {
            if mant == 0 {
                f32Bits = sign
            } else {
                // Subnormal binary16 -> normalized float32.
                var m = mant
                var e: UInt32 = 127 - 15 + 1
                while (m & 0x0400) == 0 {
                    m <<= 1
                    e -= 1
                }
                m &= 0x03FF
                f32Bits = sign | (e << 23) | (m << 13)
            }
        } else if exp == 0x1F {
            // Inf or NaN.
            f32Bits = sign | 0x7F80_0000 | (mant << 13)
        } else {
            f32Bits = sign | ((exp + (127 - 15)) << 23) | (mant << 13)
        }
        return Float(bitPattern: f32Bits)
    }

    /// Portable `Float` -> IEEE-754 binary16 (`UInt16`) encoder (useful for tests & buffers).
    @inline(__always)
    public static func halfBitsFromFloat(_ value: Float) -> UInt16 {
        let f32 = value.bitPattern
        let sign = UInt16((f32 >> 16) & 0x8000)
        let exp = Int((f32 >> 23) & 0xFF)
        let mant = f32 & 0x007F_FFFF

        if exp == 0xFF {
            if mant == 0 {
                return sign | 0x7C00
            }
            return sign | 0x7E00 | UInt16(truncatingIfNeeded: mant >> 13)
        }
        let halfExp = exp - 127 + 15
        if halfExp >= 0x1F {
            return sign | 0x7C00
        }
        if halfExp <= 0 {
            if halfExp < -10 {
                return sign
            }
            let shifted = (mant | 0x0080_0000) >> (14 - halfExp)
            return sign | UInt16(shifted)
        }
        return sign | UInt16(halfExp << 10) | UInt16(mant >> 13)
    }

    @inline(__always)
    private static func toneMapPixelCore(
        rawR: Float,
        rawG: Float,
        rawB: Float,
        invSdrScale: Float,
        knee: Float
    ) -> (r: UInt8, g: UInt8, b: UInt8) {
        var r = sanitizeChannel(rawR) * invSdrScale
        var g = sanitizeChannel(rawG) * invSdrScale
        var b = sanitizeChannel(rawB) * invSdrScale

        let peak = max(r, max(g, b))
        if peak > knee {
            let headroom = 1.0 - knee
            let excess = peak - knee
            let compressedPeak = knee + headroom * (excess / (excess + headroom))
            let scale = compressedPeak / peak
            r *= scale
            g *= scale
            b *= scale
        }

        return (quantizeSrgbExact(r), quantizeSrgbExact(g), quantizeSrgbExact(b))
    }

    @inline(__always)
    private static func toneMapPixelCoreFast(
        rawR: Float,
        rawG: Float,
        rawB: Float,
        invSdrScale: Float,
        knee: Float,
        thresholds: UnsafePointer<Float>,
        lowerBoundLUT: UnsafePointer<UInt8>
    ) -> (r: UInt8, g: UInt8, b: UInt8) {
        var r = sanitizeChannel(rawR) * invSdrScale
        var g = sanitizeChannel(rawG) * invSdrScale
        var b = sanitizeChannel(rawB) * invSdrScale

        let peak = max(r, max(g, b))
        if peak > knee {
            let headroom = 1.0 - knee
            let excess = peak - knee
            let compressedPeak = knee + headroom * (excess / (excess + headroom))
            let scale = compressedPeak / peak
            r *= scale
            g *= scale
            b *= scale
        }

        return (
            quantizeSrgbFast(r, thresholds: thresholds, lowerBoundLUT: lowerBoundLUT),
            quantizeSrgbFast(g, thresholds: thresholds, lowerBoundLUT: lowerBoundLUT),
            quantizeSrgbFast(b, thresholds: thresholds, lowerBoundLUT: lowerBoundLUT)
        )
    }

    @inline(__always)
    private static func sanitizeChannel(_ value: Float) -> Float {
        if value.isNaN || value <= 0 { return 0 }
        if value == .infinity { return 65504 }
        return value
    }

    @inline(__always)
    private static func quantizeSrgbExact(_ linear: Float) -> UInt8 {
        let srgb = linearToSrgb(linear)
        let scaled = Int(srgb * 255.0 + 0.5)
        return UInt8(min(max(scaled, 0), 255))
    }

    @inline(__always)
    private static func quantizeSrgbFast(
        _ linear: Float,
        thresholds: UnsafePointer<Float>,
        lowerBoundLUT: UnsafePointer<UInt8>
    ) -> UInt8 {
        if linear.isNaN || linear <= 0 { return 0 }
        if linear >= 1 { return 255 }
        if linear <= 0.0031308 {
            let scaled = Int((linear * 12.92) * 255.0 + 0.5)
            return UInt8(min(max(scaled, 0), 255))
        }
        let idx = min(4095, max(0, Int(linear * 4095.0)))
        var q = Int(lowerBoundLUT[idx])
        while q < 255 && linear >= thresholds[q] {
            q += 1
        }
        while q > 0 && linear < thresholds[q - 1] {
            q -= 1
        }
        return UInt8(q)
    }

    private static func clampKnee(_ knee: Float) -> Float {
        guard knee.isFinite else { return defaultKnee }
        return min(max(knee, 0.01), 0.999)
    }
}
