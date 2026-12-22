namespace PastePlus.Core.Diagnostics;

/// <summary>设置 › 关于与支持里的「发送反馈」：收件人、邮件模板和 mailto 链接，对齐 mac 版 FeedbackMailPolicy。</summary>
public static class FeedbackMail
{
    public const string Recipient = "ancient1@agent.qq.com";

    public static string Subject(string versionLabel) => L($"PastePlus 反馈 {versionLabel}", $"PastePlus Feedback {versionLabel}");

    /// <summary>正文只放模板和简要环境信息；mailto 不能带附件，日志由用户从打开的文件夹拖进邮件。</summary>
    public static string Body(string versionLabel, string windowsVersion) => L(
        string.Join("\n",
            "类型：Bug / 需求",
            "描述：",
            "",
            "复现步骤：",
            "1.",
            "",
            "期望结果：",
            "",
            "——",
            $"PastePlus {versionLabel} · Windows {windowsVersion}",
            "请把资源管理器中打开的诊断日志文件拖进这封邮件（不含剪贴板内容、待办或截图画面）。"),
        string.Join("\n",
            "Type: Bug / Feature Request",
            "Description:",
            "",
            "Steps to Reproduce:",
            "1.",
            "",
            "Expected Result:",
            "",
            "--",
            $"PastePlus {versionLabel} · Windows {windowsVersion}",
            "Please drag the diagnostic log file opened in Explorer into this email (contains no clipboard contents, todos, or screenshots)."));

    /// <summary>主题和正文逐段转义；EscapeDataString 会把 + 编成 %2B，避免部分邮件客户端当成空格。</summary>
    public static Uri MailtoUri(string subject, string body) =>
        new($"mailto:{Recipient}?subject={Uri.EscapeDataString(subject)}&body={Uri.EscapeDataString(body.Replace("\n", "\r\n"))}");
}
