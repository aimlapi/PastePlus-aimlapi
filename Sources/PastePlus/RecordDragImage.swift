import AppKit
import SwiftUI

/// 拎起来的卡片跟着光标走时的样子。
@MainActor
enum RecordDragImage {
    private static let margin: CGFloat = 20
    /// 太大的卡片拖着走既碍事，合成也更耗时。
    private static let maximumEdge: CGFloat = 220

    /// - Parameters:
    ///   - corner: 卡片的圆角，图按它裁切，四周的阴影和背景不会带走。
    ///   - count: 一起拎起来的条数。
    static func lifted(_ card: NSImage, corner: CGFloat, count: Int) -> NSImage {
        let size = ClotheslineDragPayload.fittedSize(card.size, maxEdge: max(maximumEdge, card.size.width > card.size.height * 3 ? 300 : 0))
        let radius = max(corner, 0) * size.width / max(card.size.width, 1)
        // 矮长的一行转太多会显得很斜。
        let tilt: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : size.width > size.height * 3 ? 1.2 : 3
        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
        return bitmap(canvas) { context in
            context.translateBy(x: canvas.width / 2, y: canvas.height / 2)
            context.rotate(by: tilt * .pi / 180)
            let rect = NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            if count > 1 {
                for step in stride(from: CGFloat(min(count - 1, 2)), to: 0, by: -1) {
                    context.saveGState()
                    context.rotate(by: -step * tilt * 1.4 * .pi / 180)
                    context.translateBy(x: step * 3, y: -step * 3)
                    context.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor.black.withAlphaComponent(0.18).cgColor)
                    NSColor(PanelDesign.bgElevated).setFill()
                    let behind = NSBezierPath(roundedRect: rect, xRadius: max(radius, 10), yRadius: max(radius, 10))
                    behind.fill()
                    context.setShadow(offset: .zero, blur: 0)
                    NSColor(PanelDesign.hairline).setStroke()
                    behind.lineWidth = 1
                    behind.stroke()
                    context.restoreGState()
                }
            }
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -7), blur: 14, color: NSColor.black.withAlphaComponent(0.3).cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            shape.addClip()
            // 选中的卡片、流光玻璃主题的卡片是半透明的，不垫底色的话，下面卡片的文字会透上来。
            NSColor(PanelDesign.bgElevated).withAlphaComponent(1).setFill()
            shape.fill()
            card.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            context.endTransparencyLayer()
            context.restoreGState()
            if count > 1 { badge(count, at: NSPoint(x: rect.maxX - 6, y: rect.maxY - 6)) }
        }
    }

    private static func badge(_ count: Int, at center: NSPoint) {
        let text = NSAttributedString(string: "\(count)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let rect = NSRect(x: center.x - max(size.width + 12, 24) / 2, y: center.y - 12, width: max(size.width + 12, 24), height: 24)
        let pill = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        NSColor(PanelDesign.danger).setFill()
        pill.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        pill.lineWidth = 1.5
        pill.stroke()
        text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    /// 画成 2 倍的位图：拖放时系统在别处合成这张图，不能再回来调用绘制代码。
    private static func bitmap(_ size: NSSize, draw: (CGContext) -> Void) -> NSImage {
        let scale = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        let image = NSImage(size: size)
        guard let picture = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded(.up)), pixelsHigh: Int((size.height * scale).rounded(.up)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return image }
        picture.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let context = NSGraphicsContext(bitmapImageRep: picture) else { return image }
        NSGraphicsContext.current = context
        draw(context.cgContext)
        context.flushGraphics()
        image.addRepresentation(picture)
        return image
    }
}
