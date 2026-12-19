import AppKit
import CoreGraphics
import Foundation
import PastePlusCore
import Vision

/// 完全离线运行的截图隐私自动打码器：
/// 在本地通过 Vision 人脸、聊天头像/昵称/顶栏布局以及常见敏感信息（邮箱、手机号、证件号、API 密钥）识别，
/// 自动生成马赛克标注，所有识别均在本机内存中完成。
enum ScreenshotChatPrivacyRedactor {
    nonisolated static func generateRedactionAnnotations(for image: CGImage) -> [ScreenshotAnnotation] {
        let faces = detectFaces(in: image)
        let avatarCandidates = detectMarginAvatarCandidates(in: image)
        let ocrBoxes = AgentRuntimeHost.recognizeTextBoxes(in: image).map { entry in
            ChatOCRTextBox(
                text: entry.text,
                box: ScreenshotNormalizedBox(
                    x: Double(entry.box.minX),
                    y: Double(entry.box.minY),
                    width: Double(entry.box.width),
                    height: Double(entry.box.height)
                )
            )
        }

        var boxes = ChatPrivacyRedactionPolicy.planRedactions(
            faces: faces,
            avatarCandidates: avatarCandidates,
            textBoxes: ocrBoxes
        )

        // 桌面端聊天窗口（例如带左侧会话列表的微信/飞书）中，头像可能位于画面中部偏左而非最外缘，
        // 对明确的人脸小头像予以保留补充。
        let desktopAvatarFaces = faces.filter { face in
            face.width >= 0.02 && face.width <= 0.14 && face.height >= 0.02 && face.height <= 0.16
        }
        boxes.append(contentsOf: desktopAvatarFaces)

        // 补充高置信度本地敏感信息（邮箱、手机号、身份证号、API 密钥/Token）。
        for entry in ocrBoxes where containsSensitivePII(entry.text) {
            let padded = ScreenshotNormalizedBox(
                x: entry.box.x - 0.004,
                y: entry.box.y - 0.004,
                width: entry.box.width + 0.008,
                height: entry.box.height + 0.008
            ).clamped()
            if padded.width > 0.01, padded.height > 0.008 {
                boxes.append(padded)
            }
        }

        let deduplicated = deduplicateBoxes(boxes)
        return deduplicated.map { box in
            ScreenshotAnnotation(
                kind: .mosaic,
                startX: box.x,
                startY: box.y,
                endX: box.maxX,
                endY: box.maxY,
                lineWidthNormalized: 0.02,
                color: .red
            )
        }
    }

    private nonisolated static func detectFaces(in image: CGImage) -> [ScreenshotNormalizedBox] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        let results = request.results ?? []
        return results.map { face in
            let vb = face.boundingBox
            let minY = 1.0 - vb.maxY
            // 略微外扩人脸框以完整覆盖头像框区域。
            let padX = vb.width * 0.25
            let padY = vb.height * 0.25
            return ScreenshotNormalizedBox(
                x: Double(vb.minX - padX),
                y: Double(minY - padY),
                width: Double(vb.width + padX * 2),
                height: Double(vb.height + padY * 2)
            ).clamped()
        }
    }

    /// 补充识别竖向聊天截图中非真人脸（卡通、风景、群图标）的左右侧边栏孤立方形/圆形头像块。
    /// 要求上下与内侧均为相对均匀的聊天背景，避免在宽屏桌面窗口的边栏、滚动条或边框上产生误报。
    private nonisolated static func detectMarginAvatarCandidates(in image: CGImage) -> [ScreenshotNormalizedBox] {
        guard image.width >= 120, image.height >= 160 else { return [] }
        let aspect = Double(image.height) / Double(max(image.width, 1))
        guard aspect >= 0.95 else { return [] }

        let gridW = 64
        let gridH = max(64, min(256, Int((Double(gridW) * Double(image.height) / Double(image.width)).rounded())))
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: gridW * gridH * 4)
        guard let cg = CGContext(
            data: &pixels,
            width: gridW,
            height: gridH,
            bitsPerComponent: 8,
            bytesPerRow: gridW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return []
        }
        cg.interpolationQuality = .medium
        cg.draw(image, in: CGRect(x: 0, y: 0, width: gridW, height: gridH))

        func pixelLuma(_ x: Int, _ y: Int) -> Double {
            let cx = min(max(x, 0), gridW - 1)
            let cy = min(max(y, 0), gridH - 1)
            let idx = (cy * gridW + cx) * 4
            return (0.299 * Double(pixels[idx]) + 0.587 * Double(pixels[idx + 1]) + 0.114 * Double(pixels[idx + 2])) / 255.0
        }

        var candidates: [ScreenshotNormalizedBox] = []
        let sideFrac = 0.085
        let boxH = max(0.035, min(0.11, sideFrac * Double(image.width) / Double(max(image.height, 1))))
        let tileW = max(4, Int((sideFrac * Double(gridW)).rounded()))
        let tileH = max(4, Int((boxH * Double(gridH)).rounded()))

        let leftX = Int((0.025 * Double(gridW)).rounded())
        let rightX = Int((0.89 * Double(gridW)).rounded())
        let marginConfigs: [(startX: Int, innerSampleX: Int)] = [
            (leftX, min(gridW - 1, leftX + tileW + 2)),
            (rightX, max(0, rightX - 2))
        ]

        for config in marginConfigs {
            var y = Int((0.10 * Double(gridH)).rounded())
            let maxY = gridH - tileH - 3
            while y < maxY {
                var sum = 0.0
                var sumSq = 0.0
                var count = 0.0
                for dy in 0..<tileH {
                    for dx in 0..<tileW {
                        let l = pixelLuma(config.startX + dx, y + dy)
                        sum += l
                        sumSq += l * l
                        count += 1
                    }
                }
                let mean = sum / max(count, 1)
                let variance = max(0, (sumSq / max(count, 1)) - mean * mean)
                let midX = config.startX + tileW / 2
                let midY = y + tileH / 2
                let bgInner = pixelLuma(config.innerSampleX, midY)
                let bgAbove = pixelLuma(midX, max(0, y - 2))
                let bgBelow = pixelLuma(midX, min(gridH - 1, y + tileH + 1))

                // 真实头像块需具备高内部纹理、与内侧聊天底色明显区分，且上下存在聊天背景留白（过滤连续边栏/滚动条）。
                let innerDiff = abs(mean - bgInner)
                let aboveBgCloseToInner = abs(bgAbove - bgInner) < 0.09
                let belowBgCloseToInner = abs(bgBelow - bgInner) < 0.09
                let isolatedVertically = (aboveBgCloseToInner && abs(mean - bgAbove) > 0.08)
                    || (belowBgCloseToInner && abs(mean - bgBelow) > 0.08)

                if variance > 0.03 && innerDiff > 0.12 && isolatedVertically {
                    candidates.append(
                        ScreenshotNormalizedBox(
                            x: Double(config.startX) / Double(gridW),
                            y: Double(y) / Double(gridH),
                            width: Double(tileW) / Double(gridW),
                            height: Double(tileH) / Double(gridH)
                        ).clamped()
                    )
                    y += tileH + 3
                } else {
                    y += max(2, tileH / 2)
                }
            }
        }
        return Array(candidates.prefix(12))
    }

    private nonisolated static let piiPatterns: [NSRegularExpression] = [
        // Email address
        #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
        // Chinese mobile number (11 digits, optionally separated)
        #"(?<!\d)1[3-9]\d[-\s]?\d{4}[-\s]?\d{4}(?!\d)"#,
        // Chinese 18-digit Resident ID
        #"(?<!\d)[1-9]\d{5}(19|20)\d{2}(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])\d{3}[\dXx](?!\d)"#,
        // Common API keys & bearer tokens
        #"\b(sk-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|Bearer\s+[A-Za-z0-9._-]{20,})\b"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: []) }

    private nonisolated static func containsSensitivePII(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return piiPatterns.contains { $0.firstMatch(in: trimmed, options: [], range: range) != nil }
    }

    private nonisolated static func deduplicateBoxes(_ boxes: [ScreenshotNormalizedBox]) -> [ScreenshotNormalizedBox] {
        var result: [ScreenshotNormalizedBox] = []
        for raw in boxes {
            let candidate = raw.clamped()
            guard candidate.width > 0.005, candidate.height > 0.005 else { continue }
            let isDuplicate = result.contains { existing in
                let ix = max(0, min(existing.maxX, candidate.maxX) - max(existing.minX, candidate.minX))
                let iy = max(0, min(existing.maxY, candidate.maxY) - max(existing.minY, candidate.minY))
                let inter = ix * iy
                guard inter > 0 else { return false }
                let minArea = min(existing.width * existing.height, candidate.width * candidate.height)
                return minArea > 0 && (inter / minArea) >= 0.55
            }
            if !isDuplicate {
                result.append(candidate)
            }
        }
        return result.sorted { lhs, rhs in
            if abs(lhs.minY - rhs.minY) > 0.002 {
                return lhs.minY < rhs.minY
            }
            return lhs.minX < rhs.minX
        }
    }
}
