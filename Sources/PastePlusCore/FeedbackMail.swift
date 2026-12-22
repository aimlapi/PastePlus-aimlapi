import Foundation

/// 设置 › 关于与支持里的「发送反馈」：收件人、邮件模板和 mailto 链接。
public enum FeedbackMailPolicy {
    public static let recipient = "ancient1@agent.qq.com"

    public static func subject(snapshot: DiagnosticExportSnapshot) -> String {
        L("PastePlus 反馈 v\(snapshot.version) (\(snapshot.build))", "PastePlus Feedback v\(snapshot.version) (\(snapshot.build))")
    }

    /// 正文只放模板和简要环境信息；完整日志走附件，避免 mailto 正文过长被截断。
    public static func body(snapshot: DiagnosticExportSnapshot, attachesLog: Bool) -> String {
        let macOS = DiagnosticLogPolicy.sanitizeMessage(snapshot.macOSVersion)
        let accessibility = snapshot.accessibilityTrusted ? "✓" : "✗"
        let screenCapture = snapshot.screenCaptureGranted ? "✓" : "✗"
        let enLogLine = attachesLog
            ? "Diagnostic log is attached (contains no clipboard contents, todos, or screenshots)."
            : "Please drag the selected diagnostic log file from Finder into this email (contains no clipboard contents, todos, or screenshots)."
        let enBody = """
        Type: Bug / Feature Request
        Description:

        Steps to Reproduce:
        1.

        Expected Result:

        --
        PastePlus v\(snapshot.version) (\(snapshot.build)) · macOS \(macOS) · Accessibility \(accessibility) · Screen Recording \(screenCapture)
        \(enLogLine)
        """
        let zhLogLine = attachesLog
            ? "诊断日志已作为附件（不含剪贴板内容、待办或截图画面）。"
            : "请把访达中选中的诊断日志文件拖进这封邮件（不含剪贴板内容、待办或截图画面）。"
        let zhBody = """
        类型：Bug / 需求
        描述：

        复现步骤：
        1.

        期望结果：

        ——
        PastePlus v\(snapshot.version) (\(snapshot.build)) · macOS \(macOS) · 辅助功能 \(accessibility) · 屏幕录制 \(screenCapture)
        \(zhLogLine)
        """
        return L(zhBody, enBody)
    }

    /// `+` 在部分邮件客户端里会被当成空格，单独编码。
    public static func mailtoURL(subject: String, body: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = recipient
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body)
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}
