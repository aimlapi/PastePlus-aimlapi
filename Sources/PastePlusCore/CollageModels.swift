import Foundation

public struct CollageAspectRatio: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = max(width, 1)
        self.height = max(height, 1)
    }

    public var value: Double {
        Double(width) / Double(height)
    }
}

public struct CollageSlot: Equatable, Sendable, Identifiable {
    public var id: Int
    /// Normalized rect in canvas space, each component in 0...1.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(id: Int, x: Double, y: Double, width: Double, height: Double) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct CollageTemplate: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var aspect: CollageAspectRatio
    public var slots: [CollageSlot]

    public init(id: String, title: String, aspect: CollageAspectRatio, slots: [CollageSlot]) {
        self.id = id
        self.title = title
        self.aspect = aspect
        self.slots = slots
    }
}

public enum CollageExportScale: Int, CaseIterable, Sendable, Identifiable, Codable {
    case x1 = 1
    case x2 = 2
    case x3 = 3

    public var id: Int { rawValue }

    public var title: String {
        "\(rawValue)x"
    }
}

public enum CollageExportSize {
    /// Base export uses height 1080; width follows aspect ratio.
    public static let baseHeight = 1080

    public static func pixelSize(
        aspect: CollageAspectRatio,
        scale: CollageExportScale
    ) -> (width: Int, height: Int) {
        let height = baseHeight * scale.rawValue
        let width = Int((Double(height) * aspect.value).rounded())
        return (max(width, 1), max(height, 1))
    }

    /// Multiply 1x style lengths (points relative to baseHeight 1080) by this for a given export scale.
    public static func styleScaleFactor(exportScale: CollageExportScale) -> Double {
        Double(exportScale.rawValue)
    }
}

/// sRGB color channels in 0...1.
public struct CollageColorRGBA: Equatable, Sendable, Codable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public static let clear = CollageColorRGBA(r: 0, g: 0, b: 0, a: 0)
    public static let white = CollageColorRGBA(r: 1, g: 1, b: 1, a: 1)
    public static let black = CollageColorRGBA(r: 0, g: 0, b: 0, a: 1)
    public static let lightGray = CollageColorRGBA(r: 0.92, g: 0.92, b: 0.94, a: 1)
}

/// Visual style for collage export / preview. Lengths are in points at 1x (base height 1080).
public struct CollageStyle: Equatable, Sendable, Codable {
    /// Gap between slots (only applied when there is more than one slot).
    public var slotSpacing: Double
    /// Corner radius of each image cell.
    public var slotCornerRadius: Double
    /// Corner radius of the whole canvas clip.
    public var canvasCornerRadius: Double
    /// Inner padding around the slot area.
    public var outerPadding: Double
    /// Stroke width around each slot.
    public var borderWidth: Double
    public var borderColor: CollageColorRGBA
    public var backgroundColor: CollageColorRGBA
    /// Optional local file path for a background image (aspect-fill behind slots).
    public var backgroundImagePath: String?

    public static let `default` = CollageStyle()

    private enum CodingKeys: String, CodingKey {
        case slotSpacing
        case slotCornerRadius
        case canvasCornerRadius
        case outerPadding
        case borderWidth
        case borderColor
        case backgroundColor
        case backgroundImagePath
    }

    public init(
        slotSpacing: Double = 0,
        slotCornerRadius: Double = 0,
        canvasCornerRadius: Double = 0,
        outerPadding: Double = 0,
        borderWidth: Double = 0,
        borderColor: CollageColorRGBA = .white,
        backgroundColor: CollageColorRGBA = .clear,
        backgroundImagePath: String? = nil
    ) {
        self.slotSpacing = min(max(slotSpacing, 0), 120)
        self.slotCornerRadius = min(max(slotCornerRadius, 0), 200)
        self.canvasCornerRadius = min(max(canvasCornerRadius, 0), 200)
        self.outerPadding = min(max(outerPadding, 0), 120)
        self.borderWidth = min(max(borderWidth, 0), 40)
        self.borderColor = borderColor
        self.backgroundColor = backgroundColor
        self.backgroundImagePath = backgroundImagePath
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            slotSpacing: try container.decodeIfPresent(Double.self, forKey: .slotSpacing) ?? 0,
            slotCornerRadius: try container.decodeIfPresent(Double.self, forKey: .slotCornerRadius) ?? 0,
            canvasCornerRadius: try container.decodeIfPresent(Double.self, forKey: .canvasCornerRadius) ?? 0,
            outerPadding: try container.decodeIfPresent(Double.self, forKey: .outerPadding) ?? 0,
            borderWidth: try container.decodeIfPresent(Double.self, forKey: .borderWidth) ?? 0,
            borderColor: try container.decodeIfPresent(CollageColorRGBA.self, forKey: .borderColor) ?? .white,
            backgroundColor: try container.decodeIfPresent(CollageColorRGBA.self, forKey: .backgroundColor) ?? .clear,
            backgroundImagePath: try container.decodeIfPresent(String.self, forKey: .backgroundImagePath)
        )
    }
}

/// 一键样式预设；应用时保留当前背景图。
public struct CollageStylePreset: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var style: CollageStyle

    public static var all: [CollageStylePreset] {
        [
            CollageStylePreset(id: "seamless", title: L("无缝", "Seamless"), style: CollageStyle()),
            CollageStylePreset(
                id: "gallery",
                title: L("留白", "Gallery"),
                style: CollageStyle(slotSpacing: 16, outerPadding: 16, backgroundColor: .white)
            ),
            CollageStylePreset(
                id: "cards",
                title: L("圆角卡片", "Rounded"),
                style: CollageStyle(
                    slotSpacing: 24,
                    slotCornerRadius: 24,
                    canvasCornerRadius: 32,
                    outerPadding: 32,
                    backgroundColor: .lightGray
                )
            ),
            CollageStylePreset(
                id: "dark",
                title: L("深色", "Dark"),
                style: CollageStyle(
                    slotSpacing: 12,
                    slotCornerRadius: 12,
                    outerPadding: 24,
                    backgroundColor: CollageColorRGBA(r: 0.09, g: 0.09, b: 0.11)
                )
            ),
            CollageStylePreset(
                id: "frame",
                title: L("白边相框", "Frame"),
                style: CollageStyle(
                    slotSpacing: 8,
                    outerPadding: 8,
                    borderWidth: 6,
                    borderColor: .white,
                    backgroundColor: .white
                )
            )
        ]
    }

    public func applied(to current: CollageStyle) -> CollageStyle {
        var next = style
        next.backgroundImagePath = current.backgroundImagePath
        return next
    }

    public func matches(_ current: CollageStyle) -> Bool {
        applied(to: current) == current
    }
}

/// Pixel-space slot rect in **top-left origin** coordinates.
public struct CollageLaidOutSlot: Equatable, Sendable, Identifiable {
    public var id: Int
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(id: Int, x: Double, y: Double, width: Double, height: Double) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum CollageStyleLayout {
    /// Map template slots into a canvas with outer padding + inter-slot spacing.
    public static func layoutSlots(
        template: CollageTemplate,
        canvasWidth: Double,
        canvasHeight: Double,
        style: CollageStyle,
        exportScale: CollageExportScale
    ) -> [CollageLaidOutSlot] {
        layoutSlots(
            template: template,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight,
            style: style,
            styleScaleFactor: CollageExportSize.styleScaleFactor(exportScale: exportScale)
        )
    }

    /// - Parameter styleScaleFactor: multiplies 1x style lengths. Use export scale raw value for export,
    ///   or `previewHeight / 1080` for on-screen preview.
    public static func layoutSlots(
        template: CollageTemplate,
        canvasWidth: Double,
        canvasHeight: Double,
        style: CollageStyle,
        styleScaleFactor: Double
    ) -> [CollageLaidOutSlot] {
        let factor = max(styleScaleFactor, 0)
        let padding = style.outerPadding * factor
        let spacing = style.slotSpacing * factor

        let contentX = padding
        let contentY = padding
        let contentW = max(canvasWidth - padding * 2, 1)
        let contentH = max(canvasHeight - padding * 2, 1)

        let applySpacing = template.slots.count > 1 && spacing > 0
        let halfGap = applySpacing ? spacing / 2 : 0

        return template.slots.compactMap { slot in
            var x = contentX + slot.x * contentW + halfGap
            var y = contentY + slot.y * contentH + halfGap
            var w = slot.width * contentW - (applySpacing ? spacing : 0)
            var h = slot.height * contentH - (applySpacing ? spacing : 0)
            w = max(w, 1)
            h = max(h, 1)
            // Keep rect inside content area.
            if x + w > contentX + contentW {
                w = max(contentX + contentW - x, 1)
            }
            if y + h > contentY + contentH {
                h = max(contentY + contentH - y, 1)
            }
            x = min(max(x, contentX), contentX + contentW - 1)
            y = min(max(y, contentY), contentY + contentH - 1)
            return CollageLaidOutSlot(id: slot.id, x: x, y: y, width: w, height: h)
        }
    }

    public static func scaledLength(_ value: Double, exportScale: CollageExportScale) -> Double {
        value * CollageExportSize.styleScaleFactor(exportScale: exportScale)
    }

    public static func scaledLength(_ value: Double, styleScaleFactor: Double) -> Double {
        value * max(styleScaleFactor, 0)
    }
}

public enum CollageFillPolicy {
    /// Click a source image: fill first empty slot; if full, replace selected slot or the last slot.
    public static func assignmentsAfterClick<Value>(
        current: [Int: Value],
        slotCount: Int,
        selectedSlot: Int?,
        recordID: Value
    ) -> [Int: Value] {
        guard slotCount > 0 else {
            return current
        }
        var next = current
        if let empty = (0..<slotCount).first(where: { next[$0] == nil }) {
            next[empty] = recordID
            return next
        }
        if let selectedSlot, (0..<slotCount).contains(selectedSlot) {
            next[selectedSlot] = recordID
            return next
        }
        next[slotCount - 1] = recordID
        return next
    }

    /// Keep prefix assignments when switching templates; drop indices that no longer exist.
    public static func reassignForTemplateChange<Value>(
        current: [Int: Value],
        newSlotCount: Int
    ) -> [Int: Value] {
        guard newSlotCount > 0 else {
            return [:]
        }
        var next: [Int: Value] = [:]
        for index in 0..<newSlotCount {
            if let recordID = current[index] {
                next[index] = recordID
            }
        }
        return next
    }

    /// 按顺序把尚未使用的候选图片填入空格，已在拼图里的图片不重复填入。
    public static func autoFilled<ID: Hashable>(
        current: [Int: ID],
        slotCount: Int,
        candidates: [ID]
    ) -> [Int: ID] {
        guard slotCount > 0 else { return current }
        var next = current
        var used = Set(current.values)
        var remaining = candidates.makeIterator()
        for slot in 0..<slotCount where next[slot] == nil {
            while let candidate = remaining.next() {
                guard used.insert(candidate).inserted else { continue }
                next[slot] = candidate
                break
            }
        }
        return next
    }

    /// 交换两个格子的内容；任一格子为空时相当于移动。
    public static func swapped<Value>(_ current: [Int: Value], _ first: Int, _ second: Int) -> [Int: Value] {
        guard first != second else { return current }
        var next = current
        let firstValue = current[first]
        next[first] = current[second]
        next[second] = firstValue
        return next
    }

    /// Drop placement entries for slots that no longer exist after a template change.
    public static func reassignPlacementsForTemplateChange(
        current: [Int: CollageImagePlacement],
        newSlotCount: Int
    ) -> [Int: CollageImagePlacement] {
        guard newSlotCount > 0 else {
            return [:]
        }
        var next: [Int: CollageImagePlacement] = [:]
        for index in 0..<newSlotCount {
            if let placement = current[index] {
                next[index] = placement
            }
        }
        return next
    }
}

/// Per-slot pan/zoom relative to aspect-fill cover.
///
/// - `zoom` multiplies the cover scale (`1` = just cover the slot).
/// - `offsetX` / `offsetY` are in `-1...1`, mapping to the full pan range at the current zoom:
///   - zoomed in (image larger than slot): pan within the crop
///   - zoomed out (image smaller than slot): pan the image freely inside the slot
public struct CollageImagePlacement: Equatable, Sendable {
    public var zoom: Double
    public var offsetX: Double
    public var offsetY: Double

    public static let identity = CollageImagePlacement(zoom: 1, offsetX: 0, offsetY: 0)
    public static let minZoom = 0.1
    public static let maxZoom = 10.0

    public init(zoom: Double = 1, offsetX: Double = 0, offsetY: Double = 0) {
        self.zoom = min(max(zoom, Self.minZoom), Self.maxZoom)
        self.offsetX = min(max(offsetX, -1), 1)
        self.offsetY = min(max(offsetY, -1), 1)
    }
}

public enum CollagePlacementMath {
    public static func coverScale(
        imageWidth: Double,
        imageHeight: Double,
        slotWidth: Double,
        slotHeight: Double
    ) -> Double {
        guard imageWidth > 0, imageHeight > 0, slotWidth > 0, slotHeight > 0 else {
            return 1
        }
        return max(slotWidth / imageWidth, slotHeight / imageHeight)
    }

    public static func drawSize(
        imageWidth: Double,
        imageHeight: Double,
        slotWidth: Double,
        slotHeight: Double,
        placement: CollageImagePlacement
    ) -> (width: Double, height: Double) {
        let scale = coverScale(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            slotWidth: slotWidth,
            slotHeight: slotHeight
        ) * placement.zoom
        return (imageWidth * scale, imageHeight * scale)
    }

    /// Half-range (in points) from the centered position to an extreme pan.
    ///
    /// Uses absolute size difference so both crop-zoom (image larger) and free
    /// placement when zoomed out (image smaller) yield a usable drag range.
    public static func panRange(
        drawWidth: Double,
        drawHeight: Double,
        slotWidth: Double,
        slotHeight: Double
    ) -> (x: Double, y: Double) {
        (
            abs(drawWidth - slotWidth) / 2,
            abs(drawHeight - slotHeight) / 2
        )
    }

    public static func panRange(
        imageWidth: Double,
        imageHeight: Double,
        slotWidth: Double,
        slotHeight: Double,
        placement: CollageImagePlacement
    ) -> (x: Double, y: Double) {
        let size = drawSize(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            slotWidth: slotWidth,
            slotHeight: slotHeight,
            placement: placement
        )
        return panRange(
            drawWidth: size.width,
            drawHeight: size.height,
            slotWidth: slotWidth,
            slotHeight: slotHeight
        )
    }

    /// Pixel offset of the image center from the slot center.
    public static func centerOffset(
        placement: CollageImagePlacement,
        drawWidth: Double,
        drawHeight: Double,
        slotWidth: Double,
        slotHeight: Double
    ) -> (x: Double, y: Double) {
        let range = panRange(
            drawWidth: drawWidth,
            drawHeight: drawHeight,
            slotWidth: slotWidth,
            slotHeight: slotHeight
        )
        return (placement.offsetX * range.x, placement.offsetY * range.y)
    }

    public static func clamped(_ placement: CollageImagePlacement) -> CollageImagePlacement {
        CollageImagePlacement(
            zoom: placement.zoom,
            offsetX: placement.offsetX,
            offsetY: placement.offsetY
        )
    }

    /// Apply a drag translation in points. Positive `dx` moves the image to the right.
    public static func panned(
        placement: CollageImagePlacement,
        dx: Double,
        dy: Double,
        imageWidth: Double,
        imageHeight: Double,
        slotWidth: Double,
        slotHeight: Double
    ) -> CollageImagePlacement {
        let range = panRange(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            slotWidth: slotWidth,
            slotHeight: slotHeight,
            placement: placement
        )
        // When range is ~0 (exact fit), keep offset unchanged.
        let deltaX = range.x > 0.000_1 ? dx / range.x : 0
        let deltaY = range.y > 0.000_1 ? dy / range.y : 0
        return CollageImagePlacement(
            zoom: placement.zoom,
            offsetX: placement.offsetX + deltaX,
            offsetY: placement.offsetY + deltaY
        )
    }

    /// 让整张图完整显示在格子里所需的缩放（相对铺满）。
    public static func fitZoom(
        imageWidth: Double,
        imageHeight: Double,
        slotWidth: Double,
        slotHeight: Double
    ) -> Double {
        guard imageWidth > 0, imageHeight > 0, slotWidth > 0, slotHeight > 0 else {
            return 1
        }
        let contain = min(slotWidth / imageWidth, slotHeight / imageHeight)
        let cover = max(slotWidth / imageWidth, slotHeight / imageHeight)
        return contain / cover
    }

    public static func zoomed(
        placement: CollageImagePlacement,
        magnification: Double
    ) -> CollageImagePlacement {
        CollageImagePlacement(
            zoom: placement.zoom * max(magnification, 0.01),
            offsetX: placement.offsetX,
            offsetY: placement.offsetY
        )
    }
}

public enum CollageTemplateOrdering {
    /// Favorites first (in favorite ID order), then remaining catalog order.
    public static func ordered(
        templates: [CollageTemplate],
        favoriteIDs: [String]
    ) -> [CollageTemplate] {
        let byID = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, $0) })
        var seen = Set<String>()
        var result: [CollageTemplate] = []
        for id in favoriteIDs {
            guard let template = byID[id], seen.insert(id).inserted else {
                continue
            }
            result.append(template)
        }
        for template in templates where seen.insert(template.id).inserted {
            result.append(template)
        }
        return result
    }

    public static func togglingFavorite(id: String, in favoriteIDs: [String]) -> [String] {
        if let index = favoriteIDs.firstIndex(of: id) {
            var next = favoriteIDs
            next.remove(at: index)
            return next
        }
        return [id] + favoriteIDs.filter { $0 != id }
    }
}

/// 拼图版式：同一版式可套用到任意画布比例，切换比例时保持版式不变。
public enum CollageLayoutKind: String, CaseIterable, Sendable, Identifiable {
    case single = "1"
    case twoColumns = "2h"
    case twoRows = "2v"
    case threeColumns = "3h"
    case threeRows = "3v"
    case bigLeftTwoRight = "1l2"
    case bigTopTwoBottom = "1t2"
    case grid4 = "4"
    case grid6 = "6"
    case grid9 = "9"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .single: L("单张", "Single")
        case .twoColumns: L("左右两分", "2 Cols")
        case .twoRows: L("上下两分", "2 Rows")
        case .threeColumns: L("三列", "3 Cols")
        case .threeRows: L("三行", "3 Rows")
        case .bigLeftTwoRight: L("左一右二", "1L + 2R")
        case .bigTopTwoBottom: L("上一下二", "1T + 2B")
        case .grid4: L("四宫格", "2×2 Grid")
        case .grid6: L("六宫格", "2×3 Grid")
        case .grid9: L("九宫格", "3×3 Grid")
        }
    }
}

/// 画布比例选项，顺序即顶部切换器的顺序。
public struct CollageAspectPreset: Equatable, Sendable, Identifiable {
    public var id: String
    public var aspect: CollageAspectRatio

    public var title: String {
        "\(aspect.width):\(aspect.height)"
    }

    public static let all: [CollageAspectPreset] = [
        CollageAspectPreset(id: "1x1", aspect: CollageAspectRatio(width: 1, height: 1)),
        CollageAspectPreset(id: "3x4", aspect: CollageAspectRatio(width: 3, height: 4)),
        CollageAspectPreset(id: "4x3", aspect: CollageAspectRatio(width: 4, height: 3)),
        CollageAspectPreset(id: "9x16", aspect: CollageAspectRatio(width: 9, height: 16)),
        CollageAspectPreset(id: "16x9", aspect: CollageAspectRatio(width: 16, height: 9))
    ]
}

public enum CollageTemplateCatalog {
    public static let `default` = all.first(where: { $0.id == "1x1-4" })!

    /// 模板 ID 为「比例-版式」，例如 `1x1-4`、`16x9-2h`，与旧版本保存的 ID 兼容。
    public static let all: [CollageTemplate] = CollageAspectPreset.all.flatMap { preset in
        CollageLayoutKind.allCases.map { layout in
            make(aspect: preset, layout: layout)
        }
    }

    public static func template(id: String) -> CollageTemplate? {
        all.first { $0.id == id }
    }

    public static func templates(aspectID: String) -> [CollageTemplate] {
        all.filter { $0.id.hasPrefix(aspectID + "-") }
    }

    public static func aspectID(of templateID: String) -> String? {
        templateID.split(separator: "-", maxSplits: 1).first.map(String.init)
    }

    public static func layout(of templateID: String) -> CollageLayoutKind? {
        let parts = templateID.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return CollageLayoutKind(rawValue: String(parts[1]))
    }

    /// 切换比例时沿用当前版式；找不到时回到该比例的第一个模板。
    public static func templateID(switching templateID: String, toAspectID aspectID: String) -> String {
        if let layout = layout(of: templateID), template(id: "\(aspectID)-\(layout.rawValue)") != nil {
            return "\(aspectID)-\(layout.rawValue)"
        }
        return templates(aspectID: aspectID).first?.id ?? self.default.id
    }

    private static func make(aspect preset: CollageAspectPreset, layout: CollageLayoutKind) -> CollageTemplate {
        let isLandscape = preset.aspect.value >= 1
        let slots: [CollageSlot]
        switch layout {
        case .single:
            slots = grid(columns: 1, rows: 1)
        case .twoColumns:
            slots = grid(columns: 2, rows: 1)
        case .twoRows:
            slots = grid(columns: 1, rows: 2)
        case .threeColumns:
            slots = grid(columns: 3, rows: 1)
        case .threeRows:
            slots = grid(columns: 1, rows: 3)
        case .bigLeftTwoRight:
            slots = [
                CollageSlot(id: 0, x: 0, y: 0, width: 2.0 / 3.0, height: 1),
                CollageSlot(id: 1, x: 2.0 / 3.0, y: 0, width: 1.0 / 3.0, height: 0.5),
                CollageSlot(id: 2, x: 2.0 / 3.0, y: 0.5, width: 1.0 / 3.0, height: 0.5)
            ]
        case .bigTopTwoBottom:
            slots = [
                CollageSlot(id: 0, x: 0, y: 0, width: 1, height: 2.0 / 3.0),
                CollageSlot(id: 1, x: 0, y: 2.0 / 3.0, width: 0.5, height: 1.0 / 3.0),
                CollageSlot(id: 2, x: 0.5, y: 2.0 / 3.0, width: 0.5, height: 1.0 / 3.0)
            ]
        case .grid4:
            slots = grid(columns: 2, rows: 2)
        case .grid6:
            slots = isLandscape ? grid(columns: 3, rows: 2) : grid(columns: 2, rows: 3)
        case .grid9:
            slots = grid(columns: 3, rows: 3)
        }
        return CollageTemplate(
            id: "\(preset.id)-\(layout.rawValue)",
            title: "\(preset.title) · \(layout.title)",
            aspect: preset.aspect,
            slots: slots
        )
    }

    private static func grid(columns: Int, rows: Int) -> [CollageSlot] {
        let cellWidth = 1.0 / Double(columns)
        let cellHeight = 1.0 / Double(rows)
        var slots: [CollageSlot] = []
        for row in 0..<rows {
            for column in 0..<columns {
                slots.append(
                    CollageSlot(
                        id: slots.count,
                        x: Double(column) * cellWidth,
                        y: Double(row) * cellHeight,
                        width: cellWidth,
                        height: cellHeight
                    )
                )
            }
        }
        return slots
    }
}
