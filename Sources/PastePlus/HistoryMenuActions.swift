import AppKit
import PastePlusCore

/// 晾衣架卡片右键菜单的动作调度目标。
///
/// 菜单由 AppKit 弹出，因此需要一个 NSObject 承接 `NSMenuItem` 的 action。
/// 每次弹出菜单都新建一个目标并持有这张卡片的动作，多张卡片的菜单不会互相串味。
@MainActor
final class HistoryMenuActionTarget: NSObject {
    private var actions: [() -> Void] = []

    /// 构造一个菜单项，点击时执行 `action`。
    ///
    /// `NSMenuItem.target` 是弱引用，菜单构造完后再没有别处持有本目标；
    /// 由菜单项强持有，否则目标立即释放，菜单项找不到响应者而全部变灰。
    func item(
        _ title: String,
        isChecked: Bool = false,
        isEnabled: Bool = true,
        keyEquivalent: String = "",
        keyModifiers: NSEvent.ModifierFlags = [],
        action: @escaping () -> Void
    ) -> NSMenuItem {
        let item = RetainingMenuItem(
            title: title,
            action: isEnabled ? #selector(performAction(_:)) : nil,
            keyEquivalent: keyEquivalent
        )
        item.keyEquivalentModifierMask = keyModifiers
        item.retainedTarget = self
        item.target = self
        item.tag = actions.count
        item.state = isChecked ? .on : .off
        item.isEnabled = isEnabled
        actions.append(action)
        return item
    }

    /// 带子菜单的菜单项。
    func submenu(_ title: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        items.forEach { menu.addItem($0) }
        item.submenu = menu
        return item
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }
}

/// 强持有动作目标的菜单项，目标随菜单一起释放。
private final class RetainingMenuItem: NSMenuItem {
    var retainedTarget: AnyObject?
}
