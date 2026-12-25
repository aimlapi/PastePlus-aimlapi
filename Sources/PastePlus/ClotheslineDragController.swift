import AppKit
import ApplicationServices
import CoreGraphics
import PastePlusCore

/// 拖放过程中的距离阈值。判定规则集中在 Core 的 `ClotheslineDropPolicy`。
enum ClotheslineDragController {
    /// 拖拽开始超过这个距离才认为是拖拽，避免与点击选中冲突。
    static let dragThreshold: CGFloat = ClotheslineDropPolicy.dragThreshold
    /// 落点与起点距离小于这个值时视为「原地松手」，即取消拖拽。
    static let cancelDistance: CGFloat = ClotheslineDropPolicy.cancelDistance
}

/// 拖放落点的目标 App 定位与最终落地。
///
/// 拖放发生时 PastePlus 仍是前台 App（面板激活了它），
/// 因此不能用 frontmost 判断目标，必须用落点坐标做定位。
///
/// 定位优先用窗口列表而不是 AX 命中测试：晾衣架面板是 `.floating` 层级，
/// 浮在目标 App 之上，AX 命中测试会先打到我们自己的面板。
/// 窗口列表可以直接跳过自家进程，找到真正在光标下方的那个 App。
enum ClotheslineDropResolver {
    /// 命中落点处的目标 App。落点不在任何其他应用上时返回 nil。
    @MainActor
    static func application(atScreenPoint point: NSPoint) -> NSRunningApplication? {
        let quartzPoint = quartzPoint(fromAppKitPoint: point)
        if let application = applicationFromWindowList(atQuartzPoint: quartzPoint) {
            return application
        }
        return applicationFromAccessibility(atQuartzPoint: quartzPoint)
    }

    @MainActor
    private static func quartzPoint(fromAppKitPoint point: NSPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return CGPoint(
            x: point.x,
            y: ClotheslineDropPolicy.quartzY(
                fromAppKitY: point.y,
                primaryScreenHeight: primaryHeight
            )
        )
    }

    /// 用窗口列表找到光标下方最靠前的、且不属于本 App 的窗口。
    @MainActor
    private static func applicationFromWindowList(atQuartzPoint point: CGPoint) -> NSRunningApplication? {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var best: (application: NSRunningApplication, layer: Int)?

        for window in windowList {
            guard let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != ownPID,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let boundsDict = window[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }
            // 只接受可接收拖放的普通应用窗口层。
            guard layer == 0 else { continue }
            guard bounds.contains(point) else { continue }
            // 透明或不可见窗口不作为目标。
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha < 0.1 {
                continue
            }
            guard let application = NSRunningApplication(processIdentifier: ownerPID),
                  !application.isTerminated,
                  application.bundleIdentifier != Bundle.main.bundleIdentifier else {
                continue
            }
            if best == nil || layer > best!.layer {
                best = (application, layer)
            }
        }
        return best?.application
    }

    /// AX 命中测试作为兜底。窗口列表拿不到目标时再试一次。
    @MainActor
    private static func applicationFromAccessibility(atQuartzPoint point: CGPoint) -> NSRunningApplication? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var hitElement: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(point.x),
            Float(point.y),
            &hitElement
        )
        guard result == .success, let hitElement else { return nil }

        var pid: pid_t = 0
        guard AXUIElementGetPid(hitElement, &pid) == .success, pid > 0 else { return nil }

        let application = NSRunningApplication(processIdentifier: pid)
        // 命中自己说明落点在自家面板上，不能作为粘贴目标。
        guard application?.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return application
    }
}
