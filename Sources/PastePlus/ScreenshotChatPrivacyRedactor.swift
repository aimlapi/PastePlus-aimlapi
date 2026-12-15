import AppKit
import CoreGraphics
import Foundation
import PastePlusCore
import Vision

/// 完全离线运行的聊天截图隐私自动打码器：
/// 在本地通过 Vision 人脸与文本行布局识别，自动定位头像、昵称与会话顶栏并生成马赛克标注，
/// 故意保留居中的时间戳与聊天正文气泡内容，所有识别均在本机内存中完成。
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

        let boxes = ChatPrivacyRedactionPolicy.planRedactions(
            faces: faces,
            avatarCandidates: avatarCandidates,
            textBoxes: ocrBoxes
        )
        return boxes.map { box in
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
                x: max(0, Double(vb.minX - padX)),
                y: max(0, Double(minY - padY)),
                width: min(1, Double(vb.width + padX * 2)),
                height: min(1, Double(vb.height + padY * 2))
            ).clamped()
        }
    }

    /// 补充识别非真人脸（卡通、风景、群图标）的左右侧边栏方形/圆形头像块。
    private nonisolated static func detectMarginAvatarCandidates(in image: CGImage) -> [ScreenshotNormalizedBox] {
        guard image.width >= 80, image.height >= 80 else { return [] }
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
        // 翻转 Y 使其与左上角原点一致，方便直接映射归一化坐标。
        cg.translateBy(x: 0, y: CGFloat(gridH))
        cg.scaleBy(x: 1, y: -1)
        cg.interpolationQuality = .medium
        cg.draw(image, in: CGRect(x: 0, y: 0, width: gridW, height: gridH))

        func pixelLuma(_ x: Int, _ y: Int) -> Double {
            let cx = min(max(x, 0), gridW - 1)
            let cy = min(max(y, 0), gridH - 1)
            let idx = (cy * gridW + cx) * 4
            return (0.299 * Double(pixels[idx]) + 0.587 * Double(pixels[idx + 1]) + 0.114 * Double(pixels[idx + 2])) / 255.0
        }

        // 在左右两个边栏列窗口（0.02...0.14 与 0.86...0.98）扫描高细节度微块。
        var candidates: [ScreenshotNormalizedBox] = []
        let sideFrac = 0.075
        let boxH = max(0.035, min(0.11, sideFrac * Double(image.width) / Double(max(image.height, 1))))
        let tileW = max(3, Int((sideFrac * Double(gridW)).rounded()))
        let tileH = max(3, Int((boxH * Double(gridH)).rounded()))

        let marginXPositions = [Int((0.025 * Double(gridW)).rounded()), Int((0.90 * Double(gridW)).rounded())]
        for startX in marginXPositions {
            var y = Int((0.09 * Double(gridH)).rounded())
            let maxY = gridH - tileH - 2
            while y < maxY {
                var sum = 0.0
                var sumSq = 0.0
                var count = 0.0
                for dy in 0..<tileH {
                    for dx in 0..<tileW {
                        let l = pixelLuma(startX + dx, y + dy)
                        sum += l
                        sumSq += l * l
                        count += 1
                    }
                }
                let mean = sum / max(count, 1)
                let variance = max(0, (sumSq / max(count, 1)) - mean * mean)
                // 头像区域通常同时具备明显内部纹理（方差）以及与相邻空白背景的亮度差。
                let bgRight = pixelLuma(min(gridW - 1, startX + tileW + 2), y + tileH / 2)
                let bgLeft = pixelLuma(max(0, startX - 2), y + tileH / 2)
                let edgeDiff = max(abs(mean - bgRight), abs(mean - bgLeft))
                if variance > 0.015 && edgeDiff > 0.08 {
                    candidates.append(
                        ScreenshotNormalizedBox(
                            x: Double(startX) / Double(gridW),
                            y: Double(y) / Double(gridH),
                            width: Double(tileW) / Double(gridW),
                            height: Double(tileH) / Double(gridH)
                        ).clamped()
                    )
                    y += tileH + 2
                } else {
                    y += max(2, tileH / 2)
                }
            }
        }
        return candidates
    }
}
