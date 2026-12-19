import AppKit
import PastePlusCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CollageRenderer {
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func render(
        template: CollageTemplate,
        images: [Int: NSImage],
        placements: [Int: CollageImagePlacement] = [:],
        style: CollageStyle = .default,
        backgroundImage: NSImage? = nil,
        scale: CollageExportScale,
        format: ImageExportFormat
    ) -> Data? {
        let size = CollageExportSize.pixelSize(aspect: template.aspect, scale: scale)
        let width = size.width
        let height = size.height
        guard width > 0, height > 0 else {
            return nil
        }

        let canvas = NSRect(x: 0, y: 0, width: width, height: height)
        let canvasRadius = CollageStyleLayout.scaledLength(style.canvasCornerRadius, exportScale: scale)
        let slotRadius = CollageStyleLayout.scaledLength(style.slotCornerRadius, exportScale: scale)
        let borderWidth = CollageStyleLayout.scaledLength(style.borderWidth, exportScale: scale)
        let isOpaqueCanvas = format == .jpeg
            || (style.backgroundColor.a >= 0.999 && canvasRadius <= 0.5)
        let bitmapInfo: UInt32 = isOpaqueCanvas
            ? (CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
            : (CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let cgContext = CGContext(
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

        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(cgContext: cgContext, flipped: false)
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        if format == .jpeg {
            NSColor.white.setFill()
            canvas.fill()
        } else if !isOpaqueCanvas {
            cgContext.clear(canvas)
        }

        context.saveGraphicsState()
        if canvasRadius > 0.5 {
            NSBezierPath(roundedRect: canvas, xRadius: canvasRadius, yRadius: canvasRadius).addClip()
        }

        // Background color
        if style.backgroundColor.a > 0.001 {
            nsColor(style.backgroundColor).setFill()
            canvas.fill()
        }

        // Background image (aspect fill)
        if let backgroundImage {
            drawAspectFill(image: backgroundImage, in: canvas, placement: .identity, flipsY: true)
        }

        let laidOut = CollageStyleLayout.layoutSlots(
            template: template,
            canvasWidth: Double(width),
            canvasHeight: Double(height),
            style: style,
            exportScale: scale
        )

        for slot in laidOut {
            // Top-left → AppKit bottom-left
            let slotRect = NSRect(
                x: slot.x,
                y: Double(height) - slot.y - slot.height,
                width: slot.width,
                height: slot.height
            )
            if let image = images[slot.id] {
                draw(
                    image: image,
                    in: slotRect,
                    placement: placements[slot.id] ?? .identity,
                    cornerRadius: slotRadius,
                    flipsY: true
                )
            }
            if borderWidth > 0.25 {
                drawSlotBorder(
                    in: slotRect,
                    cornerRadius: slotRadius,
                    width: borderWidth,
                    color: style.borderColor
                )
            }
        }

        context.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = cgContext.makeImage() else {
            return nil
        }
        return ImageExportEncoder.encode(cgImage, format: format)
    }

    /// - Parameter flipsY: when true (AppKit bottom-left), positive UI `offsetY` moves the image downward.
    static func draw(
        image: NSImage,
        in rect: NSRect,
        placement: CollageImagePlacement,
        cornerRadius: Double = 0,
        flipsY: Bool
    ) {
        guard rect.width > 0, rect.height > 0 else {
            return
        }
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0 else {
            return
        }

        let drawSize = CollagePlacementMath.drawSize(
            imageWidth: Double(imageSize.width),
            imageHeight: Double(imageSize.height),
            slotWidth: Double(rect.width),
            slotHeight: Double(rect.height),
            placement: placement
        )
        let offset = CollagePlacementMath.centerOffset(
            placement: placement,
            drawWidth: drawSize.width,
            drawHeight: drawSize.height,
            slotWidth: Double(rect.width),
            slotHeight: Double(rect.height)
        )
        let ox = offset.x
        let oy = flipsY ? -offset.y : offset.y
        let drawRect = NSRect(
            x: Double(rect.midX) - drawSize.width / 2 + ox,
            y: Double(rect.midY) - drawSize.height / 2 + oy,
            width: drawSize.width,
            height: drawSize.height
        )

        NSGraphicsContext.current?.saveGraphicsState()
        if cornerRadius > 0.5 {
            NSBezierPath(
                roundedRect: rect,
                xRadius: min(cornerRadius, Double(rect.width) / 2),
                yRadius: min(cornerRadius, Double(rect.height) / 2)
            ).addClip()
        } else {
            rect.clip()
        }
        image.draw(
            in: drawRect,
            from: NSRect(origin: .zero, size: imageSize),
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    private static func drawAspectFill(
        image: NSImage,
        in rect: NSRect,
        placement: CollageImagePlacement,
        flipsY: Bool
    ) {
        draw(image: image, in: rect, placement: placement, cornerRadius: 0, flipsY: flipsY)
    }

    private static func drawSlotBorder(
        in rect: NSRect,
        cornerRadius: Double,
        width: Double,
        color: CollageColorRGBA
    ) {
        let path: NSBezierPath
        if cornerRadius > 0.5 {
            path = NSBezierPath(
                roundedRect: rect.insetBy(dx: width / 2, dy: width / 2),
                xRadius: min(cornerRadius, Double(rect.width) / 2),
                yRadius: min(cornerRadius, Double(rect.height) / 2)
            )
        } else {
            path = NSBezierPath(rect: rect.insetBy(dx: width / 2, dy: width / 2))
        }
        path.lineWidth = width
        nsColor(color).setStroke()
        path.stroke()
    }

    private static func nsColor(_ color: CollageColorRGBA) -> NSColor {
        NSColor(
            srgbRed: color.r,
            green: color.g,
            blue: color.b,
            alpha: color.a
        )
    }

    // MARK: - Smart Long-Image Pager

    /// 单张长图导出最大像素预算（80 MP，与 Windows 端一致），避免超长图整幅解码触发 GB 级峰值内存。
    private static let maxLongImageExportPixels: Int64 = 80_000_000

    struct LongImagePagerAnalysis: Equatable, Sendable {
        let path: String
        let pixelWidth: Int
        let pixelHeight: Int
        let aspect: LongImagePageAspectRatio
        let slices: [LongImagePageSlice]
        let rowEnergies: [Double]
        let analysisHeight: Int
    }

    /// 复用已采样的行能量轮廓重新切页（切换目标比例时免重读、免重解码）。
    static func replanLongImagePages(
        from analysis: LongImagePagerAnalysis,
        aspect: LongImagePageAspectRatio
    ) -> LongImagePagerAnalysis {
        let slices = planSlicesFromEnergies(
            pixelWidth: analysis.pixelWidth,
            pixelHeight: analysis.pixelHeight,
            analysisHeight: analysis.analysisHeight,
            rowEnergies: analysis.rowEnergies,
            aspect: aspect
        )
        return LongImagePagerAnalysis(
            path: analysis.path,
            pixelWidth: analysis.pixelWidth,
            pixelHeight: analysis.pixelHeight,
            aspect: aspect,
            slices: slices,
            rowEnergies: analysis.rowEnergies,
            analysisHeight: analysis.analysisHeight
        )
    }

    private static func planSlicesFromEnergies(
        pixelWidth: Int,
        pixelHeight: Int,
        analysisHeight: Int,
        rowEnergies: [Double],
        aspect: LongImagePageAspectRatio
    ) -> [LongImagePageSlice] {
        if analysisHeight == pixelHeight {
            return LongImagePagePlanner.planPages(
                imageWidth: pixelWidth,
                imageHeight: pixelHeight,
                rowEnergies: rowEnergies,
                aspect: aspect
            )
        }
        let scaleY = Double(analysisHeight) / Double(max(1, pixelHeight))
        let effectiveWidth = max(1, Int((Double(pixelWidth) * scaleY).rounded()))
        let sampledSlices = LongImagePagePlanner.planPages(
            imageWidth: effectiveWidth,
            imageHeight: analysisHeight,
            rowEnergies: rowEnergies,
            aspect: aspect
        )
        var remapped: [LongImagePageSlice] = []
        var previousEnd = 0
        for (index, slice) in sampledSlices.enumerated() {
            let startY = index == 0 ? 0 : previousEnd
            if startY >= pixelHeight { break }
            let endY: Int
            if index == sampledSlices.count - 1 {
                endY = pixelHeight
            } else {
                let remainingNonFinal = sampledSlices.count - 1 - index
                let maxAllowedEnd = max(startY + 1, pixelHeight - remainingNonFinal)
                let scaledEnd = Int((Double(slice.endY) / scaleY).rounded())
                endY = min(maxAllowedEnd, max(startY + 1, scaledEnd))
            }
            remapped.append(LongImagePageSlice(index: remapped.count, startY: startY, height: endY - startY))
            previousEnd = endY
        }
        return remapped
    }

    private static func orientedCGImage(
        from source: CGImageSource,
        maxPixelSize: Int? = nil
    ) -> (cgImage: CGImage, pixelWidth: Int, pixelHeight: Int)? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rawWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let rawHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let isTransposed = (5...8).contains(orientation)
        let fullWidth = isTransposed ? rawHeight : rawWidth
        let fullHeight = isTransposed ? rawWidth : rawHeight
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]

        if fullWidth > 0, fullHeight > 0 {
            let maxFullEdge = max(fullWidth, fullHeight)
            let needsTransformOrCap = orientation != 1 || (maxPixelSize.map { maxFullEdge > $0 } ?? false)
            if needsTransformOrCap {
                let targetMax = maxPixelSize.map { min(maxFullEdge, $0) } ?? maxFullEdge
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCache: false,
                    kCGImageSourceThumbnailMaxPixelSize: max(1, targetMax)
                ]
                if let oriented = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
                    return (oriented, fullWidth, fullHeight)
                }
            }
            if let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions as CFDictionary) {
                return (cgImage, fullWidth, fullHeight)
            }
        }

        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions as CFDictionary) else {
            return nil
        }
        return (cgImage, max(1, cgImage.width), max(1, cgImage.height))
    }

    static func analyzeLongImagePages(
        at path: String,
        aspect: LongImagePageAspectRatio
    ) -> LongImagePagerAnalysis? {
        guard !Task.isCancelled else { return nil }
        let url = URL(fileURLWithPath: path)
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
              let decoded = orientedCGImage(from: source, maxPixelSize: 16_384) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }

        let cgImage = decoded.cgImage
        let pixelWidth = max(1, decoded.pixelWidth)
        let pixelHeight = max(1, decoded.pixelHeight)
        let analysisWidth = min(pixelWidth, 256)
        let analysisHeight = min(pixelHeight, 16_384)
        let bytesPerRow = analysisWidth * 4
        var buffer = [UInt8](repeating: 255, count: analysisHeight * bytesPerRow)

        let rendered: Bool = autoreleasepool {
            guard let context = buffer.withUnsafeMutableBytes({ raw -> CGContext? in
                CGContext(
                    data: raw.baseAddress,
                    width: analysisWidth,
                    height: analysisHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: sRGBColorSpace,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                )
            }) else {
                return false
            }
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: analysisWidth, height: analysisHeight))
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: analysisWidth, height: analysisHeight))
            return true
        }
        guard rendered, !Task.isCancelled else {
            return nil
        }

        let rowEnergies = buffer.withUnsafeBufferPointer { ptr in
            LongImagePagePlanner.computeRowEnergyProfile(
                pixels: ptr,
                width: analysisWidth,
                height: analysisHeight,
                bytesPerRow: bytesPerRow
            )
        }

        let finalSlices = planSlicesFromEnergies(
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            analysisHeight: analysisHeight,
            rowEnergies: rowEnergies,
            aspect: aspect
        )

        return LongImagePagerAnalysis(
            path: path,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            aspect: aspect,
            slices: finalSlices,
            rowEnergies: rowEnergies,
            analysisHeight: analysisHeight
        )
    }

    static func exportLongImageSlices(
        at path: String,
        slices: [LongImagePageSlice],
        format: ImageExportFormat,
        onlyIndex: Int? = nil
    ) -> [(slice: LongImagePageSlice, data: Data)]? {
        var results: [(slice: LongImagePageSlice, data: Data)] = []
        let ok = exportLongImageSlices(
            at: path,
            slices: slices,
            format: format,
            onlyIndex: onlyIndex
        ) { slice, data in
            results.append((slice: slice, data: data))
        }
        return ok ? results : nil
    }

    static func exportLongImageSlices(
        at path: String,
        slices: [LongImagePageSlice],
        format: ImageExportFormat,
        onlyIndex: Int? = nil,
        onSlice: (LongImagePageSlice, Data) throws -> Void
    ) -> Bool {
        guard !slices.isEmpty else {
            return false
        }
        let url = URL(fileURLWithPath: path)
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return false
        }
        // 按 80 MP 预算按需限制最大解码边长，防止超巨幅图片整幅解码撑爆内存。
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawW = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let rawH = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let totalPixels = Int64(rawW) * Int64(rawH)
        let cappedMaxEdge: Int?
        if totalPixels > maxLongImageExportPixels, rawW > 0, rawH > 0 {
            let scale = sqrt(Double(maxLongImageExportPixels) / Double(totalPixels))
            cappedMaxEdge = max(1, Int((Double(max(rawW, rawH)) * scale).rounded(.down)))
        } else {
            cappedMaxEdge = nil
        }
        guard let decoded = orientedCGImage(from: source, maxPixelSize: cappedMaxEdge) else {
            return false
        }
        let cgImage = decoded.cgImage
        let coordScaleY = Double(cgImage.height) / Double(max(1, decoded.pixelHeight))

        let targetSlices: [LongImagePageSlice]
        if let onlyIndex {
            guard let matched = slices.first(where: { $0.index == onlyIndex }) else {
                return false
            }
            targetSlices = [matched]
        } else {
            targetSlices = slices
        }

        for slice in targetSlices {
            guard !Task.isCancelled else { return false }
            let success: Bool = autoreleasepool {
                let scaledStart = Int((Double(slice.startY) * coordScaleY).rounded(.down))
                let scaledHeight = Int((Double(slice.height) * coordScaleY).rounded())
                let clampedStart = min(max(scaledStart, 0), max(0, cgImage.height - 1))
                let clampedHeight = min(max(scaledHeight, 1), cgImage.height - clampedStart)
                let cropRect = CGRect(x: 0, y: clampedStart, width: cgImage.width, height: clampedHeight)
                guard let cropped = cgImage.cropping(to: cropRect) else {
                    return false
                }

                let outputImage: CGImage
                if format == .jpeg && ImageExportEncoder.hasAlpha(cropped) {
                    guard let opaque = flattenOntoWhite(cropped) else {
                        return false
                    }
                    outputImage = opaque
                } else {
                    outputImage = cropped
                }

                guard let data = ImageExportEncoder.encode(outputImage, format: format) else {
                    return false
                }
                do {
                    try onSlice(slice, data)
                    return true
                } catch {
                    return false
                }
            }
            if !success {
                return false
            }
        }

        return true
    }

    private static func flattenOntoWhite(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGBColorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }
}
