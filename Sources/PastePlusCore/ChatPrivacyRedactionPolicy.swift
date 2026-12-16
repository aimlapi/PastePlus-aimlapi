import Foundation

/// Top-left normalized bounding box in `0...1` screenshot coordinates.
public struct ScreenshotNormalizedBox: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }

    public func clamped() -> ScreenshotNormalizedBox {
        let safeX = x.isFinite ? x : 0
        let safeY = y.isFinite ? y : 0
        let safeWidth = width.isFinite ? max(0, width) : 0
        let safeHeight = height.isFinite ? max(0, height) : 0
        let left = min(max(safeX, 0), 1)
        let top = min(max(safeY, 0), 1)
        let right = min(max(safeX + safeWidth, left), 1)
        let bottom = min(max(safeY + safeHeight, top), 1)
        return ScreenshotNormalizedBox(
            x: left,
            y: top,
            width: right - left,
            height: bottom - top
        )
    }

    fileprivate var area: Double {
        max(0, width) * max(0, height)
    }

    fileprivate func intersectionArea(with other: ScreenshotNormalizedBox) -> Double {
        let ix = max(0, min(maxX, other.maxX) - max(minX, other.minX))
        let iy = max(0, min(maxY, other.maxY) - max(minY, other.minY))
        return ix * iy
    }

    fileprivate func iou(with other: ScreenshotNormalizedBox) -> Double {
        let inter = intersectionArea(with: other)
        guard inter > 0 else { return 0 }
        let union = area + other.area - inter
        return union > 0 ? inter / union : 0
    }

    fileprivate func union(with other: ScreenshotNormalizedBox) -> ScreenshotNormalizedBox {
        let left = min(minX, other.minX)
        let top = min(minY, other.minY)
        let right = max(maxX, other.maxX)
        let bottom = max(maxY, other.maxY)
        return ScreenshotNormalizedBox(
            x: left,
            y: top,
            width: right - left,
            height: bottom - top
        )
    }
}

/// OCR text observation positioned in top-left normalized screenshot coordinates.
public struct ChatOCRTextBox: Equatable, Codable, Sendable {
    public var text: String
    public var box: ScreenshotNormalizedBox

    public init(text: String, box: ScreenshotNormalizedBox) {
        self.text = text
        self.box = box
    }
}

/// Pure geometry and text heuristics for selecting privacy redaction regions
/// (avatars, sender nicknames, and top conversation headers) in chat screenshots.
public enum ChatPrivacyRedactionPolicy {
    private enum GutterSide {
        case left
        case right
    }

    private struct AvatarRegion {
        var box: ScreenshotNormalizedBox
        var side: GutterSide
    }

    private static let safetyPadding: Double = 0.004

    private static let relativeDateTokens: Set<String> = [
        "yesterday", "today", "tomorrow", "just", "now", "am", "pm",
        "mon", "tue", "wed", "thu", "fri", "sat", "sun",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "昨天", "今天", "前天", "明天", "刚刚", "刚才",
        "上午", "下午", "凌晨", "中午", "晚上",
        "周一", "周二", "周三", "周四", "周五", "周六", "周日", "周天",
        "星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日", "星期天"
    ]

    private static let statusBarTokens: Set<String> = [
        "5g", "4g", "3g", "2g", "lte", "wi-fi", "wifi", "wlan",
        "vpn", "hd", "sos", "no service", "无服务",
        "中国移动", "中国联通", "中国电信"
    ]

    private static let genericNavigationLabels: Set<String> = [
        "back", "cancel", "search", "edit", "close", "done", "ok",
        "send", "more", "menu", "info", "details", "reply", "forward",
        "delete", "copy", "select", "settings", "chat", "chats", "messages",
        "返回", "取消", "搜索", "关闭", "编辑", "完成", "发送", "更多",
        "菜单", "详情", "回复", "转发", "删除", "复制", "选择", "设置",
        "聊天", "消息"
    ]

    public static func planRedactions(
        faces: [ScreenshotNormalizedBox],
        avatarCandidates: [ScreenshotNormalizedBox],
        textBoxes: [ChatOCRTextBox]
    ) -> [ScreenshotNormalizedBox] {
        let avatars = collectValidAvatars(faces: faces, candidates: avatarCandidates)
        var planned: [ScreenshotNormalizedBox] = avatars.map(\.box)

        for item in textBoxes {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.contains("\n"),
                  !trimmed.contains("\r"),
                  containsLetterOrDigit(trimmed)
            else {
                continue
            }

            let box = item.box.clamped()
            guard box.width > 0, box.height > 0 else { continue }

            if isNonSensitiveLabel(trimmed) {
                continue
            }

            if isTopConversationHeader(box) {
                planned.append(box)
                continue
            }

            // Exclude wide or multi-line message body boxes from nickname matching.
            if box.width > 0.36 || box.height > 0.07 {
                continue
            }

            if isSenderNickname(box, alignedWithAny: avatars) {
                planned.append(box)
            }
        }

        let padded = planned.map { box in
            ScreenshotNormalizedBox(
                x: box.x - safetyPadding,
                y: box.y - safetyPadding,
                width: box.width + safetyPadding * 2,
                height: box.height + safetyPadding * 2
            ).clamped()
        }.filter { $0.width > 0 && $0.height > 0 }

        return mergeStronglyOverlapping(
            padded,
            minIoU: 0.30,
            minContainment: 0.55
        ).sorted { lhs, rhs in
            if abs(lhs.minY - rhs.minY) > 0.002 {
                return lhs.minY < rhs.minY
            }
            return lhs.minX < rhs.minX
        }
    }

    private static func collectValidAvatars(
        faces: [ScreenshotNormalizedBox],
        candidates: [ScreenshotNormalizedBox]
    ) -> [AvatarRegion] {
        var rawAvatars: [AvatarRegion] = []
        rawAvatars.reserveCapacity(faces.count + candidates.count)

        for box in faces + candidates {
            let clamped = box.clamped()
            guard isValidAvatarSize(clamped), let side = gutterSide(for: clamped) else {
                continue
            }
            rawAvatars.append(AvatarRegion(box: clamped, side: side))
        }

        var merged: [AvatarRegion] = []
        for candidate in rawAvatars {
            var didMerge = false
            for idx in merged.indices {
                guard merged[idx].side == candidate.side else { continue }
                let existing = merged[idx].box
                let minArea = min(existing.area, candidate.box.area)
                let inter = existing.intersectionArea(with: candidate.box)
                let containment = minArea > 0 ? inter / minArea : 0
                let iou = existing.iou(with: candidate.box)
                if iou >= 0.20 || containment >= 0.40 {
                    let combined = existing.union(with: candidate.box).clamped()
                    if isValidAvatarSize(combined) {
                        merged[idx].box = combined
                    } else {
                        merged[idx].box = existing.area <= candidate.box.area ? existing : candidate.box
                    }
                    didMerge = true
                    break
                }
            }
            if !didMerge {
                merged.append(candidate)
            }
        }
        return merged
    }

    private static func isValidAvatarSize(_ box: ScreenshotNormalizedBox) -> Bool {
        box.width >= 0.022 && box.width <= 0.16 && box.height >= 0.022 && box.height <= 0.18
    }

    private static func gutterSide(for box: ScreenshotNormalizedBox) -> GutterSide? {
        if box.minX < 0.16 && box.maxX <= 0.22 {
            return .left
        }
        if box.maxX > 0.84 && box.minX >= 0.78 {
            return .right
        }
        return nil
    }

    private static func isTopConversationHeader(_ box: ScreenshotNormalizedBox) -> Bool {
        box.midY < 0.095
            && box.height < 0.065
            && box.minX > 0.10
            && box.maxX < 0.90
            && box.width <= 0.50
    }

    private static func isSenderNickname(
        _ box: ScreenshotNormalizedBox,
        alignedWithAny avatars: [AvatarRegion]
    ) -> Bool {
        guard box.width <= 0.35, box.height <= 0.065 else {
            return false
        }
        for avatar in avatars {
            let verticalTolerance = max(0.04, avatar.box.height * 0.65)
            guard abs(box.minY - avatar.box.minY) <= verticalTolerance else {
                continue
            }
            switch avatar.side {
            case .left:
                if box.minX >= avatar.box.maxX - 0.02
                    && box.minX <= avatar.box.maxX + 0.12
                    && box.midX > avatar.box.midX
                {
                    return true
                }
            case .right:
                if box.maxX <= avatar.box.minX + 0.02
                    && box.maxX >= avatar.box.minX - 0.12
                    && box.midX < avatar.box.midX
                {
                    return true
                }
            }
        }
        return false
    }

    private static func isNonSensitiveLabel(_ text: String) -> Bool {
        isTimestampOrStatusOrClock(text) || isGenericUINavigationLabel(text)
    }

    private static func isGenericUINavigationLabel(_ text: String) -> Bool {
        let trimSet = CharacterSet(charactersIn: "<>‹›«»×✕✓⋯…. :-_()[]【】")
            .union(.whitespacesAndNewlines)
        let normalized = text.trimmingCharacters(in: trimSet).lowercased()
        guard !normalized.isEmpty else { return true }
        return genericNavigationLabels.contains(normalized)
    }

    private static func isTimestampOrStatusOrClock(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "[]()（）").union(.whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return true }
        let lowered = trimmed.lowercased()

        if statusBarTokens.contains(lowered) || relativeDateTokens.contains(lowered) {
            return true
        }
        if isBatteryPercent(lowered) {
            return true
        }

        let tokens = lowered.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return true }

        var matchedAny = false
        for token in tokens {
            if isTimeOrDateOrRelativeToken(token) {
                matchedAny = true
            } else {
                return false
            }
        }
        return matchedAny
    }

    private static func isBatteryPercent(_ text: String) -> Bool {
        guard text.hasSuffix("%"), text.count >= 2, text.count <= 4 else { return false }
        let digits = text.dropLast()
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(digits) else {
            return false
        }
        return value >= 0 && value <= 100
    }

    private static func isTimeOrDateOrRelativeToken(_ token: String) -> Bool {
        if relativeDateTokens.contains(token) || statusBarTokens.contains(token) || isBatteryPercent(token) {
            return true
        }
        let stripped = stripKnownTimeAffixes(token)
        if stripped.isEmpty {
            return true
        }
        return isClockPattern(stripped) || isDatePattern(stripped)
    }

    private static func stripKnownTimeAffixes(_ token: String) -> String {
        let affixes = ["上午", "下午", "凌晨", "中午", "晚上", "昨天", "今天", "前天", "明天", "am", "pm"]
        var value = token
        var changed = true
        while changed {
            changed = false
            for affix in affixes {
                if value.hasPrefix(affix) {
                    value = String(value.dropFirst(affix.count))
                    changed = true
                }
                if value.hasSuffix(affix) {
                    value = String(value.dropLast(affix.count))
                    changed = true
                }
            }
        }
        return value
    }

    private static func isClockPattern(_ token: String) -> Bool {
        let normalized = token.replacingOccurrences(of: "：", with: ":")
        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return false }
        guard parts[0].count >= 1, parts[0].count <= 2,
              parts[1].count == 2,
              parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              hour >= 0, hour <= 23, minute >= 0, minute <= 59
        else {
            return false
        }
        if parts.count == 3 {
            guard parts[2].count == 2,
                  parts[2].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let second = Int(parts[2]),
                  second >= 0, second <= 59
            else {
                return false
            }
        }
        return true
    }

    private static func isDatePattern(_ token: String) -> Bool {
        for separator: Character in ["-", "/", "."] {
            let parts = token.split(separator: separator, omittingEmptySubsequences: false)
            if parts.count == 3,
               parts[0].count == 4,
               parts[1].count >= 1, parts[1].count <= 2,
               parts[2].count >= 1, parts[2].count <= 2,
               parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
               let month = Int(parts[1]), let day = Int(parts[2]),
               month >= 1, month <= 12, day >= 1, day <= 31
            {
                return true
            }
            if parts.count == 2,
               parts[0].count >= 1, parts[0].count <= 2,
               parts[1].count >= 1, parts[1].count <= 2,
               parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
               let month = Int(parts[0]), let day = Int(parts[1]),
               month >= 1, month <= 12, day >= 1, day <= 31
            {
                return true
            }
        }

        // Chinese date format: YYYY年M月D日 or M月D日
        if token.contains("月") && (token.hasSuffix("日") || token.hasSuffix("号")) {
            let digitsOnly = token.filter { $0.isASCII && $0.isNumber }
            if !digitsOnly.isEmpty && digitsOnly.count <= 8 {
                return true
            }
        }
        return false
    }

    private static func containsLetterOrDigit(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
        }
    }

    private static func mergeStronglyOverlapping(
        _ boxes: [ScreenshotNormalizedBox],
        minIoU: Double,
        minContainment: Double
    ) -> [ScreenshotNormalizedBox] {
        var current = boxes
        var mergedAny = true
        while mergedAny {
            mergedAny = false
            var next: [ScreenshotNormalizedBox] = []
            for box in current {
                var absorbed = false
                for idx in next.indices {
                    let existing = next[idx]
                    let minArea = min(existing.area, box.area)
                    let inter = existing.intersectionArea(with: box)
                    let containment = minArea > 0 ? inter / minArea : 0
                    let iou = existing.iou(with: box)
                    if iou >= minIoU || containment >= minContainment {
                        next[idx] = existing.union(with: box).clamped()
                        absorbed = true
                        mergedAny = true
                        break
                    }
                }
                if !absorbed {
                    next.append(box)
                }
            }
            current = next
        }
        return current
    }
}
