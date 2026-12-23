import AppKit
import ApplicationServices
import CoreGraphics
import PastePlusCore
import SwiftUI

extension SettingsPanelView {
    dynamic var permissionSettings: ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup(title: L("系统授权", "System Permissions")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        AppIcon(
                            systemName: "accessibility",
                            size: .sm,
                            style: .badge(Color.indigo)
                        )
                        Text(L("辅助功能权限", "Accessibility Permission"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(PanelDesign.textPrimary)
                        Spacer()
                        Label(
                            accessibilityGranted ? L("已授权", "Granted") : L("未授权", "Not Granted"),
                            appSymbol: accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accessibilityGranted ? PanelDesign.success : PanelDesign.warning)
                    }

                    Text(appState.permissionMessage ?? L("用于自动粘贴与按键显示", "For auto-paste and keystroke HUD"))
                        .font(.system(size: 12))
                        .foregroundStyle(PanelDesign.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            openAccessibilitySettings()
                        } label: {
                            Label(L("打开系统设置", "Open Settings"), appSymbol: "gearshape")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: !accessibilityGranted))

                        if !accessibilityGranted {
                            Button {
                                refreshAccessibilityStatus()
                                DiagnosticLogger.info(
                                    .permission,
                                    "refresh ax=\(accessibilityGranted) screen=\(screenCaptureGranted)"
                                )
                            } label: {
                                Label(L("刷新状态", "Refresh"), appSymbol: "arrow.clockwise")
                            }
                            .buttonStyle(CapsuleActionButtonStyle())
                        }
                    }
                }
                .padding(16)

                SettingsDivider()

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        AppIcon(
                            systemName: "rectangle.dashed.badge.record",
                            size: .sm,
                            style: .badge(Color.red)
                        )
                        Text(L("屏幕录制权限", "Screen Recording Permission"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(PanelDesign.textPrimary)
                        Spacer()
                        Label(
                            screenCaptureGranted ? L("已授权", "Granted") : L("未授权", "Not Granted"),
                            appSymbol: screenCaptureGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(screenCaptureGranted ? PanelDesign.success : PanelDesign.warning)
                    }

                    Text(L("用于截图与录屏", "For screenshots and recording"))
                        .font(.system(size: 12))
                        .foregroundStyle(PanelDesign.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            openScreenCaptureSettings()
                        } label: {
                            Label(L("打开系统设置", "Open Settings"), appSymbol: "gearshape")
                        }
                        .buttonStyle(CapsuleActionButtonStyle(isProminent: !screenCaptureGranted))

                        if !screenCaptureGranted {
                            Button {
                                let before = screenCaptureGranted
                                _ = CGRequestScreenCaptureAccess()
                                refreshScreenCaptureStatus()
                                DiagnosticLogger.info(
                                    .permission,
                                    "requestScreenCapture before=\(before) after=\(screenCaptureGranted)"
                                )
                            } label: {
                                Label(L("请求权限", "Grant"), appSymbol: "hand.raised")
                            }
                            .buttonStyle(CapsuleActionButtonStyle())

                            Button {
                                refreshScreenCaptureStatus()
                                DiagnosticLogger.info(
                                    .permission,
                                    "refresh ax=\(accessibilityGranted) screen=\(screenCaptureGranted)"
                                )
                            } label: {
                                Label(L("刷新状态", "Refresh"), appSymbol: "arrow.clockwise")
                            }
                            .buttonStyle(CapsuleActionButtonStyle())
                        }
                    }
                }
                .padding(16)
            }

            if !accessibilityGranted || !screenCaptureGranted {
                SettingsFootnote(
                    L(
                        "若系统设置中已勾选仍显示未授权，请选中 PastePlus 点「-」移除后重新添加。",
                        "If PastePlus is already checked in System Settings but still shows Not Granted, select PastePlus, click \"-\" to remove it, and add it again."
                    )
                )
            }
        }
    } }

    /// 「关于与支持」页：版本与更新、帮助与反馈、诊断日志。
    dynamic var supportSettings: ViewPart<some View> { ViewPart {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(title: L("版本与更新", "Version & Updates")) {
                SettingsRow(
                    title: "PastePlus \(Self.packagedVersionLabel)",
                    detail: updateStatusDetail,
                    isHighlighted: highlightedTargetID == "software_update"
                ) {
                    Button {
                        updates.checkForUpdates()
                    } label: {
                        if updates.pendingInstallVersion != nil {
                            Label(L("立即安装", "Install Now"), appSymbol: "square.and.arrow.down")
                        } else {
                            Label(L("检查更新", "Check Now"), appSymbol: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(CapsuleActionButtonStyle(
                        isProminent: updates.availableVersion != nil || updates.pendingInstallVersion != nil
                    ))
                    .disabled(!updates.isConfigured)
                }
                .id("software_update")

                SettingsDivider()

                SettingsRow(
                    title: L("自动检查更新", "Check Automatically"),
                    isEnabled: updates.isConfigured
                ) {
                    SettingsToggle(isOn: Binding(
                        get: { updates.automaticallyChecks },
                        set: { updates.setAutomaticallyChecks($0) }
                    ))
                    .disabled(!updates.isConfigured)
                }

                SettingsDivider()

                SettingsRow(
                    title: L("自动下载并安装", "Auto-Install Updates"),
                    isEnabled: updates.isConfigured && updates.automaticallyChecks
                ) {
                    SettingsToggle(isOn: Binding(
                        get: { updates.automaticallyInstalls },
                        set: { updates.setAutomaticallyInstalls($0) }
                    ))
                    .disabled(!updates.isConfigured || !updates.automaticallyChecks)
                }

                SettingsDivider()

                SettingsRow(
                    title: L("接收测试版更新", "Receive Beta Updates"),
                    detail: L("提前体验新功能，关闭后下个正式版切回稳定版", "Early access; returns to stable on next release"),
                    isEnabled: updates.isConfigured
                ) {
                    SettingsToggle(isOn: Binding(
                        get: { updates.receivesBetaUpdates },
                        set: { updates.setReceivesBetaUpdates($0) }
                    ))
                    .disabled(!updates.isConfigured)
                }
            }

            SettingsGroup(title: L("帮助与反馈", "Help & Feedback")) {
                SettingsRow(title: L("使用指南", "User Guide")) {
                    supportLinkButton(L("打开", "Open"), url: AppLinks.userGuideURL)
                }

                SettingsDivider()

                SettingsRow(title: L("更新日志", "Changelog")) {
                    supportLinkButton(L("打开", "Open"), url: AppLinks.changelogURL)
                }

                SettingsDivider()

                SettingsRow(
                    title: L("反馈问题或建议", "Send Feedback"),
                    detail: L("附带诊断日志至 \(FeedbackMailPolicy.recipient)", "Includes logs, sent to \(FeedbackMailPolicy.recipient)")
                ) {
                    HStack(spacing: 8) {
                        Button {
                            _ = ClipboardCoordinator.shared.writeString(FeedbackMailPolicy.recipient, policy: .ignore)
                            diagnosticsMessage = L("已复制反馈邮箱。", "Feedback email copied.")
                            diagnosticsSucceeded = true
                        } label: {
                            Image(appSymbol: "doc.on.doc")
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                        .help(L("复制邮箱", "Copy Email"))
                        .accessibilityLabel(L("复制邮箱", "Copy Email"))

                        Button {
                            sendFeedback()
                        } label: {
                            Label(L("发送反馈", "Send Feedback"), appSymbol: "envelope")
                        }
                        .buttonStyle(CapsuleActionButtonStyle())
                    }
                }
            }

            SettingsGroup(
                title: L("诊断日志", "Diagnostic Logs"),
                footer: L("仅含运行与权限状态，不含剪贴板或截图内容。", "Runtime & permission status only — never clipboard or screenshots.")
            ) {
                HStack(spacing: 8) {
                    Button {
                        exportDiagnostics()
                    } label: {
                        Label(L("导出日志", "Export"), appSymbol: "square.and.arrow.up")
                    }
                    .buttonStyle(CapsuleActionButtonStyle())

                    Button {
                        DiagnosticLogger.revealInFinder()
                    } label: {
                        Label(L("在访达中显示", "Reveal"), appSymbol: "folder")
                    }
                    .buttonStyle(CapsuleActionButtonStyle())

                    Spacer(minLength: 0)

                    Button {
                        DiagnosticLogger.clear()
                        DiagnosticLogger.info(.settings, "logs cleared")
                        diagnosticsMessage = L("日志已清空。", "Logs cleared.")
                        diagnosticsSucceeded = true
                    } label: {
                        Label(L("清空日志", "Clear"), appSymbol: "trash")
                    }
                    .buttonStyle(CapsuleActionButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }

            if let diagnosticsMessage {
                Label(
                    diagnosticsMessage,
                    appSymbol: diagnosticsSucceeded
                        ? "checkmark.circle.fill"
                        : "exclamationmark.triangle.fill"
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(diagnosticsSucceeded ? PanelDesign.success : PanelDesign.danger)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    } }

    private func supportLinkButton(_ title: String, url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            Label(title, appSymbol: "arrow.up.right")
        }
        .buttonStyle(CapsuleActionButtonStyle())
    }

    private var updateStatusDetail: String {
        guard updates.isConfigured else { return L("当前构建未启用更新", "Updates unavailable in this build") }
        if let version = updates.pendingInstallVersion {
            return L("v\(version) 已就绪，空闲时自动安装", "v\(version) ready; installs when idle")
        }
        if let version = updates.downloadingVersion {
            return L("正在后台下载 v\(version)…", "Downloading v\(version)…")
        }
        if let version = updates.availableVersion {
            return L("发现新版本 v\(version)", "v\(version) available")
        }
        guard let date = updates.lastCheckDate else { return L("尚未检查更新", "Not checked yet") }
        let formatted = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLocalization.locale))
        return L("上次检查：\(formatted)", "Last checked: \(formatted)")
    }


    func refreshAccessibilityStatus() {
        accessibilityGranted = AXIsProcessTrusted()
        if accessibilityGranted {
            appState.permissionMessage = nil
        }
    }

    func refreshScreenCaptureStatus() {
        screenCaptureGranted = CGPreflightScreenCaptureAccess()
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openScreenCaptureSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// 默认邮件应用是「邮件」时直接带上日志附件；否则（Outlook、网页邮箱等）用 mailto 打开
    /// 用户选的默认邮件应用，并在访达中选中日志，让用户手动拖进邮件。
    /// `composeEmail` 总是走「邮件」，不能在用户另选了默认邮件应用时使用。
    func sendFeedback() {
        let snapshot = DiagnosticLogger.makeSnapshot(from: appState)
        let subject = FeedbackMailPolicy.subject(snapshot: snapshot)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PastePlus-Feedback", isDirectory: true)
        let logURL = directory.appendingPathComponent(DiagnosticLogPolicy.exportFileName(date: Date()))
        var attachment: URL?
        do {
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try DiagnosticLogger.writeExport(to: logURL, snapshot: snapshot)
            attachment = logURL
        } catch {
            DiagnosticLogger.error(.settings, "feedback log export failed")
        }

        let defaultMailApp = NSWorkspace.shared
            .urlForApplication(toOpen: URL(string: "mailto:\(FeedbackMailPolicy.recipient)")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        if let attachment, defaultMailApp == "com.apple.mail",
           let service = NSSharingService(named: .composeEmail) {
            let items: [Any] = [FeedbackMailPolicy.body(snapshot: snapshot, attachesLog: true), attachment]
            service.recipients = [FeedbackMailPolicy.recipient]
            service.subject = subject
            if service.canPerform(withItems: items) {
                service.perform(withItems: items)
                diagnosticsMessage = L("已打开邮件草稿，诊断日志已作为附件。", "Opened mail draft with diagnostic logs attached.")
                diagnosticsSucceeded = true
                DiagnosticLogger.info(.settings, "feedback compose with attachment")
                return
            }
        }

        let body = FeedbackMailPolicy.body(snapshot: snapshot, attachesLog: false)
        guard let url = FeedbackMailPolicy.mailtoURL(subject: subject, body: body),
              NSWorkspace.shared.open(url) else {
            diagnosticsMessage = L("未找到可用的邮件应用，请手动发送到 \(FeedbackMailPolicy.recipient)。", "No mail client found. Please send manually to \(FeedbackMailPolicy.recipient).")
            diagnosticsSucceeded = false
            DiagnosticLogger.warn(.settings, "feedback no mail client")
            if let attachment { NSWorkspace.shared.activateFileViewerSelecting([attachment]) }
            return
        }
        if let attachment {
            NSWorkspace.shared.activateFileViewerSelecting([attachment])
            diagnosticsMessage = L("已打开邮件应用，请把访达中选中的日志拖进邮件。", "Opened your mail app. Drag the selected log file from Finder into the email.")
        } else {
            diagnosticsMessage = L("已打开邮件应用；日志生成失败，可稍后用“导出日志”补发。", "Opened your mail app. Log export failed; you can attach it later using \"Export\".")
        }
        diagnosticsSucceeded = attachment != nil
        DiagnosticLogger.info(.settings, "feedback compose via mailto")
    }

    private func exportDiagnostics() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = DiagnosticLogPolicy.exportFileName(date: Date())
        panel.title = L("导出诊断日志", "Export Diagnostic Logs")
        panel.message = L("导出后发给开发者，用于排查快捷键或截图无法唤起的问题。", "Export and send to the developer to troubleshoot shortcut or screenshot issues.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DiagnosticLogger.writeExport(
                to: url,
                snapshot: DiagnosticLogger.makeSnapshot(from: appState)
            )
            diagnosticsMessage = L("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)")
            diagnosticsSucceeded = true
            DiagnosticLogger.info(.settings, "export ok")
        } catch {
            diagnosticsMessage = L("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
            diagnosticsSucceeded = false
            DiagnosticLogger.error(.settings, "export failed")
        }
    }
}
