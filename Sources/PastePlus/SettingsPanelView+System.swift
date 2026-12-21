import AppKit
import ApplicationServices
import CoreGraphics
import PastePlusCore
import SwiftUI

extension SettingsPanelView {
    var permissionSettings: some View {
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
    }

    var diagnosticsSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("反馈问题或建议", "Send Feedback"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PanelDesign.textPrimary)
                        Text(L("附带诊断日志至 \(FeedbackMailPolicy.recipient)", "Includes logs, sent to \(FeedbackMailPolicy.recipient)"))
                            .font(.system(size: 11))
                            .foregroundStyle(PanelDesign.textMuted)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button {
                        sendFeedback()
                    } label: {
                        Label(L("发送反馈", "Send Feedback"), appSymbol: "envelope")
                    }
                    .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }

            SettingsGroup {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("诊断日志", "Diagnostic Logs"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PanelDesign.textPrimary)
                        Text(L("仅含运行与权限状态，不含剪贴板或截图内容。", "Runtime & permission status only — never clipboard or screenshots."))
                            .font(.system(size: 11))
                            .foregroundStyle(PanelDesign.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Spacer(minLength: 0)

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

                    if let diagnosticsMessage {
                        Label(
                            diagnosticsMessage,
                            appSymbol: diagnosticsSucceeded
                                ? "checkmark.circle.fill"
                                : "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(diagnosticsSucceeded ? PanelDesign.success : PanelDesign.danger)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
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
