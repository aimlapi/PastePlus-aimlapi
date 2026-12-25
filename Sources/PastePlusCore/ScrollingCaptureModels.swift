import Foundation

// MARK: - Policy

/// Tunables for scrolling long-capture. Pure data — no AppKit.
public enum ScrollingCapturePolicy: Sendable {
    /// Sample rate for SCStream / strip evaluation.
    public static let targetFPS: Int = 30
    public static let maxStrips: Int = 512
    public static let maxOutputHeight: Int = 16_384
    /// Width used when building multi-column row features.
    public static let featureDownsampleWidth: Int = 96
    /// Minimum novel rows as fraction of strip height (real progress).
    public static let minNovelFraction: Double = 0.01
    /// Maximum novel fraction — keep ≥ (1 - max) overlap so frames stay chainable.
    public static let maxNovelFraction: Double = 0.84
    /// Mean abs error on row features (0…255 scale) for a trusted match.
    public static let maxRowFeatureError: Double = 12
    /// Frames considered identical on row features.
    public static let identicalRowFeatureError: Double = 3.5
    /// Best shift must beat second-best by this margin (feature error units).
    public static let minPeakMargin: Double = 0.8
    /// Minimum overlap fraction of strip height.
    public static let minOverlapFraction: Double = 0.16
    /// How many vertical bands to sample per row (handles side-by-side chat bubbles).
    public static let featureBandCount: Int = 8
    /// Trusted strips meet at an exact content boundary; blending adjacent rows creates ghosting.
    public static let seamFeatherRows: Int = 0
}

// MARK: - Pixel buffer

/// Tight RGBA8888 bitmap used by the stitcher (row-major, 4 bytes/pixel).
public struct ScrollingCapturePixelBuffer: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    public init(width: Int, height: Int, rgba: [UInt8]) {
        precondition(width > 0 && height > 0)
        precondition(rgba.count >= width * height * 4)
        self.width = width
        self.height = height
        if rgba.count == width * height * 4 {
            self.rgba = rgba
        } else {
            self.rgba = Array(rgba.prefix(width * height * 4))
        }
    }

    public var bytesPerRow: Int { width * 4 }
}

// MARK: - Errors

public enum ScrollingCaptureStitchError: Error, Equatable, Sendable {
    case emptyInput
    case widthMismatch
}

// MARK: - Diff helpers

public enum ScrollingCaptureDiff {
    public static func areNearlyIdentical(
        _ a: ScrollingCapturePixelBuffer,
        _ b: ScrollingCapturePixelBuffer,
        threshold: Double = ScrollingCapturePolicy.identicalRowFeatureError
    ) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        // Prefer row-feature compare (faster + more scroll-aware).
        let fa = ScrollingCaptureRowFeatures.make(a)
        let fb = ScrollingCaptureRowFeatures.make(b)
        return fa.meanError(against: fb, shift: 0, length: a.height) <= threshold
    }

    /// Consecutive bottom rows that stay at the same viewport coordinates while content moves.
    /// Used to keep a fixed footer/input bar exactly once in the final long image.
    public static func stationaryBottomRowCount(
        _ previous: ScrollingCapturePixelBuffer,
        _ next: ScrollingCapturePixelBuffer,
        maximumFraction: Double = 0.25,
        rowErrorThreshold: Double = 2.5,
        minimumRows: Int = 4
    ) -> Int {
        guard previous.width == next.width, previous.height == next.height else { return 0 }
        let maximumRows = min(
            previous.height,
            max(0, Int((Double(previous.height) * maximumFraction).rounded(.down)))
        )
        guard maximumRows >= minimumRows else { return 0 }

        var count = 0
        for offset in 0..<maximumRows {
            let y = previous.height - 1 - offset
            var error = 0.0
            for x in 0..<previous.width {
                let index = (y * previous.width + x) * 4
                error += abs(Double(previous.rgba[index]) - Double(next.rgba[index]))
                error += abs(Double(previous.rgba[index + 1]) - Double(next.rgba[index + 1]))
                error += abs(Double(previous.rgba[index + 2]) - Double(next.rgba[index + 2]))
            }
            error /= Double(previous.width * 3)
            guard error <= rowErrorThreshold else { break }
            count += 1
        }
        guard count >= minimumRows else { return 0 }

        // A temporarily blank page margin can also compare equal. Only reserve a region that has
        // enough visual structure to behave like real fixed chrome (text, icons, borders, etc.).
        var minR = 255, minG = 255, minB = 255
        var maxR = 0, maxG = 0, maxB = 0
        for y in (previous.height - count)..<previous.height {
            for x in 0..<previous.width {
                let index = (y * previous.width + x) * 4
                let r = Int(previous.rgba[index])
                let g = Int(previous.rgba[index + 1])
                let b = Int(previous.rgba[index + 2])
                if r < minR { minR = r }; if r > maxR { maxR = r }
                if g < minG { minG = g }; if g > maxG { maxG = g }
                if b < minB { minB = b }; if b > maxB { maxB = b }
            }
        }
        let visualRange = max(maxR - minR, max(maxG - minG, maxB - minB))
        return visualRange >= 12 ? count : 0
    }
}

// MARK: - Row features (1D multi-band profiles)

/// Per-row multi-band luminance features for robust vertical alignment on UI content.
public struct ScrollingCaptureRowFeatures: Sendable {
    public let height: Int
    public let bands: Int
    /// `height * bands` values in 0…255.
    public let values: [Double]
    /// Per-row variance weight (0…1), down-weights blank/white rows.
    public let weights: [Double]

    public static func make(
        _ buffer: ScrollingCapturePixelBuffer,
        bands: Int = ScrollingCapturePolicy.featureBandCount
    ) -> ScrollingCaptureRowFeatures {
        let h = buffer.height
        let w = buffer.width
        let bandCount = max(2, bands)
        var values = [Double](repeating: 0, count: h * bandCount)
        var weights = [Double](repeating: 0, count: h)
        let bandW = max(1, w / bandCount)

        for y in 0..<h {
            let rowBase = y * w * 4
            var rowSum = 0.0
            var rowSumSq = 0.0
            var rowCount = 0.0
            for b in 0..<bandCount {
                let x0 = b * bandW
                let x1 = (b == bandCount - 1) ? w : min(w, x0 + bandW)
                var sum = 0.0
                var n = 0.0
                // Sample ~8 pixels per band.
                let step = max(1, (x1 - x0) / 8)
                var x = x0
                while x < x1 {
                    let i = rowBase + x * 4
                    let r = Double(buffer.rgba[i])
                    let g = Double(buffer.rgba[i + 1])
                    let bl = Double(buffer.rgba[i + 2])
                    let yv = 0.299 * r + 0.587 * g + 0.114 * bl
                    sum += yv
                    n += 1
                    rowSum += yv
                    rowSumSq += yv * yv
                    rowCount += 1
                    x += step
                }
                values[y * bandCount + b] = n > 0 ? sum / n : 0
            }
            if rowCount > 1 {
                let mean = rowSum / rowCount
                let variance = max(0, rowSumSq / rowCount - mean * mean)
                // Map variance → weight; near-blank rows get low weight.
                weights[y] = min(1, variance / 400)
            } else {
                weights[y] = 0
            }
        }
        return ScrollingCaptureRowFeatures(height: h, bands: bandCount, values: values, weights: weights)
    }

    /// Weighted mean abs error aligning `other[0..<length]` with `self[shift..<shift+length]`.
    public func meanError(against other: ScrollingCaptureRowFeatures, shift: Int, length: Int) -> Double {
        guard bands == other.bands,
              shift >= 0,
              length > 0,
              shift + length <= height,
              length <= other.height else {
            return 255
        }
        var sum = 0.0
        var wsum = 0.0
        for y in 0..<length {
            let w = max(weights[shift + y], other.weights[y])
            let weight = 0.15 + 0.85 * w // never fully zero
            let baseA = (shift + y) * bands
            let baseB = y * bands
            for b in 0..<bands {
                sum += weight * abs(values[baseA + b] - other.values[baseB + b])
                wsum += weight
            }
        }
        return wsum > 0 ? sum / wsum : 255
    }
}

// MARK: - Alignment

public enum ScrollingCaptureAlignment: Equatable, Sendable {
    case identical
    case contained
    case extendDown(novelRows: Int)
    case extendUp(novelRows: Int)
    case unmatched
}

public enum ScrollingCaptureOverlap {
    /// Align `next` against `canvas` using variance-weighted multi-band row features.
    public static func align(
        canvas: ScrollingCapturePixelBuffer,
        next: ScrollingCapturePixelBuffer,
        maxFeatureError: Double = ScrollingCapturePolicy.maxRowFeatureError,
        minNovelFraction: Double = ScrollingCapturePolicy.minNovelFraction,
        maxNovelFraction: Double = ScrollingCapturePolicy.maxNovelFraction,
        minPeakMargin: Double = ScrollingCapturePolicy.minPeakMargin,
        minOverlapFraction: Double = ScrollingCapturePolicy.minOverlapFraction
    ) -> ScrollingCaptureAlignment {
        guard canvas.width == next.width, canvas.height > 8, next.height > 8 else {
            return .unmatched
        }

        let featCanvas = ScrollingCaptureRowFeatures.make(canvas)
        let featNext = ScrollingCaptureRowFeatures.make(next)
        return alignFeatures(
            canvas: featCanvas,
            next: featNext,
            canvasHeight: canvas.height,
            nextHeight: next.height,
            maxFeatureError: maxFeatureError,
            minNovelFraction: minNovelFraction,
            maxNovelFraction: maxNovelFraction,
            minPeakMargin: minPeakMargin,
            minOverlapFraction: minOverlapFraction
        )
    }

    public static func alignFeatures(
        canvas: ScrollingCaptureRowFeatures,
        next: ScrollingCaptureRowFeatures,
        canvasHeight: Int,
        nextHeight: Int,
        maxFeatureError: Double,
        minNovelFraction: Double,
        maxNovelFraction: Double,
        minPeakMargin: Double,
        minOverlapFraction: Double
    ) -> ScrollingCaptureAlignment {
        let hN = nextHeight
        let hC = canvasHeight
        let minOverlap = max(6, Int((Double(hN) * minOverlapFraction).rounded(.up)))
        let maxNovel = max(minOverlap, Int((Double(hN) * maxNovelFraction).rounded(.down)))
        let minNovel = max(1, Int((Double(hN) * minNovelFraction).rounded(.up)))

        // Identical full-frame.
        if hC == hN {
            let e0 = canvas.meanError(against: next, shift: 0, length: hN)
            if e0 <= ScrollingCapturePolicy.identicalRowFeatureError {
                return .identical
            }
        }

        // Fast contained: next matches canvas tail.
        if hC >= hN {
            let eTail = canvas.meanError(against: next, shift: hC - hN, length: hN)
            if eTail <= ScrollingCapturePolicy.identicalRowFeatureError * 1.2 {
                return .contained
            }
        }

        // Search offset = canvas row where next's top sits.
        // Downward progress ⇒ offset near hC - hN + novel (offset increases as we scroll down from start).
        let minOffset = -(hN - minOverlap) // next hangs above canvas top
        let maxOffset = hC - minOverlap

        // Coarse-to-fine search keeps the pure Swift fallback cheap enough for live capture.
        // The final dense pass still resolves the seam at an exact source row.
        let bottomCenter = hC - hN
        let searchSpan = maxOffset - minOffset
        let coarseStep = max(1, searchSpan / 320)
        var coarseOffsets = Set<Int>()
        var offset = minOffset
        while offset <= maxOffset {
            coarseOffsets.insert(offset)
            offset += coarseStep
        }
        coarseOffsets.insert(maxOffset)
        coarseOffsets.insert(min(max(bottomCenter, minOffset), maxOffset))

        let coarseMatches = coarseOffsets.compactMap { offset in
            scoreOffset(
                offset,
                canvas: canvas,
                next: next,
                canvasHeight: hC,
                nextHeight: hN,
                minimumOverlap: minOverlap,
                sampleBudget: 128
            )
        }.sorted { $0.error < $1.error }

        guard !coarseMatches.isEmpty else { return .unmatched }
        var refinedOffsets = Set<Int>()
        for seed in coarseMatches.prefix(4) {
            let lower = max(minOffset, seed.offset - coarseStep)
            let upper = min(maxOffset, seed.offset + coarseStep)
            for candidate in lower...upper {
                refinedOffsets.insert(candidate)
            }
        }

        let matches = refinedOffsets.compactMap { offset in
            scoreOffset(
                offset,
                canvas: canvas,
                next: next,
                canvasHeight: hC,
                nextHeight: hN,
                minimumOverlap: minOverlap,
                sampleBudget: 512
            )
        }.sorted { $0.error < $1.error }

        guard let best = matches.first else { return .unmatched }
        let bestOffset = best.offset
        let bestError = best.error
        let distinctPeakDistance = max(3, hN / 100)
        let secondError = matches.first {
            abs($0.offset - bestOffset) >= distinctPeakDistance
        }?.error ?? Double.greatestFiniteMagnitude

        guard bestError <= maxFeatureError else {
            return .unmatched
        }
        if secondError < Double.greatestFiniteMagnitude,
           secondError - bestError < minPeakMargin,
           bestError > ScrollingCapturePolicy.identicalRowFeatureError * 1.8 {
            // Ambiguous (large blank or repeated regions) — only accept if near the current tail.
            let nearBottom = abs(bestOffset - (hC - hN)) <= max(4, hN / 10)
            if !nearBottom {
                return .unmatched
            }
        }

        let novelBottom = max(0, bestOffset + hN - hC)
        let novelTop = max(0, -bestOffset)

        if novelBottom == 0 && novelTop == 0 {
            return .contained
        }
        if novelBottom >= minNovel && novelTop == 0 && novelBottom <= maxNovel {
            return .extendDown(novelRows: novelBottom)
        }
        if novelTop >= minNovel && novelBottom == 0 && novelTop <= maxNovel {
            return .extendUp(novelRows: novelTop)
        }
        // Too large a jump (insufficient overlap) — reject rather than hard-append.
        if novelBottom > maxNovel && novelTop == 0 {
            return .unmatched
        }
        if novelTop > maxNovel && novelBottom == 0 {
            return .unmatched
        }
        if novelBottom >= minNovel && novelBottom >= novelTop && novelBottom <= maxNovel {
            return .extendDown(novelRows: novelBottom)
        }
        if novelTop >= minNovel && novelTop <= maxNovel {
            return .extendUp(novelRows: novelTop)
        }
        return .contained
    }

    private struct OffsetScore {
        var offset: Int
        var error: Double
    }

    private static func scoreOffset(
        _ offset: Int,
        canvas: ScrollingCaptureRowFeatures,
        next: ScrollingCaptureRowFeatures,
        canvasHeight: Int,
        nextHeight: Int,
        minimumOverlap: Int,
        sampleBudget: Int
    ) -> OffsetScore? {
        let y0 = max(0, offset)
        let y1 = min(canvasHeight, offset + nextHeight)
        let overlap = y1 - y0
        guard overlap >= minimumOverlap else { return nil }

        let nextStart = y0 - offset
        guard nextStart >= 0, nextStart + overlap <= nextHeight else { return nil }
        let error = overlapError(
            canvas: canvas,
            next: next,
            canvasStart: y0,
            nextStart: nextStart,
            length: overlap,
            sampleBudget: sampleBudget
        )
        return OffsetScore(offset: offset, error: error)
    }

    private static func overlapError(
        canvas: ScrollingCaptureRowFeatures,
        next: ScrollingCaptureRowFeatures,
        canvasStart: Int,
        nextStart: Int,
        length: Int,
        sampleBudget: Int = .max
    ) -> Double {
        guard canvas.bands == next.bands,
              length > 0,
              canvasStart >= 0, canvasStart + length <= canvas.height,
              nextStart >= 0, nextStart + length <= next.height else {
            return 255
        }
        let bands = canvas.bands
        let rowStride = max(1, length / max(1, sampleBudget))
        var sum = 0.0
        var wsum = 0.0
        var i = 0
        while i < length {
            let cy = canvasStart + i
            let ny = nextStart + i
            let w = 0.15 + 0.85 * max(canvas.weights[cy], next.weights[ny])
            let baseC = cy * bands
            let baseN = ny * bands
            var rowError = 0.0
            for b in 0..<bands {
                rowError += abs(canvas.values[baseC + b] - next.values[baseN + b])
            }
            // Winsorize per-row outliers. Sticky chrome can disagree at the true translation,
            // but a bounded contribution prevents it from overwhelming the moving majority.
            let boundedError = min(rowError / Double(bands), 30)
            sum += boundedError * w
            wsum += w
            i += rowStride
        }
        return wsum > 0 ? sum / wsum : 255
    }

    /// Pairwise: how many rows `next` advances relative to `previous` (same size strips).
    public static func bestDownwardScrollDelta(
        previous: ScrollingCapturePixelBuffer,
        next: ScrollingCapturePixelBuffer
    ) -> Int? {
        switch align(canvas: previous, next: next) {
        case let .extendDown(novelRows):
            return novelRows
        default:
            return nil
        }
    }

    /// Match next against previous strip only (capture-time opportunistic keep).
    public static func pairwiseAlignment(
        previous: ScrollingCapturePixelBuffer,
        next: ScrollingCapturePixelBuffer
    ) -> ScrollingCaptureAlignment {
        align(canvas: previous, next: next)
    }

    public static func downsample(
        _ source: ScrollingCapturePixelBuffer,
        targetWidth: Int
    ) -> ScrollingCapturePixelBuffer {
        let tw = min(max(8, targetWidth), source.width)
        if tw == source.width { return source }
        let scale = Double(source.width) / Double(tw)
        let th = max(1, Int((Double(source.height) / scale).rounded()))
        let totalBytes = tw * th * 4
        var syMap = [Int](repeating: 0, count: th)
        for y in 0..<th {
            syMap[y] = min(source.height - 1, Int((Double(y) * Double(source.height) / Double(th)).rounded(.down))) * source.width
        }
        var sxMap = [Int](repeating: 0, count: tw)
        for x in 0..<tw {
            sxMap[x] = min(source.width - 1, Int((Double(x) * scale).rounded(.down))) * 4
        }
        let out = [UInt8](unsafeUninitializedCapacity: totalBytes) { buffer, initializedCount in
            guard let dst = buffer.baseAddress else {
                initializedCount = 0
                return
            }
            source.rgba.withUnsafeBufferPointer { srcBuf in
                guard let src = srcBuf.baseAddress else { return }
                var di = 0
                for y in 0..<th {
                    let rowByteBase = syMap[y] * 4
                    for x in 0..<tw {
                        let si = rowByteBase + sxMap[x]
                        dst[di] = src[si]
                        dst[di + 1] = src[si + 1]
                        dst[di + 2] = src[si + 2]
                        dst[di + 3] = src[si + 3]
                        di += 4
                    }
                }
            }
            initializedCount = totalBytes
        }
        return ScrollingCapturePixelBuffer(width: tw, height: th, rgba: out)
    }
}

// MARK: - Stitch

public struct ScrollingCaptureStitchResult: Sendable, Equatable {
    public var image: ScrollingCapturePixelBuffer
    public var truncated: Bool
    public var stripCountUsed: Int
    public var stripsSkipped: Int

    public init(
        image: ScrollingCapturePixelBuffer,
        truncated: Bool,
        stripCountUsed: Int,
        stripsSkipped: Int = 0
    ) {
        self.image = image
        self.truncated = truncated
        self.stripCountUsed = stripCountUsed
        self.stripsSkipped = stripsSkipped
    }
}

public enum ScrollingCaptureStitcher {
    /// Assemble already-aligned, non-overlapping strips without running image registration again.
    public static func assembleTrustedParts(
        _ parts: [ScrollingCapturePixelBuffer],
        maxOutputHeight: Int = ScrollingCapturePolicy.maxOutputHeight
    ) throws -> ScrollingCaptureStitchResult {
        guard !parts.isEmpty else { throw ScrollingCaptureStitchError.emptyInput }
        let width = parts[0].width
        guard parts.allSatisfy({ $0.width == width }) else {
            throw ScrollingCaptureStitchError.widthMismatch
        }

        let requestedHeight = parts.reduce(0) { $0 + $1.height }
        let outputHeight = min(requestedHeight, maxOutputHeight)
        var rgba = [UInt8]()
        rgba.reserveCapacity(outputHeight * width * 4)

        var rowsRemaining = outputHeight
        var used = 0
        for part in parts where rowsRemaining > 0 {
            let rows = min(rowsRemaining, part.height)
            rgba.append(contentsOf: part.rgba.prefix(rows * width * 4))
            rowsRemaining -= rows
            used += 1
        }

        return ScrollingCaptureStitchResult(
            image: ScrollingCapturePixelBuffer(width: width, height: outputHeight, rgba: rgba),
            truncated: requestedHeight > maxOutputHeight,
            stripCountUsed: used
        )
    }

    public static func stitchVertical(
        _ strips: [ScrollingCapturePixelBuffer],
        maxOutputHeight: Int = ScrollingCapturePolicy.maxOutputHeight
    ) throws -> ScrollingCaptureStitchResult {
        guard !strips.isEmpty else { throw ScrollingCaptureStitchError.emptyInput }
        let width = strips[0].width
        guard strips.allSatisfy({ $0.width == width }) else {
            throw ScrollingCaptureStitchError.widthMismatch
        }

        var canvas = strips[0]
        var used = 1
        var skipped = 0
        var truncated = false

        if strips.count == 1 {
            if canvas.height > maxOutputHeight {
                return ScrollingCaptureStitchResult(
                    image: cropHeight(canvas, maxHeight: maxOutputHeight),
                    truncated: true,
                    stripCountUsed: 1
                )
            }
            return ScrollingCaptureStitchResult(image: canvas, truncated: false, stripCountUsed: 1)
        }

        // Prefer matching against last strip first (local), then full canvas.
        var lastStrip = strips[0]

        for index in 1..<strips.count {
            let next = strips[index]

            // 1) Pairwise with last kept strip — most reliable for continuous scroll.
            var alignment = ScrollingCaptureOverlap.pairwiseAlignment(previous: lastStrip, next: next)

            // 2) If unmatched, try against full canvas (handles reverse / re-entry).
            if case .unmatched = alignment {
                alignment = ScrollingCaptureOverlap.align(canvas: canvas, next: next)
            }

            switch alignment {
            case .identical, .contained:
                skipped += 1
                // Still advance lastStrip so subsequent pairwise stays local to current view.
                lastStrip = next
                continue

            case .unmatched:
                skipped += 1
                // Do not hard-append. Keep lastStrip (don't jump to next) so we don't break chain
                // on a single blurry frame — next good frame can still match lastStrip.
                continue

            case let .extendDown(novelRows):
                let rows = min(novelRows, next.height)
                guard rows > 0 else {
                    skipped += 1
                    lastStrip = next
                    continue
                }
                let piece = extractBottomRows(next, rowCount: rows)
                if canvas.height >= rows {
                    let bottom = extractBottomRows(canvas, rowCount: rows)
                    if ScrollingCaptureDiff.areNearlyIdentical(bottom, piece) {
                        skipped += 1
                        lastStrip = next
                        continue
                    }
                }
                let merged = canvas.height + rows
                if merged > maxOutputHeight {
                    let remaining = maxOutputHeight - canvas.height
                    if remaining <= 0 {
                        truncated = true
                        break
                    }
                    canvas = concatenateVertical(canvas, extractTopRows(piece, rowCount: remaining), feather: false)
                    used += 1
                    truncated = true
                    break
                }
                canvas = concatenateVertical(canvas, piece, feather: false)
                used += 1
                lastStrip = next

            case let .extendUp(novelRows):
                let rows = min(novelRows, next.height)
                guard rows > 0 else {
                    skipped += 1
                    lastStrip = next
                    continue
                }
                let piece = extractTopRows(next, rowCount: rows)
                if canvas.height >= rows {
                    let top = extractTopRows(canvas, rowCount: rows)
                    if ScrollingCaptureDiff.areNearlyIdentical(top, piece) {
                        skipped += 1
                        lastStrip = next
                        continue
                    }
                }
                if canvas.height + rows > maxOutputHeight {
                    truncated = true
                    skipped += 1
                    lastStrip = next
                    continue
                }
                canvas = concatenateVertical(piece, canvas, feather: false)
                used += 1
                lastStrip = next
            }
        }

        return ScrollingCaptureStitchResult(
            image: canvas,
            truncated: truncated,
            stripCountUsed: used,
            stripsSkipped: skipped
        )
    }

    public static func concatenateVertical(
        _ top: ScrollingCapturePixelBuffer,
        _ bottom: ScrollingCapturePixelBuffer,
        feather: Bool = false
    ) -> ScrollingCapturePixelBuffer {
        precondition(top.width == bottom.width)
        let w = top.width
        let outH = top.height + bottom.height
        var rgba = [UInt8]()
        rgba.reserveCapacity(outH * w * 4)
        rgba.append(contentsOf: top.rgba.prefix(top.height * w * 4))
        rgba.append(contentsOf: bottom.rgba.prefix(bottom.height * w * 4))

        // Soften the seam in place without dropping rows (height stays top+bottom).
        let featherRows = feather
            ? min(ScrollingCapturePolicy.seamFeatherRows, top.height / 4, bottom.height / 4)
            : 0
        if featherRows > 0 {
            for i in 0..<featherRows {
                let t = Double(i + 1) / Double(featherRows + 1) // weight of bottom
                let topY = top.height - featherRows + i
                let botY = top.height + i // first rows of appended bottom in output
                for x in 0..<w {
                    let ti = (topY * w + x) * 4
                    let bi = (botY * w + x) * 4
                    for c in 0..<4 {
                        let tv = Double(rgba[ti + c])
                        let bv = Double(rgba[bi + c])
                        let blended = UInt8(max(0, min(255, tv * (1 - t) + bv * t)))
                        rgba[ti + c] = blended
                        rgba[bi + c] = blended
                    }
                }
            }
        }
        return ScrollingCapturePixelBuffer(width: w, height: outH, rgba: rgba)
    }

    public static func extractBottomRows(
        _ source: ScrollingCapturePixelBuffer,
        rowCount: Int
    ) -> ScrollingCapturePixelBuffer {
        let rows = min(max(0, rowCount), source.height)
        let start = source.height - rows
        let startByte = start * source.width * 4
        let endByte = source.height * source.width * 4
        return ScrollingCapturePixelBuffer(
            width: source.width,
            height: rows,
            rgba: Array(source.rgba[startByte..<endByte])
        )
    }

    public static func extractTopRows(
        _ source: ScrollingCapturePixelBuffer,
        rowCount: Int
    ) -> ScrollingCapturePixelBuffer {
        let rows = min(max(0, rowCount), source.height)
        let endByte = rows * source.width * 4
        return ScrollingCapturePixelBuffer(
            width: source.width,
            height: rows,
            rgba: Array(source.rgba[0..<endByte])
        )
    }

    public static func extractRows(
        _ source: ScrollingCapturePixelBuffer,
        startRow: Int,
        rowCount: Int
    ) -> ScrollingCapturePixelBuffer {
        precondition(rowCount > 0)
        let start = min(max(0, startRow), source.height - 1)
        let rows = min(rowCount, source.height - start)
        let startByte = start * source.width * 4
        let endByte = (start + rows) * source.width * 4
        return ScrollingCapturePixelBuffer(
            width: source.width,
            height: rows,
            rgba: Array(source.rgba[startByte..<endByte])
        )
    }

    public static func cropHeight(
        _ source: ScrollingCapturePixelBuffer,
        maxHeight: Int
    ) -> ScrollingCapturePixelBuffer {
        extractTopRows(source, rowCount: min(source.height, maxHeight))
    }
}
