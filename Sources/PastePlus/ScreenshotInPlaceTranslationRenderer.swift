import AppKit
import CoreGraphics
import Foundation
import PastePlusCore

/// 将 OCR 行译文直接回填至原图对应文字块位置，渲染「原位译文图」。
enum ScreenshotInPlaceTranslationRenderer {
    static func render(
        cropped: CGImage,
        blocks: [StructuredOCRBlock],
        translatedLines: [String]
    ) -> (image: NSImage, pngData: Data)? {
        guard let rendered = renderCGImage(
            cropped: cropped,
            blocks: blocks,
            translatedLines: translatedLines
        ) else {
            return nil
        }
        let size = NSSize(width: rendered.cgImage.width, height: rendered.cgImage.height)
        return (NSImage(cgImage: rendered.cgImage, size: size), rendered.pngData)
    }

    static func renderCGImage(
        cropped: CGImage,
        blocks: [StructuredOCRBlock],
        translatedLines: [String]
    ) -> (cgImage: CGImage, pngData: Data)? {
        guard let outCG = renderCGImageOnly(
            cropped: cropped,
            blocks: blocks,
            translatedLines: translatedLines
        ),
              let pngData = ImageExportEncoder.encode(outCG, format: .png) else {
            return nil
        }
        return (outCG, pngData)
    }

    static func renderCGImageOnly(
        cropped: CGImage,
        blocks: [StructuredOCRBlock],
        translatedLines: [String]
    ) -> CGImage? {
        guard cropped.width > 0,
              cropped.height > 0,
              !blocks.isEmpty,
              !translatedLines.isEmpty else {
            return nil
        }

        let width = cropped.width
        let height = cropped.height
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
        rep.size = NSSize(width: width, height: height)

        let thumbnailPixels = makeSampledPixels(for: cropped, side: 64)

        NSGraphicsContext.saveGraphicsState()
        guard let nsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = nsContext
        nsContext.imageInterpolation = .high
        let cg = nsContext.cgContext
        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        cg.draw(cropped, in: fullRect)

        let lineCount = min(blocks.count, translatedLines.count)
        for index in 0..<lineCount {
            if Task.isCancelled {
                NSGraphicsContext.restoreGraphicsState()
                return nil
            }
            let block = blocks[index]
            let translated = translatedLines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translated.isEmpty else { continue }

            // 转换为左下角原点像素坐标进行绘制。
            let boxX = CGFloat(block.x) * CGFloat(width)
            let boxYTop = CGFloat(block.y) * CGFloat(height)
            let boxW = max(12, CGFloat(block.width) * CGFloat(width))
            let boxH = max(10, CGFloat(block.height) * CGFloat(height))
            let boxYBottom = CGFloat(height) - boxYTop - boxH

            let padX = max(2, min(8, boxH * 0.16))
            let padY = max(1, min(5, boxH * 0.12))
            let patchRect = CGRect(
                x: max(0, boxX - padX),
                y: max(0, boxYBottom - padY),
                width: min(CGFloat(width) - max(0, boxX - padX), boxW + padX * 2),
                height: min(CGFloat(height) - max(0, boxYBottom - padY), boxH + padY * 2)
            )

            let bgColor = sampledBackgroundColor(
                normalizedBox: block,
                thumbnailPixels: thumbnailPixels,
                side: 64
            )
            let bgLum = bgColor.luminance
            let textColor = bgLum > 0.56
                ? NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
                : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1)

            let patchPath = CGPath(
                roundedRect: patchRect,
                cornerWidth: min(4, patchRect.height * 0.22),
                cornerHeight: min(4, patchRect.height * 0.22),
                transform: nil
            )
            cg.saveGState()
            cg.setFillColor(bgColor.nsColor.withAlphaComponent(0.95).cgColor)
            cg.addPath(patchPath)
            cg.fillPath()
            cg.restoreGState()

            drawFittedText(
                translated,
                in: patchRect.insetBy(dx: padX * 0.6, dy: padY * 0.4),
                textColor: textColor,
                baseHeight: boxH
            )
        }

        NSGraphicsContext.restoreGraphicsState()

        return rep.cgImage
    }

    private static func drawFittedText(
        _ text: String,
        in rect: CGRect,
        textColor: NSColor,
        baseHeight: CGFloat
    ) {
        guard rect.width > 4, rect.height > 4 else { return }
        var fontSize = max(9, min(baseHeight * 0.80, 48))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        var attrs: [NSAttributedString.Key: Any] = [:]
        var measuredSize = CGSize.zero
        for _ in 0..<8 {
            attrs = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]
            measuredSize = (text as NSString).size(withAttributes: attrs)
            if measuredSize.width <= rect.width + 1 || fontSize <= 8.5 {
                break
            }
            let ratio = max(0.6, min(0.92, rect.width / max(measuredSize.width, 1)))
            fontSize = max(8.5, fontSize * ratio)
        }

        let drawRect = CGRect(
            x: rect.minX,
            y: rect.midY - measuredSize.height / 2,
            width: rect.width,
            height: min(rect.height + 4, measuredSize.height + 2)
        )
        (text as NSString).draw(in: drawRect, withAttributes: attrs)
    }

    private static func makeSampledPixels(for image: CGImage, side: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return pixels
        }
        cg.interpolationQuality = .low
        cg.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels
    }

    private static func sampledBackgroundColor(
        normalizedBox: StructuredOCRBlock,
        thumbnailPixels: [UInt8],
        side: Int
    ) -> (nsColor: NSColor, luminance: Double) {
        let minX = max(0, min(side - 1, Int((normalizedBox.x * Double(side)).rounded())))
        let maxX = max(minX, min(side - 1, Int(((normalizedBox.x + normalizedBox.width) * Double(side)).rounded())))
        let minY = max(0, min(side - 1, Int((normalizedBox.y * Double(side)).rounded())))
        let maxY = max(minY, min(side - 1, Int(((normalizedBox.y + normalizedBox.height) * Double(side)).rounded())))

        let samplePoints: [(Int, Int)] = [
            (max(0, minX - 1), minY),
            (min(side - 1, maxX + 1), minY),
            (minX, max(0, minY - 1)),
            (maxX, min(side - 1, maxY + 1))
        ]

        var totalR = 0.0
        var totalG = 0.0
        var totalB = 0.0
        var validCount = 0.0
        for (px, py) in samplePoints {
            let idx = (py * side + px) * 4
            let a = Double(thumbnailPixels[idx + 3]) / 255.0
            guard a > 0.01 else { continue }
            totalR += min(1.0, (Double(thumbnailPixels[idx]) / 255.0) / a)
            totalG += min(1.0, (Double(thumbnailPixels[idx + 1]) / 255.0) / a)
            totalB += min(1.0, (Double(thumbnailPixels[idx + 2]) / 255.0) / a)
            validCount += 1
        }
        guard validCount > 0 else {
            return (NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0), 1.0)
        }
        let r = totalR / validCount
        let g = totalG / validCount
        let b = totalB / validCount
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        return (NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0), lum)
    }
}
