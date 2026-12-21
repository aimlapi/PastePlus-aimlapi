import Foundation

/// Pure descriptor of a frozen display snapshot for cross-monitor selection and compositing math.
public struct ScreenshotDisplayDescriptor: Equatable, Sendable {
    public let displayID: UInt32
    /// Display frame in unified AppKit global points (Y grows upward).
    public let frame: ScreenshotRect
    public let backingScaleFactor: Double
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(
        displayID: UInt32,
        frame: ScreenshotRect,
        backingScaleFactor: Double,
        pixelWidth: Int,
        pixelHeight: Int
    ) {
        self.displayID = displayID
        self.frame = frame
        self.backingScaleFactor = max(1, backingScaleFactor)
        self.pixelWidth = max(1, pixelWidth)
        self.pixelHeight = max(1, pixelHeight)
    }
}

/// Per-display source pixel crop & composite destination pixel rect for multi-display export.
public struct ScreenshotDisplaySlice: Equatable, Sendable {
    public let displayID: UInt32
    /// Source crop rect in `CGImage.cropping(to:)` coordinates (top-left pixel origin).
    public let sourceCropPixelRect: ScreenshotRect
    /// Destination rect in CoreGraphics bitmap context coordinates (bottom-left pixel origin).
    public let destinationPixelRect: ScreenshotRect
    /// Intersecting region in global screen points.
    public let globalPointRect: ScreenshotRect
}

public struct ScreenshotMultiDisplayPlan: Equatable, Sendable {
    public let targetScale: Double
    public let canvasPixelWidth: Int
    public let canvasPixelHeight: Int
    public let slices: [ScreenshotDisplaySlice]

    public var isSingleDisplay: Bool { slices.count == 1 }
}

/// Pure geometry helpers for unified multi-display selection, compositing, and pin frame clamping.
public enum ScreenshotMultiDisplayGeometry {
    /// Returns the union bounding rectangle across all displays (or `.zero` if empty).
    public static func unionBounds(of frames: [ScreenshotRect]) -> ScreenshotRect {
        guard let first = frames.first else {
            return ScreenshotRect(x: 0, y: 0, width: 0, height: 0)
        }
        var minX = first.minX
        var minY = first.minY
        var maxX = first.maxX
        var maxY = first.maxY
        for frame in frames.dropFirst() {
            minX = min(minX, frame.minX)
            minY = min(minY, frame.minY)
            maxX = max(maxX, frame.maxX)
            maxY = max(maxY, frame.maxY)
        }
        return ScreenshotRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// Returns the single display frame containing `(x, y)` (falling back to the nearest display
    /// frame on outer edges, or `fallback` when `displays` is empty).
    public static func displayFrame(
        atX x: Double,
        y: Double,
        in displays: [ScreenshotRect],
        fallback: ScreenshotRect
    ) -> ScreenshotRect {
        guard !displays.isEmpty else { return fallback.standardized }
        if let containing = displays.first(where: { $0.contains(x: x, y: y) }) {
            return containing.standardized
        }
        let nearest = displays.min { lhs, rhs in
            let l = lhs.standardized
            let r = rhs.standardized
            let ldx = max(0, max(l.minX - x, x - l.maxX))
            let ldy = max(0, max(l.minY - y, y - l.maxY))
            let rdx = max(0, max(r.minX - x, x - r.maxX))
            let rdy = max(0, max(r.minY - y, y - r.maxY))
            return (ldx * ldx + ldy * ldy) < (rdx * rdx + rdy * rdy)
        }
        return (nearest ?? fallback).standardized
    }

    /// Computes which displays intersect `selection` and maps each slice to source & destination pixels.
    public static func plan(
        selection rawSelection: ScreenshotRect,
        displays: [ScreenshotDisplayDescriptor]
    ) -> ScreenshotMultiDisplayPlan? {
        let sel = rawSelection.standardized
        guard sel.width > 0, sel.height > 0 else { return nil }

        let intersecting: [(display: ScreenshotDisplayDescriptor, intersection: ScreenshotRect)] = displays.compactMap { display in
            guard display.frame.width > 0, display.frame.height > 0,
                  let overlap = sel.intersection(with: display.frame),
                  overlap.width > 0.01, overlap.height > 0.01 else {
                return nil
            }
            return (display, overlap)
        }
        guard !intersecting.isEmpty else { return nil }

        let targetScale = max(1, intersecting.map(\.display.backingScaleFactor).max() ?? 1)
        let canvasW = max(1, Int((sel.width * targetScale).rounded()))
        let canvasH = max(1, Int((sel.height * targetScale).rounded()))

        var slices: [ScreenshotDisplaySlice] = []
        slices.reserveCapacity(intersecting.count)

        for (display, overlap) in intersecting {
            let srcScaleX = Double(display.pixelWidth) / display.frame.width
            let srcScaleY = Double(display.pixelHeight) / display.frame.height

            let srcMinX = max(0, ((overlap.minX - display.frame.minX) * srcScaleX).rounded(.down))
            let srcMaxX = min(Double(display.pixelWidth), ((overlap.maxX - display.frame.minX) * srcScaleX).rounded(.up))
            let srcMinY = max(0, ((display.frame.maxY - overlap.maxY) * srcScaleY).rounded(.down))
            let srcMaxY = min(Double(display.pixelHeight), ((display.frame.maxY - overlap.minY) * srcScaleY).rounded(.up))

            let srcW = max(1, srcMaxX - srcMinX)
            let srcH = max(1, srcMaxY - srcMinY)

            // Snap shared edges in destination pixel space so adjacent monitors composite seamlessly without 1px gaps.
            let dstMinX = max(0, min(canvasW, Int(((overlap.minX - sel.minX) * targetScale).rounded())))
            let dstMaxX = max(dstMinX + 1, min(canvasW, Int(((overlap.maxX - sel.minX) * targetScale).rounded())))
            let dstMinY = max(0, min(canvasH, Int(((overlap.minY - sel.minY) * targetScale).rounded())))
            let dstMaxY = max(dstMinY + 1, min(canvasH, Int(((overlap.maxY - sel.minY) * targetScale).rounded())))

            slices.append(
                ScreenshotDisplaySlice(
                    displayID: display.displayID,
                    sourceCropPixelRect: ScreenshotRect(
                        x: srcMinX,
                        y: srcMinY,
                        width: srcW,
                        height: srcH
                    ),
                    destinationPixelRect: ScreenshotRect(
                        x: Double(dstMinX),
                        y: Double(dstMinY),
                        width: Double(dstMaxX - dstMinX),
                        height: Double(dstMaxY - dstMinY)
                    ),
                    globalPointRect: overlap
                )
            )
        }

        return ScreenshotMultiDisplayPlan(
            targetScale: targetScale,
            canvasPixelWidth: canvasW,
            canvasPixelHeight: canvasH,
            slices: slices
        )
    }

    /// Picks the primary display for anchoring floating chrome (toolbar, HUD) onto an active screen.
    public static func primaryDisplayID(
        for selection: ScreenshotRect,
        in displays: [ScreenshotDisplayDescriptor],
        pointer: (x: Double, y: Double)? = nil
    ) -> UInt32? {
        if let pointer,
           let underPointer = displays.first(where: { $0.frame.contains(x: pointer.x, y: pointer.y) }),
           let overlap = selection.intersection(with: underPointer.frame),
           overlap.width > 1, overlap.height > 1 {
            return underPointer.displayID
        }
        var bestID: UInt32?
        var bestArea: Double = 0
        for display in displays {
            if let overlap = selection.intersection(with: display.frame), overlap.area > bestArea {
                bestArea = overlap.area
                bestID = display.displayID
            }
        }
        if let bestID { return bestID }
        let midX = selection.midX
        let midY = selection.midY
        return displays.min { a, b in
            let da = hypot(a.frame.midX - midX, a.frame.midY - midY)
            let db = hypot(b.frame.midX - midX, b.frame.midY - midY)
            return da < db
        }?.displayID
    }

    /// Clamps a restored pin's outer origin onto the nearest connected display's visible frame.
    public static func clampPinOrigin(
        originX: Double,
        originY: Double,
        width: Double,
        height: Double,
        visibleFrames: [ScreenshotRect],
        minVisibleMargin: Double = 40
    ) -> (x: Double, y: Double) {
        guard !visibleFrames.isEmpty else {
            return (originX, originY)
        }
        let centerX = originX + width / 2
        let centerY = originY + height / 2
        let targetFrame = visibleFrames.first(where: { $0.contains(x: centerX, y: centerY) })
            ?? visibleFrames.min { a, b in
                let da = hypot(a.midX - centerX, a.midY - centerY)
                let db = hypot(b.midX - centerX, b.midY - centerY)
                return da < db
            }!

        let visibleMargin = min(minVisibleMargin, min(width, height))
        let minX = targetFrame.minX + visibleMargin - width
        let maxX = targetFrame.maxX - visibleMargin
        let minY = targetFrame.minY + visibleMargin - height
        let maxY = targetFrame.maxY - visibleMargin

        let clampedX = min(max(originX, minX), max(minX, maxX))
        let clampedY = min(max(originY, minY), max(minY, maxY))
        return (clampedX, clampedY)
    }

    /// Maps a global AppKit bottom-left `windowRect` onto a single display's global AppKit `displayRect`,
    /// returning both the ScreenCaptureKit display-local top-left `sourceRect` and the clipped global AppKit rect.
    /// Touching edges or sub-point slivers (< 1pt) return `nil` so adjacent monitors never bleed into each other.
    public static func displayLocalTopLeftSourceRect(
        windowRect rawWindowRect: ScreenshotRect,
        displayRect rawDisplayRect: ScreenshotRect
    ) -> (localSourceRect: ScreenshotRect, globalAppKitRect: ScreenshotRect)? {
        let win = rawWindowRect.standardized
        let disp = rawDisplayRect.standardized
        guard win.width > 0, win.height > 0,
              disp.width > 0, disp.height > 0,
              let clipped = win.intersection(with: disp),
              clipped.width >= 1.0,
              clipped.height >= 1.0 else {
            return nil
        }
        let localX = max(0, clipped.minX - disp.minX)
        let localY = max(0, disp.maxY - clipped.maxY)
        return (
            localSourceRect: ScreenshotRect(
                x: localX,
                y: localY,
                width: clipped.width,
                height: clipped.height
            ),
            globalAppKitRect: clipped
        )
    }

    /// Picks the backing scale factor of the display that has the largest area overlap with `windowRect`,
    /// preventing a 1x external monitor window that touches or slightly crosses onto a 2x Retina display
    /// from inheriting a 2x capture scale.
    public static func dominantBackingScale(
        for rawWindowRect: ScreenshotRect,
        in displays: [(frame: ScreenshotRect, backingScaleFactor: Double)],
        fallback: Double = 2.0
    ) -> Double {
        let win = rawWindowRect.standardized
        var bestScale: Double?
        var bestArea: Double = 0
        for entry in displays {
            let disp = entry.frame.standardized
            guard let overlap = win.intersection(with: disp),
                  overlap.width >= 0.5,
                  overlap.height >= 0.5 else {
                continue
            }
            let area = overlap.area
            if area > bestArea {
                bestArea = area
                bestScale = max(1.0, entry.backingScaleFactor)
            }
        }
        if let bestScale {
            return bestScale
        }
        if let first = displays.first {
            return max(1.0, first.backingScaleFactor)
        }
        return max(1.0, fallback)
    }
}
