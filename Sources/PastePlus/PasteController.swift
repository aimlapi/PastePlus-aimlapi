import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PastePlusCore
import CoreGraphics
import Foundation

@MainActor
enum PasteController {
    enum Result {
        case pasted
        case copiedNoTarget
        /// Nothing could be written to the pasteboard (e.g. a file record whose files are gone).
        case writeFailed
        case activationFailed
        case copiedNeedsPermission(prompted: Bool)
    }

    private static var promptPolicy = AccessibilityPromptPolicy()
    /// 正在等待目标到前台的请求。新的粘贴请求会取代旧的。
    private static var activationWaiter: ActivationWaiter?
    /// 正在等待修饰键松开的纯文本直贴任务。
    private static var plainPasteTask: Task<Void, Never>?

    enum PlainTextPasteResult {
        case pasted
        case copiedNoTarget
        case nonTextOrEmpty
        case sensitive
        case writeFailed
        case copiedNeedsPermission(prompted: Bool)
    }

    /// - Parameter source: 触发来源，只用于诊断日志，例如 `history-clothesline`。
    static func paste(
        record: ClipboardRecord,
        targetApplication: NSRunningApplication?,
        source: String = "-",
        completion: @escaping (Result) -> Void
    ) {
        activationWaiter?.cancel()
        activationWaiter = nil
        let trace = PasteTrace(source: source, kind: record.kind.rawValue, target: targetApplication)
        guard ClipboardCoordinator.shared.writeRecord(record, policy: .ignore) else {
            trace.finish("writeFailed")
            completion(.writeFailed)
            return
        }
        trace.mark("write")
        guard let targetApplication,
              !targetApplication.isTerminated,
              targetApplication.bundleIdentifier != Bundle.main.bundleIdentifier else {
            trace.finish("noTarget")
            completion(.copiedNoTarget)
            return
        }
        guard AXIsProcessTrusted() else {
            let shouldPrompt = promptPolicy.shouldPrompt()
            if shouldPrompt {
                promptForAccessibility()
            }
            trace.finish("needsPermission")
            completion(.copiedNeedsPermission(prompted: shouldPrompt))
            return
        }

        // 协作式激活：PastePlus 先把前台让给目标，目标的激活请求才不会被系统推迟或拒绝。
        // 晾衣架面板可以点穿，用户点进下层应用再双击卡片时，PastePlus 刚被切回前台，
        // 不让出的话这一跳尤其容易被系统拖慢。
        NSApp.yieldActivation(to: targetApplication)
        guard targetApplication.activate(options: []) else {
            trace.finish("activateRejected")
            completion(.activationFailed)
            return
        }
        trace.mark("activate")
        trace.probeMainQueue()

        // Activation is asynchronous. Never post a global key until the target is really frontmost.
        // 监听激活通知，目标一到前台立即发送，不再按固定间隔轮询。
        let waiter = ActivationWaiter(targetPID: targetApplication.processIdentifier) { outcome in
            activationWaiter = nil
            trace.mark(outcome.rawValue)
            guard outcome.isActivated, !targetApplication.isTerminated else {
                trace.finish("activationFailed")
                completion(.activationFailed)
                return
            }
            sendCommandV()
            trace.finish("pasted")
            promptPolicy.reset()
            completion(.pasted)
        }
        activationWaiter = waiter
        waiter.start(timeout: .milliseconds(500))
    }

    static func pastePlainTextInFrontmostApp(
        source: String = "plain-text-hotkey",
        completion: @escaping (PlainTextPasteResult) -> Void
    ) {
        plainPasteTask?.cancel()
        plainPasteTask = nil
        activationWaiter?.cancel()
        activationWaiter = nil

        let readResult = ClipboardCoordinator.shared.readCurrentPlainTextForPlainPaste()
        let text: String
        let hadRichFormatting: Bool
        switch readResult {
        case .sensitive:
            completion(.sensitive)
            return
        case .nonTextOrEmpty:
            completion(.nonTextOrEmpty)
            return
        case let .text(value, rich):
            text = value
            hadRichFormatting = rich
        }

        let targetApplication = NSWorkspace.shared.frontmostApplication
        let trace = PasteTrace(source: source, kind: "plain-text", target: targetApplication)
        guard ClipboardCoordinator.shared.writePlainTextFromDirectAction(
            text,
            hadRichText: hadRichFormatting,
            sourceApplication: targetApplication
        ) else {
            trace.finish("writeFailed")
            completion(.writeFailed)
            return
        }
        trace.mark("write")

        guard let targetApplication,
              !targetApplication.isTerminated,
              targetApplication.bundleIdentifier != Bundle.main.bundleIdentifier else {
            trace.finish("noTarget")
            completion(.copiedNoTarget)
            return
        }

        guard AXIsProcessTrusted() else {
            let shouldPrompt = promptPolicy.shouldPrompt()
            if shouldPrompt {
                promptForAccessibility()
            }
            trace.finish("needsPermission")
            completion(.copiedNeedsPermission(prompted: shouldPrompt))
            return
        }

        // Wait up to 250ms for held Shift/Option/Control keys from the global hotkey to release.
        let heldMask: CGEventFlags = [.maskShift, .maskAlternate, .maskControl]
        plainPasteTask = Task { @MainActor in
            let deadline = ProcessInfo.processInfo.systemUptime + 0.25
            while ProcessInfo.processInfo.systemUptime < deadline {
                let flags = CGEventSource.flagsState(.hidSystemState)
                if flags.intersection(heldMask).isEmpty {
                    break
                }
                try? await Task.sleep(for: .milliseconds(15))
                if Task.isCancelled { return }
            }
            plainPasteTask = nil
            guard !targetApplication.isTerminated else {
                trace.finish("targetTerminated")
                completion(.copiedNoTarget)
                return
            }
            sendCommandV()
            trace.finish("pasted")
            promptPolicy.reset()
            completion(.pasted)
        }
    }

    private static func promptForAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        let keyCode = pasteVirtualKeyCode()
        // 附加左侧 Command 设备位（NX_DEVICELCMDKEYMASK），兼容检查设备修饰位的跨平台应用。
        let flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x000008)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyDown?.flags = flags
        keyUp?.flags = flags
        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
    }

    private static func pasteVirtualKeyCode() -> CGKeyCode {
        let fallback = CGKeyCode(kVK_ANSI_V)
        if let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() {
            if let idPointer = TISGetInputSourceProperty(current, kTISPropertyInputSourceID) {
                let id = Unmanaged<CFString>.fromOpaque(idPointer).takeUnretainedValue() as String
                if id.uppercased().contains("QWERTYCMD") {
                    return fallback
                }
            }
            if let resolved = virtualKeyCode(for: "v", in: current) {
                return resolved
            }
        }
        if let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let resolved = virtualKeyCode(for: "v", in: ascii) {
            return resolved
        }
        return fallback
    }

    private static func virtualKeyCode(for character: String, in inputSource: TISInputSource) -> CGKeyCode? {
        guard let rawPointer = TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawPointer).takeUnretainedValue() as Data
        let keyboardType = UInt32(LMGetKbdType())
        return layoutData.withUnsafeBytes { buffer -> CGKeyCode? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return nil
            }
            for code: UInt16 in 0..<128 {
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(
                    layout,
                    code,
                    UInt16(kUCKeyActionDown),
                    0,
                    keyboardType,
                    OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    chars.count,
                    &length,
                    &chars
                )
                if status == noErr,
                   length == 1,
                   String(utf16CodeUnits: chars, count: 1).lowercased() == character {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }
}

/// 等待目标应用到达前台的结果。原始值写入诊断日志。
private enum ActivationOutcome: String {
    /// 收到激活通知。
    case notified
    /// 开始等待时目标已在前台。
    case alreadyFrontmost
    /// 没收到通知，但超时时目标已在前台。
    case frontmostAtTimeout
    case timedOut

    var isActivated: Bool { self != .timedOut }
}

/// 等待目标应用真正到达前台。
///
/// 收到系统的激活通知就立即回调；超时前没等到，最后再核对一次前台应用。
@MainActor
private final class ActivationWaiter {
    private let targetPID: pid_t
    private var completion: ((ActivationOutcome) -> Void)?
    private var observer: NSObjectProtocol?
    private var timeoutTask: Task<Void, Never>?

    init(targetPID: pid_t, completion: @escaping (ActivationOutcome) -> Void) {
        self.targetPID = targetPID
        self.completion = completion
    }

    func start(timeout: Duration) {
        let targetPID = targetPID
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard application?.processIdentifier == targetPID else { return }
            MainActor.assumeIsolated {
                self?.finish(.notified)
            }
        }
        // 目标可能在开始监听前就已经到了前台，此时不会再收到通知。
        if isTargetFrontmost {
            finish(.alreadyFrontmost)
            return
        }
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self else { return }
            self.finish(self.isTargetFrontmost ? .frontmostAtTimeout : .timedOut)
        }
    }

    /// 被新的粘贴请求取代：不再回调。
    func cancel() {
        completion = nil
        tearDown()
    }

    private var isTargetFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID
    }

    private func finish(_ outcome: ActivationOutcome) {
        let completion = completion
        self.completion = nil
        tearDown()
        completion?(outcome)
    }

    private func tearDown() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = nil
        timeoutTask?.cancel()
        timeoutTask = nil
    }
}

/// 一次自动粘贴的耗时记录，写入诊断日志。
///
/// 用户反馈「粘贴慢」时，从导出的日志里就能看出慢在点击处理、写剪贴板、
/// 等目标应用到前台，还是主线程被渲染占满（`mainQueue` 偏大）。
@MainActor
private final class PasteTrace {
    private let source: String
    private let kind: String
    private let target: String
    private let startedAt = ProcessInfo.processInfo.systemUptime
    /// 触发粘贴的鼠标或键盘事件到开始处理之间的延迟。
    private let inputLag: TimeInterval?
    private let wasActive = NSApp.isActive
    private let frontmostBefore = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"
    private var marks: [String] = []
    private var mainQueueLag: TimeInterval?

    init(source: String, kind: String, target: NSRunningApplication?) {
        self.source = source
        self.kind = kind
        self.target = target?.bundleIdentifier ?? "-"
        if let event = NSApp.currentEvent,
           [.leftMouseUp, .leftMouseDown, .keyDown].contains(event.type) {
            let lag = startedAt - event.timestamp
            inputLag = lag >= 0 && lag < 10 ? lag : nil
        } else {
            inputLag = nil
        }
    }

    func mark(_ name: String) {
        marks.append("\(name)=\(Self.milliseconds(ProcessInfo.processInfo.systemUptime - startedAt))")
    }

    /// 主线程排队延迟：此刻排入主线程的任务要等多久才执行。
    func probeMainQueue() {
        let queuedAt = ProcessInfo.processInfo.systemUptime
        Task { @MainActor in
            self.mainQueueLag = ProcessInfo.processInfo.systemUptime - queuedAt
        }
    }

    func finish(_ result: String) {
        let total = ProcessInfo.processInfo.systemUptime - startedAt
        var parts = [
            "result=\(result)",
            "source=\(source)",
            "kind=\(kind)",
            "target=\(target)",
            "frontBefore=\(frontmostBefore)",
            "appActive=\(wasActive)",
            "input=\(inputLag.map(Self.milliseconds) ?? "-")"
        ]
        parts.append(contentsOf: marks)
        parts.append("mainQueue=\(mainQueueLag.map(Self.milliseconds) ?? "-")")
        parts.append("total=\(Self.milliseconds(total))")
        let message = parts.joined(separator: " ")
        if result == "pasted" {
            DiagnosticLogger.info(.paste, message)
        } else {
            DiagnosticLogger.warn(.paste, message)
        }
    }

    private static func milliseconds(_ seconds: TimeInterval) -> String {
        "\(Int((seconds * 1000).rounded()))ms"
    }
}
