import Foundation

/// 「设备栏」的排布：拖起卡片时，面板的工具栏让出位置，显示可以发送到的设备。
///
/// 坐标原点在设备栏窗口的左上角，向下为正。窗口比设备大一圈，靠近时的放大和阴影不会被裁掉。
public struct DeviceBarLayout: Equatable, Sendable {
    public enum Style: Equatable, Sendable {
        /// 宽面板：一行，宽度跟着名字走。
        case strip
        /// 320 点宽的小面板：一行平分，图标在左、文字在右。
        case shared
        /// 小面板里有三四台设备：图标在上、文字在下。
        case tiles
    }

    public static let bleed: Double = 14
    public static let spacing: Double = 8
    public static let minimumChipWidth: Double = 112
    public static let maximumChipWidth: Double = 216
    public static let maximumSharedChips = 4
    /// 光标离设备这么近就算停在它上面，两台设备之间没有够不着的缝。
    public static let reach: Double = 8

    public let style: Style
    public let width: Double
    public let height: Double
    public let chips: [PanelScreenFrame]

    /// 宽面板的一行。
    /// - Parameters:
    ///   - ideals: 每台设备完整写出名字需要的宽度。
    ///   - available: 工具栏的宽度。
    ///   - chipHeight: 每台设备的高度。
    /// - Returns: 放不下时先变窄，再放不下就省去排在后面的。
    public static func strip(ideals: [Double], available: Double, chipHeight: Double) -> DeviceBarLayout {
        let room = max(minimumChipWidth, available - 2 * spacing)
        let fitting = max(1, Int((room + spacing) / (minimumChipWidth + spacing)))
        var widths = ideals.prefix(fitting).map { min(max($0, minimumChipWidth), maximumChipWidth) }
        let gaps = Double(max(0, widths.count - 1)) * spacing
        let excess = widths.reduce(0, +) + gaps - room
        if excess > 0 {
            // 从最宽的开始收窄，短名字不受影响。
            var limit = maximumChipWidth
            while widths.map({ min($0, limit) }).reduce(0, +) + gaps > room, limit > minimumChipWidth { limit -= 1 }
            widths = widths.map { min($0, limit) }
        }
        var x = bleed
        let chips = widths.map { width in
            defer { x += width + spacing }
            return PanelScreenFrame(x: x, y: bleed, width: width, height: chipHeight)
        }
        return DeviceBarLayout(
            style: .strip, width: widths.reduce(0, +) + gaps + 2 * bleed, height: chipHeight + 2 * bleed, chips: chips
        )
    }

    /// 小面板的一行，平分整个宽度。
    public static func shared(count: Int, width: Double, height: Double) -> DeviceBarLayout {
        let count = min(max(count, 0), maximumSharedChips)
        let style: Style = count > 2 ? .tiles : .shared
        let gap = 6.0
        let chipHeight = min(height - 2 * gap, style == .tiles ? 62 : 46)
        let chipWidth = (width - 2 * spacing - gap * Double(max(0, count - 1))) / Double(max(count, 1))
        let chips = (0..<count).map { index in
            PanelScreenFrame(
                x: bleed + spacing + Double(index) * (chipWidth + gap), y: bleed + (height - chipHeight) / 2, width: chipWidth, height: chipHeight
            )
        }
        return DeviceBarLayout(style: style, width: width + 2 * bleed, height: height + 2 * bleed, chips: chips)
    }

    /// 光标停在第几台设备上。
    public func chip(at point: PanelPoint) -> Int? {
        let distances = chips.map { chip in
            let dx = max(chip.x - point.x, 0, point.x - chip.maxX)
            let dy = max(chip.y - point.y, 0, point.y - chip.maxY)
            return (dx * dx + dy * dy).squareRoot()
        }
        guard let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }), distances[nearest] <= Self.reach else { return nil }
        return nearest
    }
}

/// 发送以后，设备栏还要停留多久。
public enum DeviceBarTiming {
    /// 这么久还没送到，就先把工具栏还给用户，进度转到原来的卡片上。
    public static let patience: TimeInterval = 1.6
    /// 送到以后打勾停一下。
    public static let success: TimeInterval = 1.0
    /// 没送到时要留够时间看清原因。
    public static let failure: TimeInterval = 3.0
    /// 停在不能发送的设备上松手，说明原因。
    public static let refusal: TimeInterval = 1.4
}
