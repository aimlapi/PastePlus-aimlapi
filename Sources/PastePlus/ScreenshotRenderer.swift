import AppKit
import PastePlusCore
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum ScreenshotRenderer {
    struct DisplaySource: @unchecked Sendable {
        let displayID: CGDirectDisplayID
        let frame: CGRect
        let backingScaleFactor: Double
        let cgImage: CGImage
    }

    /// Crop → content (annotations + rounded clip) → pad → shadow last.
    static func renderPNG(
        source: CGImage,
        screenFrame: CGRect,
        selection: ScreenshotRect,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle
    ) -> Data? {
        render(
            source: source,
            screenFrame: screenFrame,
            selection: selection,
            annotations: annotations,
            style: style,
            format: .png
        )
    }

    static func renderPNG(
        sources: [DisplaySource],
        selection: ScreenshotRect,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle
    ) -> Data? {
        render(
            sources: sources,
            selection: selection,
            annotations: annotations,
            style: style,
            format: .png
        )
    }

    static func render(
        sources: [DisplaySource],
        selection: ScreenshotRect,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle,
        format: ImageExportFormat
    ) -> Data? {
        let sel = selection.standardized
        guard let cropped = crop(sources: sources, selection: sel) else {
            return nil
        }
        return renderCropped(
            cropped: cropped,
            selection: sel,
            annotations: annotations,
            style: style,
            format: format
        )
    }

    static func render(
        source: CGImage,
        screenFrame: CGRect,
        selection: ScreenshotRect,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle,
        format: ImageExportFormat
    ) -> Data? {
        let sel = selection.standardized
        guard let cropped = crop(
            source: source,
            screenFrame: screenFrame,
            selection: sel
        ) else {
            return nil
        }
        return renderCropped(
            cropped: cropped,
            selection: sel,
            annotations: annotations,
            style: style,
            format: format
        )
    }

    static func renderCropped(
        cropped: CGImage,
        selection: ScreenshotRect,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle,
        format: ImageExportFormat
    ) -> Data? {
        let sel = selection.standardized
        let mosaicSample: CGImage?
        if annotations.contains(where: { $0.kind == .mosaic }) {
            guard let sample = makeMosaicSample(
                source: cropped,
                widthPoints: sel.width,
                heightPoints: sel.height,
                blockSizePoints: style.mosaicBlockSize
            ) else {
                return nil
            }
            mosaicSample = sample
        } else {
            mosaicSample = nil
        }
        return compose(
            cropped: cropped,
            selectionWidthPoints: sel.width,
            annotations: annotations,
            style: style,
            mosaicSample: mosaicSample,
            format: format
        )
    }

    static func mosaicPreviewImage(
        source: CGImage,
        screenFrame: CGRect,
        blockSizePoints: Double
    ) -> NSImage? {
        guard let sample = makeMosaicSample(
            source: source,
            widthPoints: Double(screenFrame.width),
            heightPoints: Double(screenFrame.height),
            blockSizePoints: blockSizePoints
        ) else {
            return nil
        }
        return NSImage(cgImage: sample, size: screenFrame.size)
    }

    static func crop(
        source: CGImage,
        screenFrame: CGRect,
        selection: ScreenshotRect
    ) -> CGImage? {
        let sel = selection.standardized
        guard sel.width > 0, sel.height > 0,
              screenFrame.width > 0, screenFrame.height > 0 else {
            return nil
        }

        let scaleX = Double(source.width) / Double(screenFrame.width)
        let scaleY = Double(source.height) / Double(screenFrame.height)

        let pixelX = (sel.minX - Double(screenFrame.minX)) * scaleX
        let pixelY = (Double(screenFrame.maxY) - sel.maxY) * scaleY
        let pixelW = sel.width * scaleX
        let pixelH = sel.height * scaleY

        var cropRect = CGRect(x: pixelX, y: pixelY, width: pixelW, height: pixelH)
        let bounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        cropRect = cropRect.intersection(bounds)
        guard cropRect.width >= 1, cropRect.height >= 1 else {
            return nil
        }
        return source.cropping(to: cropRect.integral)
    }

    static func crop(
        sources: [DisplaySource],
        selection: ScreenshotRect
    ) -> CGImage? {
        let sel = selection.standardized
        guard sel.width > 0, sel.height > 0, !sources.isEmpty else {
            return nil
        }
        let descriptors = sources.map {
            ScreenshotDisplayDescriptor(
                displayID: $0.displayID,
                frame: ScreenshotRect(
                    x: Double($0.frame.minX),
                    y: Double($0.frame.minY),
                    width: Double($0.frame.width),
                    height: Double($0.frame.height)
                ),
                backingScaleFactor: $0.backingScaleFactor,
                pixelWidth: $0.cgImage.width,
                pixelHeight: $0.cgImage.height
            )
        }
        guard let plan = ScreenshotMultiDisplayGeometry.plan(selection: sel, displays: descriptors) else {
            return nil
        }
        if plan.isSingleDisplay,
           let slice = plan.slices.first,
           let single = sources.first(where: { $0.displayID == slice.displayID }) {
            // Single-display fast path: zero extra composite allocation.
            return crop(source: single.cgImage, screenFrame: single.frame, selection: sel)
        }
        return cropMultiDisplay(sources: sources, selection: sel, plan: plan)
    }

    static func cropMultiDisplay(
        sources: [DisplaySource],
        selection: ScreenshotRect,
        plan explicitPlan: ScreenshotMultiDisplayPlan? = nil
    ) -> CGImage? {
        let sel = selection.standardized
        guard sel.width > 0, sel.height > 0 else { return nil }
        let plan: ScreenshotMultiDisplayPlan
        if let explicitPlan {
            plan = explicitPlan
        } else {
            let descriptors = sources.map {
                ScreenshotDisplayDescriptor(
                    displayID: $0.displayID,
                    frame: ScreenshotRect(
                        x: Double($0.frame.minX),
                        y: Double($0.frame.minY),
                        width: Double($0.frame.width),
                        height: Double($0.frame.height)
                    ),
                    backingScaleFactor: $0.backingScaleFactor,
                    pixelWidth: $0.cgImage.width,
                    pixelHeight: $0.cgImage.height
                )
            }
            guard let computed = ScreenshotMultiDisplayGeometry.plan(selection: sel, displays: descriptors) else {
                return nil
            }
            plan = computed
        }

        let width = plan.canvasPixelWidth
        let height = plan.canvasPixelHeight
        guard width > 0, height > 0 else { return nil }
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
        cg.interpolationQuality = .high
        cg.clear(CGRect(x: 0, y: 0, width: width, height: height))

        for slice in plan.slices {
            guard let source = sources.first(where: { $0.displayID == slice.displayID }) else { continue }
            let bounds = CGRect(x: 0, y: 0, width: source.cgImage.width, height: source.cgImage.height)
            let srcRect = CGRect(
                x: slice.sourceCropPixelRect.minX,
                y: slice.sourceCropPixelRect.minY,
                width: slice.sourceCropPixelRect.width,
                height: slice.sourceCropPixelRect.height
            ).intersection(bounds).integral
            guard srcRect.width >= 1, srcRect.height >= 1,
                  let croppedSlice = source.cgImage.cropping(to: srcRect) else {
                continue
            }
            let dstRect = CGRect(
                x: slice.destinationPixelRect.minX,
                y: slice.destinationPixelRect.minY,
                width: slice.destinationPixelRect.width,
                height: slice.destinationPixelRect.height
            )
            cg.draw(croppedSlice, in: dstRect)
        }
        return cg.makeImage()
    }

    static func compose(
        cropped: CGImage,
        selectionWidthPoints: Double,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle,
        mosaicSample: CGImage? = nil,
        format: ImageExportFormat = .png
    ) -> Data? {
        let contentWidth = cropped.width
        let contentHeight = cropped.height
        let imageWidth = Double(contentWidth)
        let imageHeight = Double(contentHeight)
        guard contentWidth >= 1, contentHeight >= 1 else { return nil }

        let scale = ScreenshotExportLayout.pointsToPixels(
            imageWidth: imageWidth,
            selectionWidthPoints: selectionWidthPoints
        )

        if style.hasActiveFraming {
            return renderFramedCompose(
                cropped: cropped,
                selectionWidthPoints: selectionWidthPoints,
                scale: scale,
                annotations: annotations,
                style: style,
                mosaicSample: mosaicSample,
                format: format
            )
        }

        let radius = ScreenshotExportLayout.scaledCornerRadius(
            style: style,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            selectionWidthPoints: selectionWidthPoints
        )

        // 1) Canvas = content + transparent spacing + shadow bleed.
        let pixelLayout = ScreenshotExportLayout.pixelAlignedCanvas(
            imageWidth: contentWidth,
            imageHeight: contentHeight,
            style: style,
            selectionWidthPoints: selectionWidthPoints
        )
        let blur = ScreenshotExportLayout.scaledShadowBlur(style: style, pointsToPixels: scale)
        let drawsShadow = style.shadowEnabled && blur > 0.5
        let croppedHasAlpha = ImageExportEncoder.hasAlpha(cropped)

        // Single-pass fast path when cropped pixels are opaque (or shadow is disabled):
        // avoids allocating/copying a second full-resolution bitmap and casts shadow from a vector path.
        if !drawsShadow || !croppedHasAlpha {
            let contentRect = CGRect(
                x: pixelLayout.contentOriginX,
                y: pixelLayout.contentOriginY,
                width: contentWidth,
                height: contentHeight
            )
            guard let rep = renderCanvasBitmap(
                cropped: cropped,
                canvasWidth: pixelLayout.width,
                canvasHeight: pixelLayout.height,
                contentRect: contentRect,
                pointsToPixels: scale,
                annotations: annotations,
                cornerRadius: radius,
                mosaicSample: mosaicSample,
                shadowBlur: drawsShadow ? blur : nil
            ) else {
                return nil
            }
            return encode(rep: rep, format: format)
        }

        // 2) Fallback two-pass path for transparent crops with shadow (e.g. irregular multi-display slices)
        // so the shadow follows the exact alpha silhouette.
        guard let contentRep = renderContentBitmap(
            cropped: cropped,
            imageWidth: contentWidth,
            imageHeight: contentHeight,
            pointsToPixels: scale,
            annotations: annotations,
            cornerRadius: radius,
            mosaicSample: mosaicSample
        ) else {
            return nil
        }

        guard pixelLayout.width > 0, pixelLayout.height > 0,
              let contentCGImage = contentRep.cgImage,
              let rep = makeBitmap(width: pixelLayout.width, height: pixelLayout.height) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let cg = context.cgContext
        cg.setShouldAntialias(true)
        cg.setAllowsAntialiasing(true)
        cg.clear(CGRect(x: 0, y: 0, width: pixelLayout.width, height: pixelLayout.height))

        let contentRect = CGRect(
            x: pixelLayout.contentOriginX,
            y: pixelLayout.contentOriginY,
            width: contentWidth,
            height: contentHeight
        )

        // 3) Shadow last — draw finished rounded content onto pixel-aligned padded canvas.
        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: -blur * ScreenshotExportLayout.shadowOffsetPerBlur),
            blur: CGFloat(blur),
            color: NSColor.black.withAlphaComponent(0.42).cgColor
        )
        cg.draw(contentCGImage, in: contentRect)
        cg.restoreGState()

        NSGraphicsContext.restoreGraphicsState()
        return encode(rep: rep, format: format)
    }

    /// Single-pass canvas render: optional vector-cast shadow, rounded clip, cropped image, and annotations.
    private static func renderCanvasBitmap(
        cropped: CGImage,
        canvasWidth: Int,
        canvasHeight: Int,
        contentRect: CGRect,
        pointsToPixels: Double,
        annotations: [ScreenshotAnnotation],
        cornerRadius: Double,
        mosaicSample: CGImage?,
        shadowBlur: Double?
    ) -> NSBitmapImageRep? {
        let containsMosaic = annotations.contains(where: { $0.kind == .mosaic })
        guard !containsMosaic || mosaicSample != nil else { return nil }
        guard canvasWidth > 0, canvasHeight > 0,
              let rep = makeBitmap(width: canvasWidth, height: canvasHeight) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let cg = context.cgContext
        cg.setShouldAntialias(true)
        cg.setAllowsAntialiasing(true)
        cg.setFlatness(0.1)

        let canvasBounds = CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        cg.clear(canvasBounds)

        if let shadowBlur {
            // Slight inset keeps the black shadow caster from peeking through anti-aliased rounded corners.
            let inset: CGFloat = (cornerRadius > 0.25 && contentRect.width > 2 && contentRect.height > 2) ? 0.75 : 0
            let casterRect = contentRect.insetBy(dx: inset, dy: inset)
            let casterRadius = max(0, cornerRadius - Double(inset))
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -shadowBlur * ScreenshotExportLayout.shadowOffsetPerBlur),
                blur: CGFloat(shadowBlur),
                color: NSColor.black.withAlphaComponent(0.42).cgColor
            )
            cg.setFillColor(NSColor.black.cgColor)
            cg.addPath(continuousRoundedPath(in: casterRect, radius: casterRadius))
            cg.fillPath()
            cg.restoreGState()
        }

        cg.saveGState()
        if cornerRadius > 0.25 {
            cg.addPath(continuousRoundedPath(in: contentRect, radius: cornerRadius))
            cg.clip()
        } else if contentRect.origin != .zero || Int(contentRect.width) != canvasWidth || Int(contentRect.height) != canvasHeight {
            cg.clip(to: contentRect)
        }

        cg.draw(cropped, in: contentRect)
        drawAnnotationLayers(
            annotations,
            cropped: cropped,
            in: contentRect,
            imageWidth: Double(cropped.width),
            imageHeight: Double(cropped.height),
            pointsToPixels: pointsToPixels,
            mosaicSample: mosaicSample,
            context: cg
        )
        cg.restoreGState()

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private static func drawAnnotationLayers(
        _ annotations: [ScreenshotAnnotation],
        cropped: CGImage,
        in contentRect: NSRect,
        imageWidth: Double,
        imageHeight: Double,
        pointsToPixels: Double,
        mosaicSample: CGImage?,
        context cg: CGContext
    ) {
        let segments = ScreenshotAnnotationLayering.segments(from: annotations)
        for segment in segments {
            if let mosaicSample, !segment.mosaics.isEmpty {
                drawMosaicAnnotations(segment.mosaics, sample: mosaicSample, in: contentRect, context: cg)
            }
            if !segment.highlighters.isEmpty {
                drawAnnotations(
                    segment.highlighters,
                    in: contentRect,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight,
                    pointsToPixels: pointsToPixels
                )
            }
            if !segment.foregrounds.isEmpty {
                drawAnnotations(
                    segment.foregrounds,
                    in: contentRect,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight,
                    pointsToPixels: pointsToPixels
                )
            }
            if let restoreMask = segment.restoreMask {
                drawRestoreMask(
                    restoreMask,
                    cropped: cropped,
                    in: contentRect,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight,
                    context: cg
                )
            }
        }
    }

    /// Image + annotations clipped to a continuous rounded rect. Corners are transparent alpha.
    private static func renderContentBitmap(
        cropped: CGImage,
        imageWidth: Int,
        imageHeight: Int,
        pointsToPixels: Double,
        annotations: [ScreenshotAnnotation],
        cornerRadius: Double,
        mosaicSample: CGImage?
    ) -> NSBitmapImageRep? {
        renderCanvasBitmap(
            cropped: cropped,
            canvasWidth: imageWidth,
            canvasHeight: imageHeight,
            contentRect: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight),
            pointsToPixels: pointsToPixels,
            annotations: annotations,
            cornerRadius: cornerRadius,
            mosaicSample: mosaicSample,
            shadowBlur: nil
        )
    }

    private static func makeMosaicSample(
        source: CGImage,
        widthPoints: Double,
        heightPoints: Double,
        blockSizePoints: Double
    ) -> CGImage? {
        guard widthPoints > 0, heightPoints > 0, blockSizePoints > 0 else { return nil }
        let sampleWidth = max(1, Int((widthPoints / blockSizePoints).rounded(.up)))
        let sampleHeight = max(1, Int((heightPoints / blockSizePoints).rounded(.up)))
        let colorSpace = source.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: nil,
            width: sampleWidth,
            height: sampleHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        let bounds = CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight)
        cg.clear(bounds)
        cg.interpolationQuality = .medium
        cg.draw(source, in: bounds)
        return cg.makeImage()
    }

    private static func drawMosaicAnnotations(
        _ annotations: [ScreenshotAnnotation],
        sample: CGImage,
        in contentRect: NSRect,
        context: CGContext
    ) {
        for annotation in annotations where annotation.kind == .mosaic {
            let minX = min(annotation.startX, annotation.endX)
            let maxX = max(annotation.startX, annotation.endX)
            let minY = min(annotation.startY, annotation.endY)
            let maxY = max(annotation.startY, annotation.endY)
            let rect = NSRect(
                x: contentRect.minX + minX * contentRect.width,
                y: contentRect.minY + (1 - maxY) * contentRect.height,
                width: (maxX - minX) * contentRect.width,
                height: (maxY - minY) * contentRect.height
            )
            guard rect.width > 0, rect.height > 0 else { continue }

            context.saveGState()
            context.clip(to: rect)
            context.interpolationQuality = .none
            context.draw(sample, in: contentRect)
            context.restoreGState()
        }
    }

    private static func makeBitmap(width: Int, height: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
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
        // Keep point size == pixel size so 1pt drawing maps 1:1 to pixels.
        rep.size = NSSize(width: width, height: height)
        return rep
    }

    private static func drawAnnotations(
        _ annotations: [ScreenshotAnnotation],
        in contentRect: NSRect,
        imageWidth: Double,
        imageHeight: Double,
        pointsToPixels: Double
    ) {
        let shorter = min(imageWidth, imageHeight)

        for annotation in annotations {
            let start = CGPoint(
                x: contentRect.minX + annotation.startX * contentRect.width,
                y: contentRect.minY + (1 - annotation.startY) * contentRect.height
            )
            let end = CGPoint(
                x: contentRect.minX + annotation.endX * contentRect.width,
                y: contentRect.minY + (1 - annotation.endY) * contentRect.height
            )
            let lineWidth = max(1, annotation.lineWidthNormalized * shorter)
            let rgb = annotation.color.rgb
            let strokeColor = NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)

            strokeColor.setStroke()
            strokeColor.setFill()

            switch annotation.kind {
            case .line:
                let path = NSBezierPath()
                switch annotation.lineStyle {
                case .solid, .dashed:
                    path.move(to: start)
                    path.line(to: end)
                case .wavy:
                    // 导出画布 y 轴向上，翻转波形与预览保持一致。
                    let points = ScreenshotLineGeometry.wavePoints(
                        startX: Double(start.x),
                        startY: Double(start.y),
                        endX: Double(end.x),
                        endY: Double(end.y),
                        lineWidth: lineWidth,
                        yAxisUp: true
                    )
                    path.move(to: CGPoint(x: points[0].x, y: points[0].y))
                    for point in points.dropFirst() {
                        path.line(to: CGPoint(x: point.x, y: point.y))
                    }
                }
                if annotation.lineStyle == .dashed {
                    let dash = ScreenshotLineGeometry.dashPattern(lineWidth: lineWidth).map { CGFloat($0) }
                    path.setLineDash(dash, count: dash.count, phase: 0)
                }
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()

            case .pen:
                // 导出画布 y 轴向上：点按内容区换算，波形同样翻转，与预览保持一致。
                let canvasPoints = annotation.points.map {
                    ScreenshotPoint(
                        x: contentRect.minX + $0.x * contentRect.width,
                        y: contentRect.minY + (1 - $0.y) * contentRect.height
                    )
                }
                guard let first = canvasPoints.first else { continue }
                let points: [ScreenshotPoint]
                if canvasPoints.count == 1 {
                    points = [first, first]
                } else if annotation.lineStyle == .wavy {
                    points = ScreenshotPenGeometry.wavePoints(canvasPoints, lineWidth: lineWidth, yAxisUp: true)
                } else {
                    points = ScreenshotPenGeometry.strokePoints(canvasPoints, lineWidth: lineWidth)
                }
                let path = NSBezierPath()
                path.move(to: CGPoint(x: points[0].x, y: points[0].y))
                for point in points.dropFirst() {
                    path.line(to: CGPoint(x: point.x, y: point.y))
                }
                if annotation.lineStyle == .dashed {
                    let dash = ScreenshotLineGeometry.dashPattern(lineWidth: lineWidth).map { CGFloat($0) }
                    path.setLineDash(dash, count: dash.count, phase: 0)
                }
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()

            case .rectangle:
                let rect = NSRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                let radius = CGFloat(annotation.rectangleCornerRadius(
                    selectionShortSide: shorter,
                    rectWidth: Double(rect.width),
                    rectHeight: Double(rect.height)
                ))
                let path = radius > 0
                    ? NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
                    : NSBezierPath(rect: rect)
                path.lineWidth = lineWidth
                path.stroke()

            case .mosaic, .eraser:
                continue

            case .ellipse:
                let rect = NSRect(
                    x: min(start.x, end.x),
                    y: min(start.y, end.y),
                    width: abs(end.x - start.x),
                    height: abs(end.y - start.y)
                )
                let path: NSBezierPath
                if annotation.lineStyle == .wavy {
                    let cx = Double(rect.midX)
                    let cy = Double(rect.midY)
                    let rx = Double(rect.width) / 2
                    let ry = Double(rect.height) / 2
                    let count = 72
                    let ovalPoints = (0...count).map { step -> ScreenshotPoint in
                        let angle = (Double(step) / Double(count)) * (2 * .pi)
                        return ScreenshotPoint(x: cx + rx * cos(angle), y: cy + ry * sin(angle))
                    }
                    let wave = ScreenshotPenGeometry.wavePoints(ovalPoints, lineWidth: lineWidth, yAxisUp: true)
                    path = NSBezierPath()
                    if let first = wave.first {
                        path.move(to: CGPoint(x: first.x, y: first.y))
                        for point in wave.dropFirst() {
                            path.line(to: CGPoint(x: point.x, y: point.y))
                        }
                        path.close()
                    }
                } else {
                    path = NSBezierPath(ovalIn: rect)
                    if annotation.lineStyle == .dashed {
                        let dash = ScreenshotLineGeometry.dashPattern(lineWidth: lineWidth).map { CGFloat($0) }
                        path.setLineDash(dash, count: dash.count, phase: 0)
                    }
                }
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()

            case .highlighter:
                let highlighterColor = NSColor(
                    calibratedRed: rgb.r,
                    green: rgb.g,
                    blue: rgb.b,
                    alpha: annotation.highlighterOpacity
                )
                if annotation.highlighterStyle == .rectangle {
                    let rect = NSRect(
                        x: min(start.x, end.x),
                        y: min(start.y, end.y),
                        width: abs(end.x - start.x),
                        height: abs(end.y - start.y)
                    )
                    highlighterColor.setFill()
                    NSBezierPath(rect: rect).fill()
                } else {
                    let canvasPoints = annotation.points.map {
                        ScreenshotPoint(
                            x: contentRect.minX + $0.x * contentRect.width,
                            y: contentRect.minY + (1 - $0.y) * contentRect.height
                        )
                    }
                    guard let first = canvasPoints.first else { continue }
                    let points = canvasPoints.count == 1
                        ? [first, first]
                        : ScreenshotPenGeometry.strokePoints(canvasPoints, lineWidth: lineWidth)
                    let path = NSBezierPath()
                    path.move(to: CGPoint(x: points[0].x, y: points[0].y))
                    for point in points.dropFirst() {
                        path.line(to: CGPoint(x: point.x, y: point.y))
                    }
                    path.lineWidth = lineWidth
                    path.lineCapStyle = .round
                    path.lineJoinStyle = .round
                    highlighterColor.setStroke()
                    path.stroke()
                }

            case .stepStamp:
                let stamp = ScreenshotStepStampGeometry.layout(
                    centerX: Double(start.x),
                    centerY: Double(start.y),
                    lineWidth: lineWidth
                )
                let circleRect = NSRect(
                    x: stamp.centerX - stamp.radius,
                    y: stamp.centerY - stamp.radius,
                    width: stamp.radius * 2,
                    height: stamp.radius * 2
                )
                let usesDark = ScreenshotSequenceBadgeGeometry.usesDarkLabel(on: annotation.color)
                let ringColor = usesDark
                    ? NSColor.black.withAlphaComponent(0.45)
                    : NSColor.white.withAlphaComponent(0.92)
                let ringRect = circleRect.insetBy(dx: -stamp.ringWidth / 2, dy: -stamp.ringWidth / 2)
                let ringPath = NSBezierPath(ovalIn: ringRect)
                ringPath.lineWidth = stamp.ringWidth
                ringColor.setStroke()
                ringPath.stroke()

                strokeColor.setFill()
                NSBezierPath(ovalIn: circleRect).fill()

                let label = "\(annotation.sequenceNumber ?? 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: stamp.fontSize, weight: .bold),
                    .foregroundColor: usesDark ? NSColor.black : NSColor.white
                ]
                let size = label.size(withAttributes: attrs)
                label.draw(
                    at: CGPoint(x: stamp.centerX - size.width / 2, y: stamp.centerY - size.height / 2),
                    withAttributes: attrs
                )

            case .arrow:
                let headLength = max(lineWidth * 3.5, shorter * 0.03)
                // 导出画布 y 轴向上，控制点需翻转法线才与预览同侧。
                let control = ScreenshotCurvedArrowGeometry.controlPoint(
                    startX: Double(start.x),
                    startY: Double(start.y),
                    endX: Double(end.x),
                    endY: Double(end.y),
                    curvature: annotation.curvature,
                    yAxisUp: true
                )
                let isCurved = annotation.curvature != 0
                if let arrow = ScreenshotArrowGeometry.layout(
                    startX: isCurved ? control.x : Double(start.x),
                    startY: isCurved ? control.y : Double(start.y),
                    endX: Double(end.x),
                    endY: Double(end.y),
                    headLength: headLength
                ) {
                    let shaft = NSBezierPath()
                    shaft.move(to: start)
                    let shaftEnd = CGPoint(x: arrow.shaftEnd.x, y: arrow.shaftEnd.y)
                    if isCurved {
                        let controlPoint = CGPoint(x: control.x, y: control.y)
                        // NSBezierPath 只有三次曲线，用等价控制点表达二次曲线。
                        shaft.curve(
                            to: shaftEnd,
                            controlPoint1: CGPoint(
                                x: start.x + (controlPoint.x - start.x) * 2 / 3,
                                y: start.y + (controlPoint.y - start.y) * 2 / 3
                            ),
                            controlPoint2: CGPoint(
                                x: shaftEnd.x + (controlPoint.x - shaftEnd.x) * 2 / 3,
                                y: shaftEnd.y + (controlPoint.y - shaftEnd.y) * 2 / 3
                            )
                        )
                    } else {
                        shaft.line(to: shaftEnd)
                    }
                    shaft.lineWidth = lineWidth
                    shaft.lineCapStyle = isCurved ? .round : .butt
                    shaft.lineJoinStyle = .miter
                    shaft.stroke()

                    let headPath = NSBezierPath()
                    headPath.move(to: CGPoint(x: arrow.tip.x, y: arrow.tip.y))
                    headPath.line(to: CGPoint(x: arrow.left.x, y: arrow.left.y))
                    headPath.line(to: CGPoint(x: arrow.right.x, y: arrow.right.y))
                    headPath.close()
                    headPath.fill()
                }

            case .text:
                let fontSize = max(10 * pointsToPixels, annotation.lineWidthNormalized * shorter)
                let string = ScreenshotTextLayout.attributedText(
                    annotation.text, sequenceNumber: annotation.sequenceNumber,
                    fontSize: fontSize, color: strokeColor
                )
                let textRect = CGRect(
                    x: start.x,
                    y: end.y,
                    width: max(1, end.x - start.x),
                    height: max(1, start.y - end.y)
                )
                string.draw(with: textRect, options: ScreenshotTextLayout.drawingOptions)
            }

            if annotation.kind.drawsSequenceBadge, let number = annotation.sequenceNumber {
                // 导出画布 y 轴向上，「上方」是 y 增大的方向。
                let badge = ScreenshotSequenceBadgeGeometry.layout(
                    startX: Double(start.x),
                    startY: Double(start.y),
                    selectionShortSide: shorter,
                    lineWidth: lineWidth,
                    topEdge: Double(contentRect.maxY),
                    yAxisUp: true
                )
                NSBezierPath(ovalIn: NSRect(
                    x: badge.centerX - badge.radius,
                    y: badge.centerY - badge.radius,
                    width: badge.radius * 2,
                    height: badge.radius * 2
                )).fill()
                let label = "\(number)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: badge.fontSize, weight: .bold),
                    .foregroundColor: ScreenshotSequenceBadgeGeometry.usesDarkLabel(on: annotation.color)
                        ? NSColor.black
                        : NSColor.white
                ]
                let size = label.size(withAttributes: attrs)
                label.draw(
                    at: CGPoint(x: badge.centerX - size.width / 2, y: badge.centerY - size.height / 2),
                    withAttributes: attrs
                )
            }
        }
    }

    private static func drawRestoreMask(
        _ annotation: ScreenshotAnnotation,
        cropped: CGImage,
        in contentRect: NSRect,
        imageWidth: Double,
        imageHeight: Double,
        context: CGContext
    ) {
        let canvasPoints = annotation.points.map {
            ScreenshotPoint(
                x: contentRect.minX + $0.x * contentRect.width,
                y: contentRect.minY + (1 - $0.y) * contentRect.height
            )
        }
        guard let first = canvasPoints.first else { return }
        let shorter = min(imageWidth, imageHeight)
        let lineWidth = max(1, annotation.lineWidthNormalized * shorter)
        let clipPath: CGPath?
        if canvasPoints.count == 1 {
            let r = lineWidth / 2
            clipPath = CGPath(
                ellipseIn: CGRect(x: first.x - r, y: first.y - r, width: lineWidth, height: lineWidth),
                transform: nil
            )
        } else {
            let points = ScreenshotPenGeometry.strokePoints(canvasPoints, lineWidth: lineWidth)
            let mutable = CGMutablePath()
            mutable.move(to: CGPoint(x: points[0].x, y: points[0].y))
            for point in points.dropFirst() {
                mutable.addLine(to: CGPoint(x: point.x, y: point.y))
            }
            clipPath = mutable.copy(
                strokingWithWidth: CGFloat(lineWidth),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4
            )
        }
        guard let clipPath else { return }
        context.saveGState()
        context.addPath(clipPath)
        context.clip()
        context.draw(cropped, in: contentRect)
        context.restoreGState()
    }

    private static func continuousRoundedPath(in rect: CGRect, radius: Double) -> CGPath {
        let maxRadius = min(Double(rect.width), Double(rect.height)) / 2
        let clamped = min(max(radius, 0), maxRadius)
        if clamped > 0.25 {
            return Path(
                roundedRect: rect,
                cornerRadius: CGFloat(clamped),
                style: .continuous
            ).cgPath
        }
        return CGPath(rect: rect, transform: nil)
    }

    private static func encode(rep: NSBitmapImageRep, format: ImageExportFormat) -> Data? {
        if format == .png, let data = rep.representation(using: .png, properties: [:]) {
            return data
        }
        guard let cgImage = rep.cgImage else { return nil }
        return ImageExportEncoder.encode(cgImage, format: format)
    }

    // MARK: - Backdrop & Window Chrome Framing

    private static func renderFramedCompose(
        cropped: CGImage,
        selectionWidthPoints: Double,
        scale: Double,
        annotations: [ScreenshotAnnotation],
        style: ScreenshotStyle,
        mosaicSample: CGImage?,
        format: ImageExportFormat
    ) -> Data? {
        let contentWidth = cropped.width
        let contentHeight = cropped.height
        let containsMosaic = annotations.contains(where: { $0.kind == .mosaic })
        guard !containsMosaic || mosaicSample != nil else { return nil }

        let framed = ScreenshotExportLayout.pixelAlignedFramedLayout(
            imageWidth: contentWidth,
            imageHeight: contentHeight,
            style: style,
            selectionWidthPoints: selectionWidthPoints
        )
        let padX = framed.paddingX
        let padY = framed.paddingY
        let chromeHeightPixels = framed.chromeHeight
        let cornerRadiusPixels = framed.cornerRadius
        let cardWidth = framed.cardWidth
        let cardHeight = framed.cardHeight
        let canvasWidth = framed.canvasWidth
        let canvasHeight = framed.canvasHeight
        guard canvasWidth > 0, canvasHeight > 0 else {
            return nil
        }

        let opaqueJPEGContext: CGContext?
        let alphaBitmap: NSBitmapImageRep?
        if format == .jpeg {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let cgContext = CGContext(
                data: nil,
                width: canvasWidth,
                height: canvasHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            ) else {
                return nil
            }
            opaqueJPEGContext = cgContext
            alphaBitmap = nil
        } else {
            guard let rep = makeBitmap(width: canvasWidth, height: canvasHeight) else {
                return nil
            }
            opaqueJPEGContext = nil
            alphaBitmap = rep
        }

        NSGraphicsContext.saveGraphicsState()
        let context: NSGraphicsContext?
        if let opaqueJPEGContext {
            context = NSGraphicsContext(cgContext: opaqueJPEGContext, flipped: false)
        } else if let alphaBitmap {
            context = NSGraphicsContext(bitmapImageRep: alphaBitmap)
        } else {
            context = nil
        }
        guard let context else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let cg = context.cgContext
        cg.setShouldAntialias(true)
        cg.setAllowsAntialiasing(true)
        cg.setFlatness(0.1)

        let canvasBounds = CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        if format == .jpeg {
            cg.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            cg.fill(canvasBounds)
        } else {
            cg.clear(canvasBounds)
        }

        if style.backdropPreset != .none {
            drawBackdropGradient(
                preset: style.backdropPreset,
                cropped: cropped,
                in: canvasBounds,
                context: cg
            )
        }

        let cardRect = CGRect(
            x: padX,
            y: padY,
            width: cardWidth,
            height: cardHeight
        )
        let cardPath = continuousRoundedPath(in: cardRect, radius: cornerRadiusPixels)

        if framed.shadowBlur > 0.25 {
            let blurPoints = framed.shadowBlur
            let inset: CGFloat = cornerRadiusPixels > 0.25 ? 0.75 : 0
            let casterRect = cardRect.insetBy(dx: inset, dy: inset)
            let casterPath = continuousRoundedPath(in: casterRect, radius: max(0, cornerRadiusPixels - Double(inset)))
            let shadowAlpha: CGFloat = style.backdropPreset.isLightSurface
                ? 0.22
                : (style.backdropPreset != .none ? 0.38 : 0.42)
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: -blurPoints * ScreenshotExportLayout.shadowOffsetPerBlur),
                blur: CGFloat(blurPoints),
                color: NSColor.black.withAlphaComponent(shadowAlpha).cgColor
            )
            cg.setFillColor(NSColor.black.cgColor)
            cg.addPath(casterPath)
            cg.fillPath()
            cg.restoreGState()
        }

        cg.saveGState()
        cg.addPath(cardPath)
        cg.clip()

        let imageRect = CGRect(
            x: cardRect.minX,
            y: cardRect.minY,
            width: CGFloat(contentWidth),
            height: CGFloat(contentHeight)
        )
        cg.draw(cropped, in: imageRect)
        drawAnnotationLayers(
            annotations,
            cropped: cropped,
            in: imageRect,
            imageWidth: Double(contentWidth),
            imageHeight: Double(contentHeight),
            pointsToPixels: scale,
            mosaicSample: mosaicSample,
            context: cg
        )

        if chromeHeightPixels > 0 {
            let chromeRect = CGRect(
                x: cardRect.minX,
                y: cardRect.minY + CGFloat(contentHeight),
                width: CGFloat(contentWidth),
                height: CGFloat(chromeHeightPixels)
            )
            drawWindowChrome(
                style.windowChrome,
                in: chromeRect,
                scale: scale,
                context: cg
            )
        }
        cg.restoreGState()

        if style.cardBorderEnabled {
            let lineWidth = max(1, CGFloat(scale))
            let inset = lineWidth / 2
            let strokeRect = cardRect.insetBy(dx: inset, dy: inset)
            let strokePath = continuousRoundedPath(
                in: strokeRect,
                radius: max(0, cornerRadiusPixels - Double(inset))
            )
            let borderColor = style.backdropPreset.isLightSurface
                ? NSColor.black.withAlphaComponent(0.14).cgColor
                : NSColor.white.withAlphaComponent(0.24).cgColor
            cg.saveGState()
            cg.addPath(strokePath)
            cg.setStrokeColor(borderColor)
            cg.setLineWidth(lineWidth)
            cg.strokePath()
            cg.restoreGState()
        }

        NSGraphicsContext.restoreGraphicsState()
        if let opaqueJPEGContext {
            guard let cgImage = opaqueJPEGContext.makeImage() else { return nil }
            return ImageExportEncoder.encode(cgImage, format: .jpeg)
        }
        guard let alphaBitmap else { return nil }
        return encode(rep: alphaBitmap, format: format)
    }

    private static func drawBackdropGradient(
        preset: ScreenshotBackdropPreset,
        cropped: CGImage,
        in rect: CGRect,
        context cg: CGContext
    ) {
        let stops = preset == .autoDominant
            ? dominantBackdropStops(for: cropped)
            : (preset.gradientRGBStops ?? ((0.18, 0.22, 0.30), (0.28, 0.32, 0.42)))

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let startColor = CGColor(
            colorSpace: colorSpace,
            components: [CGFloat(stops.start.0), CGFloat(stops.start.1), CGFloat(stops.start.2), 1.0]
        ) ?? NSColor.systemBlue.cgColor
        let endColor = CGColor(
            colorSpace: colorSpace,
            components: [CGFloat(stops.end.0), CGFloat(stops.end.1), CGFloat(stops.end.2), 1.0]
        ) ?? NSColor.systemTeal.cgColor

        guard let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [startColor, endColor] as CFArray,
            locations: [0.0, 1.0]
        ) else {
            return
        }
        cg.saveGState()
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        cg.restoreGState()
    }

    static func dominantBackdropStops(
        for image: CGImage
    ) -> (start: (Double, Double, Double), end: (Double, Double, Double)) {
        let side = 24
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cg = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return ((0.22, 0.34, 0.56), (0.38, 0.52, 0.72))
        }
        cg.interpolationQuality = .medium
        cg.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        var count = 0.0
        for y in 0..<side {
            for x in 0..<side {
                let isPerimeter = x < 3 || x >= side - 3 || y < 3 || y >= side - 3
                guard isPerimeter else { continue }
                let idx = (y * side + x) * 4
                let a = Double(pixels[idx + 3]) / 255.0
                guard a > 0.1 else { continue }
                sumR += min(1.0, (Double(pixels[idx]) / 255.0) / a)
                sumG += min(1.0, (Double(pixels[idx + 1]) / 255.0) / a)
                sumB += min(1.0, (Double(pixels[idx + 2]) / 255.0) / a)
                count += 1
            }
        }
        guard count > 0 else {
            return ((0.22, 0.34, 0.56), (0.38, 0.52, 0.72))
        }
        let r = sumR / count
        let g = sumG / count
        let b = sumB / count
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        if lum > 0.72 {
            // Bright UI captures look cleanest against a subtle tinted soft-slate gradient.
            return (
                (max(0.0, r * 0.72), max(0.0, g * 0.76), min(1.0, b * 0.85)),
                (max(0.0, r * 0.88), max(0.0, g * 0.90), min(1.0, b * 0.96))
            )
        }
        return (
            (max(0.08, r * 0.82), max(0.08, g * 0.82), max(0.10, b * 0.88)),
            (min(0.92, r * 1.18 + 0.10), min(0.92, g * 1.18 + 0.10), min(0.95, b * 1.24 + 0.14))
        )
    }

    private static func drawWindowChrome(
        _ chrome: ScreenshotWindowChrome,
        in rect: CGRect,
        scale: Double,
        context cg: CGContext
    ) {
        let isDark = chrome == .macosDark
        let topColor: NSColor
        let bottomColor: NSColor
        let borderColor: NSColor
        switch chrome {
        case .none:
            return
        case .macosLight:
            topColor = NSColor(srgbRed: 0.965, green: 0.968, blue: 0.976, alpha: 1)
            bottomColor = NSColor(srgbRed: 0.915, green: 0.922, blue: 0.935, alpha: 1)
            borderColor = NSColor.black.withAlphaComponent(0.10)
        case .macosDark:
            topColor = NSColor(srgbRed: 0.185, green: 0.192, blue: 0.215, alpha: 1)
            bottomColor = NSColor(srgbRed: 0.140, green: 0.145, blue: 0.165, alpha: 1)
            borderColor = NSColor.white.withAlphaComponent(0.10)
        case .minimalBar:
            topColor = NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 0.92)
            bottomColor = NSColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 0.92)
            borderColor = NSColor.white.withAlphaComponent(0.08)
        }

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        if let grad = CGGradient(
            colorsSpace: cs,
            colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            cg.saveGState()
            cg.clip(to: rect)
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
            cg.restoreGState()
        }

        cg.setFillColor(borderColor.cgColor)
        cg.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(1, CGFloat(scale * 0.5))))

        if chrome == .minimalBar {
            let pillWidth = min(rect.width * 0.22, CGFloat(46 * scale))
            let pillHeight = max(2, CGFloat(3.5 * scale))
            let pillRect = CGRect(
                x: rect.midX - pillWidth / 2,
                y: rect.midY - pillHeight / 2,
                width: pillWidth,
                height: pillHeight
            )
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillHeight / 2, cornerHeight: pillHeight / 2, transform: nil)
            cg.setFillColor(NSColor.white.withAlphaComponent(0.28).cgColor)
            cg.addPath(pillPath)
            cg.fillPath()
            return
        }

        let dotRadius = CGFloat(5.5 * scale)
        let dotSpacing = CGFloat(19 * scale)
        let startX = rect.minX + CGFloat(16 * scale)
        let centerY = rect.midY
        let colors: [NSColor] = [
            NSColor(srgbRed: 1.0, green: 0.373, blue: 0.341, alpha: 1),
            NSColor(srgbRed: 0.996, green: 0.737, blue: 0.180, alpha: 1),
            NSColor(srgbRed: 0.157, green: 0.784, blue: 0.251, alpha: 1)
        ]
        for (idx, dotColor) in colors.enumerated() {
            let cx = startX + CGFloat(idx) * dotSpacing
            let dotRect = CGRect(
                x: cx - dotRadius,
                y: centerY - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )
            cg.setFillColor(dotColor.cgColor)
            cg.fillEllipse(in: dotRect)
            if isDark {
                cg.setStrokeColor(NSColor.black.withAlphaComponent(0.22).cgColor)
            } else {
                cg.setStrokeColor(NSColor.black.withAlphaComponent(0.12).cgColor)
            }
            cg.setLineWidth(max(0.5, CGFloat(0.5 * scale)))
            cg.strokeEllipse(in: dotRect)
        }
    }
}
