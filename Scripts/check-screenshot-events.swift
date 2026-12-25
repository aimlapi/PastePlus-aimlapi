// 运行 bash Scripts/check-screenshot-events.sh；只创建测试窗口，不读取截图、剪贴板或用户数据库。
@main
struct ScreenshotEventCheck {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            await ScreenshotCaptureController.checkEventRouting()
            print("ScreenshotEventCheck passed")
            NSApp.terminate(nil)
        }
        NSApp.run()
    }
}

extension ScreenshotCaptureController {
    /// 用真实 AppKit 窗口和合成事件验证归属、文本编辑与保存取消恢复。
    @MainActor
    static func checkEventRouting() async {
        let previousApplication = NSWorkspace.shared.frontmostApplication
        defer { previousApplication?.activate() }
        let controller = ScreenshotCaptureController()
        let overlay = ScreenshotOverlayPanel(screen: NSScreen.screens[0])
        overlay.level = .normal
        overlay.setFrame(NSRect(x: -10_000, y: -10_000, width: 400, height: 300), display: false)
        overlay.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        overlay.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        overlay.makeKey()
        try? await Task.sleep(for: .milliseconds(200))
        controller.panel = overlay
        controller.phase = .annotating
        controller.screenFrame = overlay.frame
        controller.selection = ScreenshotRect(x: -9_990, y: -9_990, width: 380, height: 280)
        let child = NSPanel(contentRect: overlay.frame, styleMask: [.titled], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        defer {
            controller.cancel()
            child.close()
        }

        func key(_ code: UInt16, window: NSWindow, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: repeatKey, keyCode: code
            )!
        }
        func click(_ window: NSWindow, at point: NSPoint = NSPoint(x: 100, y: 100), count: Int = 2) -> NSEvent {
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: count, pressure: 1
            )!
        }
        precondition(overlay.isKeyWindow && overlay.isVisible, "测试窗口未激活：key=\(overlay.isKeyWindow) visible=\(overlay.isVisible)")
        precondition(PanelEventRouting.accepts(key(36, window: overlay), in: overlay))

        // 保存框、其他面板的回车、Esc、删除、复制、撤销都不能触发截图操作。
        for code: UInt16 in [36, 76, 53, 51, 117, 8, 35, 6] {
            precondition(!controller.handleKey(key(code, window: child, flags: .command)))
        }
        let foreignClick = click(child)
        precondition(controller.handleMouse(foreignClick) === foreignClick)
        precondition(controller.phase == .annotating && controller.draftAnnotation == nil)

        // 工具栏移入选区后，双击控件也不能复制退出或生成标注。
        controller.annotationToolbarFrame = NSRect(x: -9_950, y: -9_950, width: 150, height: 100)
        let toolbarClick = click(overlay)
        precondition(controller.handleMouse(toolbarClick) === toolbarClick)
        precondition(controller.phase == .annotating && controller.draftAnnotation == nil)
        controller.annotationToolbarFrame = .zero

        // 验证 SwiftUI 实际布局会回传工具栏区域，而不只是手工指定矩形。
        overlay.setContent(ScreenshotOverlayView(controller: controller, displayID: CGMainDisplayID(), displayFrame: overlay.frame, previewImage: NSImage(size: overlay.frame.size)))
        overlay.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        let toolbarFrame = controller.annotationToolbarFrame
        precondition(!toolbarFrame.isEmpty && toolbarFrame.intersects(overlay.frame))
        let toolbarPoint = overlay.convertPoint(fromScreen: NSPoint(x: toolbarFrame.midX, y: toolbarFrame.midY))
        let laidOutClick = click(overlay, at: toolbarPoint)
        precondition(controller.handleMouse(laidOutClick) === laidOutClick)
        precondition(controller.draftAnnotation == nil)
        overlay.contentView = NSView(frame: NSRect(origin: .zero, size: overlay.frame.size))
        controller.annotationToolbarFrame = .zero

        let editor = NSTextView(frame: NSRect(x: 50, y: 50, width: 180, height: 100))
        overlay.contentView?.addSubview(editor)
        overlay.makeFirstResponder(editor)
        controller.annotationTool = .text
        controller.textDraft = TextDraft(anchorX: 0.1, anchorY: 0.1, text: "待编辑文字")
        let textClick = click(overlay)
        precondition(PanelEventRouting.isOverTextInput(textClick))
        precondition(controller.handleMouse(textClick) === textClick)
        precondition(controller.textDraft?.text == "待编辑文字")
        precondition(!controller.handleAnnotatingDoubleClick(at: NSPoint(x: -9_900, y: -9_900)))
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 0, length: 2), replacementRange: NSRange(location: NSNotFound, length: 0))
        controller.textDraft?.text = ""
        precondition(PanelEventRouting.hasMarkedText(in: overlay))
        precondition(!controller.handleKey(key(36, window: overlay)))
        precondition(!controller.handleKey(key(53, window: overlay)))
        precondition(controller.handleMouse(textClick) === textClick)
        precondition(!controller.handleAnnotatingDoubleClick(at: NSPoint(x: -9_900, y: -9_900)))
        precondition(controller.textDraft != nil)
        editor.unmarkText()
        editor.string = ""
        precondition(!controller.handleKey(key(6, window: overlay, flags: .command)))
        precondition(controller.textDraft != nil)
        precondition(controller.handleKey(key(53, window: overlay)), "编辑 Esc 未处理：key=\(overlay.isKeyWindow) marked=\(PanelEventRouting.hasMarkedText(in: overlay))")
        precondition(controller.textDraft == nil && controller.phase == .annotating)

        // 非标注输入框仍保留双击；空标注框则进入原复制流程，不写真实剪贴板。
        precondition(controller.handleMouse(textClick) === textClick)
        controller.textDraft = TextDraft(anchorX: 0.1, anchorY: 0.1, text: "")
        let singleTextClick = click(overlay, count: 1)
        precondition(controller.handleMouse(singleTextClick) === singleTextClick)
        precondition(controller.textDraft != nil)
        precondition(controller.screenImage == nil)
        controller.statusMessage = nil
        precondition(controller.handleMouse(textClick) == nil)
        precondition(controller.textDraft == nil && controller.statusMessage == "导出图片失败。")

        overlay.makeFirstResponder(nil)
        editor.removeFromSuperview()

        // 单击任意类型的旧标注后，删除只能作用于该项，且可以撤销。橡皮擦不是标注，不在此列。
        for kind in ScreenshotAnnotationKind.allCases where kind != .eraser {
            let selected = ScreenshotAnnotation(
                kind: kind, startX: 0.1, startY: 0.1, endX: 0.3, endY: 0.3,
                text: kind == .text ? "选中文字" : "",
                points: [.pen, .highlighter].contains(kind) ? [ScreenshotPoint(x: 0.1, y: 0.1), ScreenshotPoint(x: 0.3, y: 0.3)] : []
            )
            let other = ScreenshotAnnotation(kind: .rectangle, startX: 0.6, startY: 0.6, endX: 0.8, endY: 0.8)
            controller.annotations = [selected, other]
            let selection = controller.selection!
            // 椭圆只有线条附近可点，取最左端；其余类型取起点。
            let point = NSPoint(x: selection.minX + selection.width * 0.1, y: selection.maxY - selection.height * (kind == .ellipse ? 0.2 : 0.1))
            controller.pointerDown(at: point)
            controller.pointerUp(at: point)
            controller.pointerMoved(to: NSPoint(x: overlay.frame.minX, y: overlay.frame.minY))
            precondition(controller.selectedAnnotationID == selected.id, "移开鼠标不能丢失选中项")
            let feedbackID = controller.annotationSelectionFeedbackID
            precondition(feedbackID != nil, "单击已有标注应触发呼吸")
            controller.pointerDown(at: point)
            controller.pointerUp(at: point)
            precondition(controller.annotationSelectionFeedbackID != feedbackID, "重复单击同一标注仍应触发呼吸")
            precondition(controller.handleKey(key(51, window: overlay)))
            precondition(controller.annotations == [other], "Del 删除了未选中的标注：\(kind)")
            controller.undo()
            precondition(controller.annotations == [selected, other])
        }
        controller.annotations = []
        controller.undoStack = []
        controller.redoStack = []

        // 拖动新建图形仅选中，不触发呼吸，并保留直接删除能力。
        for kind in ScreenshotAnnotationKind.allCases where kind != .text && kind != .eraser {
            controller.annotationTool = kind
            let crop = controller.selection!
            let start = NSPoint(x: crop.minX + crop.width * 0.2, y: crop.maxY - crop.height * 0.2)
            let end = NSPoint(x: crop.minX + crop.width * 0.4, y: crop.maxY - crop.height * 0.35)
            controller.pointerDown(at: start)
            controller.pointerDragged(to: end)
            controller.pointerUp(at: end)
            precondition(controller.annotations.count == 1 && controller.annotations[0].kind == kind)
            precondition(controller.selectedAnnotationID == controller.annotations[0].id)
            precondition(controller.annotationSelectionFeedbackID == nil, "新建标注不应触发呼吸：\(kind)")
            precondition(controller.handleKey(key(51, window: overlay)))
            precondition(controller.annotations.isEmpty, "新建标注应保留直接删除能力")
        }
        controller.annotationTool = .text
        controller.undoStack = []
        controller.redoStack = []

        // 右下角输入长文字自动换行并向内避让，提交的框必须完整落在截图内。
        let crop = controller.selection!
        let longText = String(repeating: "边界内的文字", count: 8)
        let fontSize = max(10, controller.textFontNormalized * min(crop.width, crop.height))
        let layout = ScreenshotTextLayout.frame(
            text: longText, sequenceNumber: 21, fontSize: fontSize,
            anchor: CGPoint(x: crop.width - 1, y: crop.height - 1),
            selectionSize: CGSize(width: crop.width, height: crop.height)
        )
        precondition(layout.height > fontSize * 2 && layout.maxX <= crop.width && layout.maxY <= crop.height)
        for anchor in [CGPoint.zero, CGPoint(x: crop.width, y: 0), CGPoint(x: 0, y: crop.height)] {
            let cornerFrame = ScreenshotTextLayout.frame(
                text: longText, sequenceNumber: nil, fontSize: fontSize, anchor: anchor,
                selectionSize: CGSize(width: crop.width, height: crop.height)
            ).insetBy(dx: -ScreenshotTextLayout.horizontalPadding, dy: -ScreenshotTextLayout.verticalPadding)
            precondition(CGRect(x: 0, y: 0, width: crop.width, height: crop.height).contains(cornerFrame))
        }
        let shortAnchor = CGPoint(x: crop.width - 1, y: crop.height / 2)
        let shortFrame = ScreenshotTextLayout.frame(
            text: "中", sequenceNumber: nil, fontSize: fontSize, anchor: shortAnchor,
            selectionSize: CGSize(width: crop.width, height: crop.height)
        )
        let shortEditingFrame = ScreenshotTextLayout.frame(
            text: "中", sequenceNumber: nil, fontSize: fontSize, anchor: shortAnchor,
            selectionSize: CGSize(width: crop.width, height: crop.height), isEditing: true
        )
        precondition(shortFrame.minX == shortEditingFrame.minX, "靠右的短文字提交后不能跳位")
        controller.textDraft = TextDraft(
            anchorX: 0.999, anchorY: 0.999, text: longText, sequenceNumber: 21,
            fontSizeNormalized: controller.textFontNormalized
        )
        precondition(controller.commitTextDraft())
        let wrapped = controller.annotations.last!
        precondition(wrapped.startX >= 0 && wrapped.startY >= 0 && wrapped.endX <= 1 && wrapped.endY <= 1)
        precondition(wrapped.endY - wrapped.startY > fontSize * 2 / crop.height)
        precondition(controller.selectedAnnotationID == wrapped.id)
        precondition(controller.annotationSelectionFeedbackID == nil, "新建文字不应触发呼吸")

        // 使用合成底图验证实际 PNG 中有多行文字，且没有越出保存的文字框。
        for scale in [1, 2] {
            let width = Int(crop.width) * scale
            let height = Int(crop.height) * scale
            let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let png = ScreenshotRenderer.compose(
                cropped: bitmap.makeImage()!, selectionWidthPoints: crop.width,
                annotations: [wrapped], style: ScreenshotStyle(contentPadding: 0)
            )!
            let rendered = NSBitmapImageRep(data: png)!
            var rows = Set<Int>()
            for pixelY in 0..<rendered.pixelsHigh {
                for pixelX in 0..<rendered.pixelsWide {
                    let color = rendered.colorAt(x: pixelX, y: pixelY)!
                    if color.alphaComponent > 0.1 {
                        precondition(Double(pixelX) >= wrapped.startX * Double(width) - 1)
                        precondition(Double(pixelX) <= wrapped.endX * Double(width) + 1)
                        precondition(Double(pixelY) >= wrapped.startY * Double(height) - 1)
                        precondition(Double(pixelY) <= wrapped.endY * Double(height) + 1)
                        rows.insert(pixelY)
                    }
                }
            }
            precondition(rows.count > Int(fontSize) * scale * 2, "PNG 未绘制多行文字：\(scale)x")
        }
        controller.beginTextEdit(wrapped)

        // 实际多行编辑器应获得可用宽度，输入框完整位于截图内。
        overlay.setContent(ScreenshotOverlayView(controller: controller, displayID: CGMainDisplayID(), displayFrame: overlay.frame, previewImage: NSImage(size: overlay.frame.size)))
        overlay.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        guard let nativeEditor = overlay.firstResponder as? NSTextView,
              let scroll = nativeEditor.enclosingScrollView else {
            preconditionFailure("文字标注编辑器未获得焦点")
        }
        let editorFrame = scroll.convert(scroll.bounds, to: nil)
        let cropFrame = overlay.convertFromScreen(NSRect(x: crop.minX, y: crop.minY, width: crop.width, height: crop.height))
        precondition(nativeEditor.bounds.width > 20 && nativeEditor.textContainer!.containerSize.width > 20)
        precondition(cropFrame.contains(editorFrame), "输入框超出截图边界")
        controller.updateTextDraft("中")
        try? await Task.sleep(for: .milliseconds(100))
        let shortEditorWidth = nativeEditor.bounds.width
        nativeEditor.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0), replacementRange: NSRange(location: 1, length: 0))
        let composingText = nativeEditor.string
        controller.updateTextDraft("中")
        try? await Task.sleep(for: .milliseconds(100))
        precondition(nativeEditor.hasMarkedText() && nativeEditor.string == composingText, "SwiftUI 更新不能覆盖尚未确认的组词文字")
        precondition(shortEditorWidth >= 100, "短文字输入必须为中文组词预留空间")
        nativeEditor.unmarkText()
        nativeEditor.setMarkedText("拼音", selectedRange: NSRange(location: 0, length: 2), replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(!controller.handleKey(key(36, window: overlay)))
        precondition(!controller.handleKey(key(53, window: overlay)))
        nativeEditor.unmarkText()
        nativeEditor.insertText("粘贴文本", replacementRange: NSRange(location: 0, length: (nativeEditor.string as NSString).length))
        precondition(controller.textDraft?.text == "粘贴文本")
        nativeEditor.insertText(longText, replacementRange: NSRange(location: 0, length: (nativeEditor.string as NSString).length))
        precondition(controller.handleKey(key(36, window: overlay)))
        try? await Task.sleep(for: .milliseconds(100))
        precondition(controller.textDraft == nil && !(overlay.firstResponder is NSTextView), "提交后不能残留编辑焦点阻挡删除")
        overlay.contentView = NSView(frame: NSRect(origin: .zero, size: overlay.frame.size))
        controller.annotationToolbarFrame = .zero
        controller.beginTextEdit(controller.annotations.last!)
        let beforeOversizedEdit = controller.annotations.last!
        controller.updateTextDraft(String(repeating: "超长文字", count: 2_000))
        precondition(!controller.commitTextDraft(), "超高文字不得静默裁掉后提交")
        precondition(controller.textDraft != nil && controller.annotations.last == beforeOversizedEdit)
        controller.cancelTextDraft()
        controller.annotations = []
        precondition(controller.selectedAnnotationID == nil)
        precondition(!controller.handleKey(key(51, window: overlay)), "无选中项时删除不能误删其他标注")
        controller.undoStack = []
        controller.redoStack = []

        // 仅选中文字工具、尚未建立文本框时，也允许双击完成。
        controller.statusMessage = nil
        precondition(controller.handleMouse(click(overlay)) == nil)
        precondition(controller.statusMessage == "导出图片失败。")
        precondition(controller.handleKey(key(36, window: overlay, repeatKey: true)))
        precondition(controller.handleKey(key(53, window: overlay, repeatKey: true)))
        precondition(controller.phase == .annotating)

        // 普通画布仍能启动标注，且录屏设置窗口只关闭自身。
        controller.annotationTool = .rectangle
        _ = controller.handleMouse(click(overlay, count: 1))
        precondition(controller.dragSession != nil)
        controller.dragSession = nil
        controller.draftAnnotation = nil
        controller.recordSettingsPanel = child
        controller.showRecordPopover = true
        child.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        child.makeKey()
        for _ in 0..<50 where !child.isKeyWindow {
            try? await Task.sleep(for: .milliseconds(20))
        }
        precondition(!controller.handleKey(key(36, window: child)))
        precondition(controller.handleKey(key(53, window: child)), "录屏设置 Esc 未处理：key=\(child.isKeyWindow) visible=\(child.isVisible) accepts=\(PanelEventRouting.accepts(key(53, window: child), in: child)) marked=\(PanelEventRouting.hasMarkedText(in: child))")
        precondition(!controller.showRecordPopover && controller.phase == .annotating)

        // 长截图只让 HUD 接管按键，隐藏的画布不响应。
        controller.recordHUDPanel = child
        controller.phase = .scrollingCapture
        precondition(controller.keyboardEventWindow === child)
        precondition(!controller.handleKey(key(53, window: overlay)))
        controller.recordHUDPanel = nil
        controller.phase = .annotating

        // 使用临时合成图打开真实保存框，复现双击文件名，并验证取消可恢复截图。
        overlay.makeKey()
        try? await Task.sleep(for: .milliseconds(100))
        let bitmap = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        controller.screenImage = bitmap.makeImage()
        controller.download()
        guard let save = controller.activeSavePanel else { preconditionFailure("保存框未打开") }
        precondition(controller.blocksGlobalPanelActions)
        let sessionID = controller.captureSessionID
        controller.start()
        controller.download()
        precondition(controller.activeSavePanel === save && controller.captureSessionID == sessionID)
        for code: UInt16 in [36, 53, 51, 8, 6] {
            precondition(!controller.handleKey(key(code, window: save)))
        }
        let filenameClick = click(save)
        precondition(controller.handleMouse(filenameClick) === filenameClick)
        precondition(controller.phase == .annotating)
        save.cancel(nil)
        let deadline = Date().addingTimeInterval(5)
        while controller.activeSavePanel != nil, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        precondition(controller.activeSavePanel == nil, "取消保存未结束对话框")
        precondition(controller.phase == .annotating && controller.panel === overlay)

        // 验证选区阶段（.selecting）的桌面点击全屏兜底、Return 全屏兜底、窗口点击吸附，以及滚轮层级切换。
        let screenRect = ScreenshotRect(
            x: Double(overlay.frame.minX),
            y: Double(overlay.frame.minY),
            width: Double(overlay.frame.width),
            height: Double(overlay.frame.height)
        )
        let windowRect = ScreenshotRect(
            x: screenRect.minX + 40,
            y: screenRect.minY + 40,
            width: 200,
            height: 150
        )
        let elementRect = ScreenshotRect(
            x: screenRect.minX + 80,
            y: screenRect.minY + 80,
            width: 80,
            height: 40
        )

        func resetSelecting(withWindows list: [ScreenshotRect]) {
            controller.phase = .selecting
            controller.selection = nil
            controller.draftSelection = nil
            controller.dragSession = nil
            controller.windows = list
            controller.hoverWindow = nil
            controller.resetUIElementRecognition()
        }

        // 1. 点击无窗口的桌面区域应选中全屏。
        resetSelecting(withWindows: [windowRect])
        let desktopPoint = NSPoint(x: screenRect.minX + 10, y: screenRect.minY + 10)
        controller.pointerDown(at: desktopPoint)
        controller.pointerUp(at: desktopPoint)
        precondition(controller.phase == .annotating && controller.selection == screenRect, "点击桌面应回退选中全屏")

        // 2. 选区阶段无悬停窗口时按 Return 应选中全屏。
        resetSelecting(withWindows: [])
        precondition(controller.handleKey(key(36, window: overlay)))
        precondition(controller.phase == .annotating && controller.selection == screenRect, "选区阶段按 Return 应回退选中全屏")

        // 3. 点击窗口内区域应选中该窗口。
        resetSelecting(withWindows: [windowRect])
        let windowPoint = NSPoint(x: windowRect.midX, y: windowRect.midY)
        controller.pointerDown(at: windowPoint)
        controller.pointerUp(at: windowPoint)
        precondition(controller.phase == .annotating && controller.selection == windowRect, "点击窗口应选中该窗口")

        // 4. 滚轮层级切换：从元素向上扩到窗口、全屏，再向下缩回元素，点击提交当前层级。
        resetSelecting(withWindows: [windowRect])
        controller.hoverSnapHierarchy = ScreenshotSnapHierarchy.build(
            candidates: [.init(rect: elementRect, role: "AXButton")],
            preferredRect: elementRect,
            windowRect: windowRect,
            screenBounds: screenRect
        )
        controller.hasDetectedElementsForCurrentPoint = true
        controller.commitCurrentHierarchyTarget(showHint: false)
        precondition(controller.hoverSnapTarget?.kind == .element)
        if let cgScrollUp = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: 1,
            wheel2: 0,
            wheel3: 0
        ), let scrollUp = NSEvent(cgEvent: cgScrollUp) {
            let elemPoint = NSPoint(x: elementRect.midX, y: elementRect.midY)
            controller.handleSelectingScrollWheel(scrollUp, at: elemPoint)
            precondition(controller.hoverSnapTarget?.kind == .window && controller.hoverSnapLevelHint != nil, "向上滚动应扩展到窗口并显示层级提示")
            controller.handleSelectingScrollWheel(scrollUp, at: elemPoint)
            precondition(controller.hoverSnapTarget?.kind == .fullScreen, "继续向上滚动应扩展到全屏")
            controller.pointerDown(at: elemPoint)
            controller.pointerUp(at: elemPoint)
            precondition(controller.phase == .annotating && controller.selection == screenRect, "滚轮锁定全屏后点击应选中全屏")
        }

        overlay.orderOut(nil)
        precondition(!PanelEventRouting.accepts(key(53, window: overlay), in: overlay))
    }
}
