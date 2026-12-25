import PastePlusCore
import SwiftUI

enum PanelUI {
    static let headerHorizontalPadding: CGFloat = 18
    static let headerVerticalPadding: CGFloat = 12
    /// 待办面板顶栏高度；历史面板的顶栏更紧凑，见 `HistoryPanelLayout.headerHeight`。
    static let headerHeight: CGFloat = 55
    static let contentPadding: CGFloat = 14
}

extension ClipboardKind {
    var panelTitle: String {
        switch self {
        case .text: L("文本", "Text")
        case .link: L("链接", "Link")
        case .image: L("图片", "Image")
        case .file: L("文件", "File")
        }
    }

    var panelFooterIcon: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        }
    }

    var panelTint: Color {
        switch self {
        case .text: PanelDesign.kindText
        case .link: PanelDesign.kindLink
        case .image: PanelDesign.kindImage
        case .file: PanelDesign.accentSecondary
        }
    }
}

extension TodoPriority {
    var panelTitle: String {
        switch self {
        case .low: L("低", "Low")
        case .normal: L("普通", "Normal")
        case .high: L("高", "High")
        }
    }
}

extension ClipboardRecord {
    var panelCharacterCountText: String {
        switch kind {
        case .image:
            return L("图片", "Image")
        case .file:
            return panelFileSummaryText
        case .text, .link:
            let count = text?.count ?? preview.count
            return L("\(count) 个字符", "\(count) chars")
        }
    }

    var panelRelativeAge: String {
        createdAt.panelRelativeAge
    }
}

extension Date {
    /// 卡片头部的相对时间：刚刚、3 分钟前、2 天前。
    var panelRelativeAge: String {
        let seconds = max(0, Date().timeIntervalSince(self))
        if seconds < 60 {
            return L("刚刚", "Just now")
        }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return L("\(minutes) 分钟前", "\(minutes)m ago")
        }
        let hours = Int(seconds / 3600)
        if hours < 24 {
            return L("\(hours) 小时前", "\(hours)h ago")
        }
        let days = Int(seconds / 86400)
        return L("\(days) 天前", "\(days)d ago")
    }
}
