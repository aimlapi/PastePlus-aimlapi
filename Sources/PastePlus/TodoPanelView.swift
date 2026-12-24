import AppKit
import PastePlusCore
import SwiftUI

struct TodoPanelView: View {
    @ObservedObject var appState: AppState
    var onTogglePinned: (Bool) -> Void
    var onClose: () -> Void
    var onAutoHideSuspensionChange: (Bool) -> Void

    @ObservedObject private var theme = PanelThemeController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var selectedCategory: String? = nil
    @State private var selectedTab: TodoPanelTab = .todos
    @State private var selectedFilter: TodoListFilter = .all
    @State private var selectedTodoID: UUID?
    @State private var isPinned = false
    @State private var isCreatingTodo = false
    @State private var editingTodo: TodoItem?
    @State private var feedback: TodoFeedback?
    @State private var feedbackDismissTask: Task<Void, Never>?

    var body: some View {
        let _ = theme.revision
        let visibleTodos = filteredTodos
        VStack(spacing: 0) {
            header(filteredCount: visibleTodos.count)
                .frame(height: PanelUI.headerHeight)
            Rectangle().fill(PanelDesign.hairline).frame(height: 1)
            Group {
                if selectedTab == .todos {
                    GeometryReader { geometry in
                        HStack(spacing: 0) {
                            categoryRail
                                .frame(width: categoryRailWidth(for: geometry.size.width))
                            Rectangle().fill(PanelDesign.hairline).frame(width: 1)
                            VStack(spacing: 0) {
                                statusFilterBar
                                Rectangle().fill(PanelDesign.hairline).frame(height: 1)
                                todoList(todos: visibleTodos)
                            }
                        }
                    }
                } else {
                    QRCodeListContent(appState: appState)
                }
            }
        }
        .premiumPanelBackground()
        .appColorScheme()
        .background(KeyboardHandlingView(onKeyDown: handleKey))
        .overlay(alignment: .bottom) {
            if let feedback {
                feedbackBanner(feedback)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : PanelDesign.panelAnimation, value: feedback)
        .onChange(of: visibleTodos.map(\.id)) {
            ensureValidSelection(in: visibleTodos)
        }
        .onChange(of: appState.categoryPaths) {
            if let selectedCategory, !appState.categoryPaths.contains(selectedCategory) {
                self.selectedCategory = nil
            }
        }
        .onChange(of: hasPresentedChildInteraction) {
            onAutoHideSuspensionChange(hasPresentedChildInteraction)
        }
        .onDisappear {
            feedbackDismissTask?.cancel()
            feedbackDismissTask = nil
            onAutoHideSuspensionChange(false)
        }
        #if PASTEPLUS_DEBUG_TOOLS
        .onReceive(appState.debugUIControl.$todoTab) { command in
            guard let command else { return }
            appState.debugUIControl.consumeTodoTab(command)
            switch command.key.lowercased() {
            case "todos", "todo": selectedTab = .todos
            case "qrcodes", "qrcode", "qr": selectedTab = .qrCodes
            default: break
            }
        }
        .debugAutomationIdentifier(AccessibilityIdentifiers.todoPanel)
        #endif
        .popover(item: $editingTodo, arrowEdge: .trailing) { todo in
            TodoEditorPopover(todo: todo) { draft in
                if appState.updateTodo(
                    todo,
                    title: draft.title,
                    detail: draft.detail,
                    categoryPath: draft.categoryPath,
                    externalLinkString: draft.externalLinkString,
                    dueDate: draft.dueDate,
                    priority: draft.priority
                ) {
                    editingTodo = nil
                    showFeedback(.todoUpdated)
                }
            } onCancel: {
                editingTodo = nil
            }
        }
    }

    private dynamic func header(filteredCount: Int) -> ViewPart<some View> { ViewPart {
        GeometryReader { geometry in
            HStack(spacing: PanelDesign.spacingS) {
                PanelToolbarIconButton(systemName: "arrow.clockwise", helpText: L("重置筛选", "Reset Filters")) {
                    selectedCategory = nil
                    selectedFilter = .all
                }

                if geometry.size.width >= 430 {
                    PanelStatusChip(
                        text: compactHeaderSubtitle(filteredCount: filteredCount),
                        systemImage: selectedTab.systemImage
                    )
                    .help(headerSubtitle(filteredCount: filteredCount))
                }

                HStack(spacing: PanelDesign.spacingS) {
                    tabFilter(.todos)
                    tabFilter(.qrCodes)
                }

                Spacer(minLength: 4)

                if selectedTab == .todos {
                    PanelToolbarIconButton(systemName: "plus", helpText: L("新建待办", "New Todo")) {
                        isCreatingTodo = true
                    }
                    .popover(isPresented: $isCreatingTodo, arrowEdge: .top) {
                        TodoEditorPopover(todo: nil) { draft in
                            if appState.createTodo(
                                title: draft.title,
                                detail: draft.detail,
                                categoryPath: draft.categoryPath,
                                externalLinkString: draft.externalLinkString,
                                dueDate: draft.dueDate,
                                priority: draft.priority
                            ) != nil {
                                isCreatingTodo = false
                                selectedFilter = .all
                                selectedCategory = nil
                                selectedTodoID = appState.todos.first?.id
                                showFeedback(.todoCreated)
                            }
                        } onCancel: {
                            isCreatingTodo = false
                        }
                    }
                }

                PanelToolbarIconButton(
                    systemName: isPinned ? "pin.fill" : "pin",
                    helpText: isPinned ? L("取消钉住待办面板", "Unpin Todo Panel") : L("钉住待办面板", "Pin Todo Panel"),
                    foreground: isPinned ? PanelDesign.accent : PanelDesign.textMuted
                ) {
                    isPinned.toggle()
                    onTogglePinned(isPinned)
                }

                PanelToolbarIconButton(systemName: "xmark", helpText: L("关闭待办面板", "Close Todo Panel"), action: onClose)
            }
            .padding(.horizontal, PanelUI.headerHorizontalPadding)
            .padding(.vertical, PanelUI.headerVerticalPadding)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background {
            if PanelTheme.usesNativeLiquidGlass && !reduceTransparency {
                let scale = 0.20 + 0.80 * NativeLiquidGlassPolicy.normalizedOpacity(PanelTheme.surfaceOpacity)
                (PanelDesign.isDark
                    ? Color(red: 0.11, green: 0.13, blue: 0.17).opacity(0.42 * scale)
                    : Color.white.opacity(0.42 * scale))
            } else if PanelTheme.isTranslucent && !reduceTransparency {
                PanelDesign.bgElevated.opacity(0.32)
            } else {
                PanelBackdrop(level: .elevated)
            }
        }
    } }

    private func headerSubtitle(filteredCount: Int) -> String {
        switch selectedTab {
        case .todos:
            let categoryTitle = selectedCategory.map { TodoFactory.displayCategoryPath($0) } ?? L("全部", "All")
            return L("\(filteredCount) 项 · \(categoryTitle)", "\(filteredCount) items · \(categoryTitle)")
        case .qrCodes:
            return L("\(appState.qrCodes.count) 个二维码", "\(appState.qrCodes.count) QR codes")
        }
    }

    private func compactHeaderSubtitle(filteredCount: Int) -> String {
        selectedTab == .todos
            ? L("\(filteredCount) 项", "\(filteredCount)")
            : L("\(appState.qrCodes.count) 个", "\(appState.qrCodes.count)")
    }

    private dynamic var statusFilterBar: ViewPart<some View> { ViewPart {
        GeometryReader { geometry in
            HStack(spacing: PanelDesign.spacingS) {
                ForEach(TodoListFilter.allCases) { filter in
                    PanelFilterButton(
                        title: filter.panelTitle,
                        tint: filter.panelTint,
                        isSelected: selectedFilter == filter,
                        isCompact: true
                    ) {
                        selectedFilter = filter
                    }
                    .layoutPriority(1)
                }
                if geometry.size.width >= 285 {
                    Spacer(minLength: 4)
                    Text(L("⌘N 新建", "⌘N New"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PanelDesign.mutedInk)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: 42)
        .background(
            PanelTheme.usesNativeLiquidGlass && !reduceTransparency
                ? (PanelDesign.isDark
                    ? Color(red: 0.10, green: 0.12, blue: 0.16).opacity(0.32 * (0.20 + 0.80 * NativeLiquidGlassPolicy.normalizedOpacity(PanelTheme.surfaceOpacity)))
                    : Color.white.opacity(0.30 * (0.20 + 0.80 * NativeLiquidGlassPolicy.normalizedOpacity(PanelTheme.surfaceOpacity))))
                : PanelDesign.bgElevated
        )
    } }

    /// 小屏缩窄分类栏，为筛选按钮和待办内容保留空间。
    private func categoryRailWidth(for panelWidth: CGFloat) -> CGFloat {
        min(196, max(150, panelWidth * 0.35))
    }

    private dynamic var categoryRail: ViewPart<some View> { ViewPart {
        let counts = Dictionary(grouping: appState.todos, by: \.categoryPath).mapValues(\.count)
        return ScrollView(showsIndicators: false) {
            LazyVStack(spacing: PanelDesign.spacingS) {
                categoryButton(nil, title: L("全部", "All"), count: appState.todos.count)
                ForEach(appState.categoryPaths, id: \.self) { path in
                    categoryButton(path, title: TodoFactory.displayCategoryPath(path), count: counts[path, default: 0])
                }
            }
            .padding(12)
        }
        .frame(minWidth: 188)
        .background {
            if PanelTheme.usesNativeLiquidGlass && !reduceTransparency {
                PanelBackdrop(level: .sidebar)
            } else if PanelTheme.isTranslucent && !reduceTransparency {
                PanelDesign.bgSidebar.opacity(0.36)
            } else {
                PanelBackdrop(level: .sidebar)
            }
        }
        .contentShape(Rectangle())
    } }

    private dynamic func todoList(todos: [TodoItem]) -> ViewPart<some View> { ViewPart {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: PanelDesign.spacingM) {
                    if todos.isEmpty {
                        emptyState
                    } else {
                        ForEach(todos) { todo in
                            TodoRow(
                                todo: todo,
                                isSelected: selectedTodoID == todo.id,
                                toggle: {
                                    withAnimation(reduceMotion ? nil : PanelDesign.panelAnimation) {
                                        appState.toggleTodo(todo)
                                    }
                                },
                                openLink: {
                                    if let value = todo.externalLinkString, let url = URL(string: value) {
                                        NSWorkspace.shared.open(url)
                                    }
                                },
                                edit: {
                                    selectedTodoID = todo.id
                                    editingTodo = todo
                                },
                                delete: {
                                    deleteTodo(todo)
                                }
                            )
                            .id(todo.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedTodoID = todo.id
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(Color.clear)
            .onChange(of: selectedTodoID) {
                guard let selectedTodoID else {
                    return
                }
                withAnimation(reduceMotion ? nil : PanelDesign.panelAnimation) {
                    proxy.scrollTo(selectedTodoID, anchor: .center)
                }
            }
        }
    } }

    private var emptyState: some View {
        PanelEmptyState(
            systemName: selectedFilter == .completed ? "checkmark.seal" : "tray",
            title: selectedFilter == .completed ? L("还没有已完成待办", "No completed todos yet") : L("当前筛选没有待办", "No todos in this filter"),
            detail: L("点击右上角加号或按 ⌘N 新建一条待办。", "Click + in the top right or press ⌘N to create a todo."),
            minHeight: 180
        )
    }

    private var filteredTodos: [TodoItem] {
        TodoListPresentation.items(
            appState.todos,
            filter: selectedFilter,
            categoryPath: selectedCategory
        )
    }

    private var selectedTodo: TodoItem? {
        guard let selectedTodoID else {
            return nil
        }
        return filteredTodos.first(where: { $0.id == selectedTodoID })
    }

    private var hasPresentedChildInteraction: Bool {
        isCreatingTodo || editingTodo != nil
    }

    private dynamic func categoryButton(_ key: String?, title: String, count: Int) -> ViewPart<some View> { ViewPart {
        let isSelected = selectedCategory == key
        return Button {
            withAnimation(reduceMotion ? nil : PanelDesign.panelAnimation) {
                selectedCategory = key
            }
        } label: {
            HStack(spacing: PanelDesign.spacingS) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(isSelected ? PanelDesign.accent : Color.clear)
                    .frame(width: PanelDesign.accentBarWidth, height: 16)
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? PanelDesign.textPrimary : PanelDesign.textMuted)
                    .layoutPriority(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelDesign.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(PanelDesign.bgHighlight)
                    .clipShape(PanelChromeShape(role: .capsule))
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, 10)
        }
        .buttonStyle(.plain)
        .background(isSelected ? PanelDesign.selectedFill : Color.clear)
        .overlay(
            PanelChromeBorder(
                role: .card,
                color: isSelected ? PanelDesign.accent.opacity(0.55) : Color.clear,
                calibrationColor: PanelDesign.accentSecondary
            )
        )
        .clipShape(PanelChromeShape(role: .card))
        .contentShape(PanelChromeShape(role: .card))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(title)
    } }

    private func tabFilter(_ tab: TodoPanelTab) -> some View {
        PanelFilterButton(title: tab.title, tint: tab.tint, isSelected: selectedTab == tab) {
            selectedTab = tab
        }
    }

    private func ensureValidSelection(in todos: [TodoItem]? = nil) {
        let items = todos ?? filteredTodos
        guard let selectedTodoID,
              items.contains(where: { $0.id == selectedTodoID }) else {
            self.selectedTodoID = items.first?.id
            return
        }
    }

    private func moveSelection(by offset: Int) {
        guard !filteredTodos.isEmpty else {
            return
        }
        let current = selectedTodoID.flatMap { id in
            filteredTodos.firstIndex(where: { $0.id == id })
        } ?? 0
        let next = min(max(current + offset, 0), filteredTodos.count - 1)
        selectedTodoID = filteredTodos[next].id
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.command), event.keyCode == 45 {
            selectedTab = .todos
            isCreatingTodo = true
            return true
        }
        if event.keyCode == 53 {
            if isCreatingTodo {
                isCreatingTodo = false
            } else if editingTodo != nil {
                editingTodo = nil
            } else {
                onClose()
            }
            return true
        }
        guard !event.isEditingText else {
            return false
        }
        guard selectedTab == .todos else {
            return false
        }
        switch event.keyCode {
        case 125:
            moveSelection(by: 1)
            return true
        case 126:
            moveSelection(by: -1)
            return true
        case 49:
            if let selectedTodo {
                appState.toggleTodo(selectedTodo)
                return true
            }
            return false
        case 36:
            editingTodo = selectedTodo
            return selectedTodo != nil
        case 51:
            if let selectedTodo {
                deleteTodo(selectedTodo)
                return true
            }
            return false
        default:
            return false
        }
    }

    private func deleteTodo(_ todo: TodoItem) {
        guard appState.deleteTodo(todo) else {
            showFeedback(.persistenceFailed)
            return
        }
        ensureValidSelection()
        showFeedback(.todoDeleted)
    }

    private func feedbackBanner(_ feedback: TodoFeedback) -> some View {
        PanelFeedbackBanner(
            message: feedback.message,
            systemImage: feedback.systemImage,
            tint: feedback.tint,
            actionTitle: feedback == .todoDeleted ? L("撤销", "Undo") : nil,
            action: feedback == .todoDeleted ? {
                if appState.undoLastTodoDeletion() {
                    self.feedback = nil
                    ensureValidSelection()
                } else {
                    showFeedback(.persistenceFailed)
                }
            } : nil,
            dismiss: { self.feedback = nil }
        )
    }

    private func showFeedback(_ value: TodoFeedback) {
        feedback = value
        feedbackDismissTask?.cancel()
        let delay: Duration = .seconds(value == .todoDeleted ? 5 : 4)
        feedbackDismissTask = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if feedback == value {
                feedback = nil
            }
        }
    }
}

private enum TodoPanelTab: Hashable {
    case todos
    case qrCodes

    var title: String {
        switch self {
        case .todos: L("待办", "Todos")
        case .qrCodes: L("二维码", "QR")
        }
    }

    var systemImage: String {
        switch self {
        case .todos: "checklist"
        case .qrCodes: "qrcode"
        }
    }

    var tint: Color {
        switch self {
        case .todos: PanelDesign.accent
        case .qrCodes: PanelDesign.qrTint
        }
    }
}

private extension TodoListFilter {
    var panelTitle: String {
        switch self {
        case .all: L("全部", "All")
        case .today: L("今天", "Today")
        case .incomplete: L("未完成", "Open")
        case .completed: L("已完成", "Done")
        }
    }

    var panelTint: Color {
        switch self {
        case .all: PanelDesign.accent
        case .today: PanelDesign.warning
        case .incomplete: PanelDesign.accentSecondary
        case .completed: PanelDesign.success
        }
    }
}

private struct TodoDraft {
    var title: String
    var detail: String
    var categoryPath: String
    var externalLinkString: String?
    var dueDate: Date?
    var priority: TodoPriority
}

private struct TodoEditorPopover: View {
    var todo: TodoItem?
    var onSave: (TodoDraft) -> Void
    var onCancel: () -> Void

    @ObservedObject private var themeController = PanelThemeController.shared
    @State private var title: String
    @State private var detail: String
    @State private var categoryPath: String
    @State private var externalLinkString: String
    @State private var dueDate: Date?
    @State private var priority: TodoPriority
    @FocusState private var titleFocused: Bool

    init(
        todo: TodoItem?,
        onSave: @escaping (TodoDraft) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.todo = todo
        self.onSave = onSave
        self.onCancel = onCancel
        _title = State(initialValue: todo?.title ?? "")
        _detail = State(initialValue: todo?.detail ?? "")
        _categoryPath = State(initialValue: todo.map { TodoFactory.displayCategoryPath($0.categoryPath) } ?? TodoFactory.displayCategoryPath(TodoFactory.defaultCategoryPath))
        _externalLinkString = State(initialValue: todo?.externalLinkString ?? "")
        _dueDate = State(initialValue: todo?.dueDate)
        _priority = State(initialValue: todo?.priority ?? .normal)
    }

    var body: some View {
        let _ = themeController.revision
        VStack(alignment: .leading, spacing: PanelDesign.spacingM) {
            HStack {
                Label(todo == nil ? L("新建待办", "New Todo") : L("编辑待办", "Edit Todo"), appSymbol: todo == nil ? "plus" : "pencil")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(action: onCancel) {
                    Image(appSymbol: "xmark")
                }
                .buttonStyle(IconOnlyButtonStyle())
                .accessibilityLabel(L("取消", "Cancel"))
            }

            TextField(L("标题", "Title"), text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .onSubmit(save)

            VStack(alignment: .leading, spacing: 4) {
                Text(L("详情", "Details"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PanelDesign.mutedInk)
                TextEditor(text: $detail)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .frame(height: 68)
                    .padding(6)
                    .background(PanelDesign.fieldFill)
                    .clipShape(PanelChromeShape(role: .card))
                    .overlay(
                        PanelChromeBorder(
                            role: .card,
                            color: PanelDesign.hairline,
                            calibrationColor: PanelDesign.accent
                        )
                    )
            }

            TextField(L("分类路径", "Category"), text: $categoryPath)
                .textFieldStyle(.roundedBorder)

            TextField(L("外部链接（可选）", "External Link (Optional)"), text: $externalLinkString)
                .textFieldStyle(.roundedBorder)

            Picker(L("优先级", "Priority"), selection: $priority) {
                ForEach(TodoPriority.allCases) { priority in
                    Text(priority.panelTitle).tag(priority)
                }
            }

            OptionalDueDateControl(dueDate: $dueDate)

            HStack {
                Spacer()
                Button(L("取消", "Cancel"), action: onCancel)
                    .buttonStyle(CapsuleActionButtonStyle())
                Button(action: save) {
                    Label(todo == nil ? L("创建", "Create") : L("保存", "Save"), appSymbol: "checkmark")
                }
                .buttonStyle(CapsuleActionButtonStyle(isProminent: true))
                .disabled(!canSave)
            }
        }
        .padding(16)
        .frame(width: 360)
        .background(PanelDesign.bgElevated)
        .foregroundStyle(PanelDesign.textPrimary)
        .appColorScheme()
        .presentationBackground {
            PanelBackdrop(level: .elevated)
        }
        .onAppear {
            titleFocused = true
        }
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard canSave else {
            return
        }
        onSave(TodoDraft(
            title: title,
            detail: detail,
            categoryPath: categoryPath,
            externalLinkString: externalLinkString,
            dueDate: dueDate,
            priority: priority
        ))
    }
}

private struct TodoRow: View {
    var todo: TodoItem
    var isSelected: Bool
    var toggle: () -> Void
    var openLink: () -> Void
    var edit: () -> Void
    var delete: () -> Void

    @State private var isHovering = false
    /// 直接订阅主题控制器：只靠环境值时，按钮样式等被 SwiftUI 缓存的部分
    /// 切换主题后不会重画，要等悬停之类的内部状态变化才更新。
    @ObservedObject private var themeController = PanelThemeController.shared
    private var themeRevision: UInt { themeController.revision }

    var body: some View {
        let _ = themeRevision
        let dueState = todo.dueState()
        let accent = metadataAccent(for: dueState)
        HStack(spacing: 0) {
            PanelAccentRail(tint: accent, isSelected: isSelected)

            VStack(alignment: .leading, spacing: 0) {
                metadata(dueState: dueState, accent: accent)

                HStack(alignment: .top, spacing: 10) {
                    Button(action: toggle) {
                        Image(appSymbol: todo.isCompleted ? "checkmark.circle.fill" : "circle", pointSize: 18)
                            .foregroundStyle(todo.isCompleted ? PanelDesign.success : PanelDesign.textMuted)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help(todo.isCompleted ? L("标记为未完成", "Mark Incomplete") : L("标记为完成", "Mark Complete"))
                    .accessibilityLabel(todo.isCompleted ? L("标记为未完成", "Mark Incomplete") : L("标记为完成", "Mark Complete"))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(todo.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(todo.isCompleted ? PanelDesign.textMuted : PanelDesign.textPrimary)
                            .strikethrough(todo.isCompleted)
                            .lineLimit(2)

                        if !todo.detail.isEmpty {
                            Text(todo.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(PanelDesign.textMuted)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .overlay(alignment: .bottomTrailing) { rowActions }
        .pasteCardSurface(isAttention: dueState == .overdue && !todo.isCompleted, isSelected: isSelected)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(todo.isCompleted ? L("已完成，\(todo.title)", "Completed, \(todo.title)") : L("未完成，\(todo.title)", "Open, \(todo.title)"))
        .accessibilityHint(isSelected ? L("已选择；空格切换完成状态，回车编辑", "Selected; press Space to toggle completion, Return to edit") : L("单击选择", "Click to select"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: L("编辑待办", "Edit Todo"), edit)
        .accessibilityAction(named: L("删除待办", "Delete Todo"), delete)
    }

    /// 悬停或选中时浮在卡片右下角，平时不占标题宽度；键盘与辅助功能操作不受影响。
    private var rowActions: some View {
        let isVisible = isHovering || isSelected
        return HStack(spacing: 4) {
            Button(action: edit) {
                Image(appSymbol: "pencil", pointSize: 12)
                    .foregroundStyle(PanelDesign.textSecondary)
            }
            .buttonStyle(IconOnlyButtonStyle())
            .help(L("编辑待办", "Edit Todo"))
            .accessibilityLabel(L("编辑待办", "Edit Todo"))

            if todo.externalLinkString != nil {
                Button(action: openLink) {
                    Image(appSymbol: "arrow.up.right", pointSize: 12)
                        .foregroundStyle(PanelDesign.textSecondary)
                }
                .buttonStyle(IconOnlyButtonStyle())
                .help(L("打开链接", "Open Link"))
                .accessibilityLabel(L("打开链接", "Open Link"))
            }

            Button(action: delete) {
                Image(appSymbol: "trash", pointSize: 12)
                    .foregroundStyle(PanelDesign.danger)
            }
            .buttonStyle(IconOnlyButtonStyle())
            .help(L("删除待办", "Delete Todo"))
            .accessibilityLabel(L("删除待办", "Delete Todo"))
        }
        .padding(3)
        .background(PanelDesign.bgElevated)
        .clipShape(PanelChromeShape(role: .control, corner: 9))
        .padding(6)
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
    }

    private var priorityTint: Color {
        todo.priority == .high && !todo.isCompleted ? PanelDesign.danger : PanelDesign.textMuted
    }

    private dynamic func metadata(dueState: TodoDueState, accent: Color) -> ViewPart<some View> { ViewPart {
        HStack(spacing: 8) {
            // 「普通」是默认值，不再给每张卡片都挂一枚标签。
            if todo.priority != .normal {
                Text(todo.priority.panelTitle)
                    .font(.system(size: 10, weight: .bold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(priorityTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(priorityTint.opacity(0.14))
                    .clipShape(Capsule())
            }
            Text(TodoFactory.displayCategoryPath(todo.categoryPath))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PanelDesign.textMuted)
                .lineLimit(1)
            Spacer()
            dueStatus(for: dueState)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
    } }

    @ViewBuilder
    private func dueStatus(for dueState: TodoDueState) -> some View {
        if todo.isCompleted {
            Label(L("已完成", "Done"), appSymbol: "checkmark.circle.fill")
        } else {
            switch dueState {
            case .overdue:
                Label(L("已逾期", "Overdue"), appSymbol: "exclamationmark.triangle.fill")
            case .today:
                Label(L("今天", "Today"), appSymbol: "calendar.badge.clock")
            case .future:
                if let dueDate = todo.dueDate {
                    Label(dueDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLocalization.locale)), appSymbol: "calendar")
                }
            case .none:
                if todo.priority == .high {
                    Label(L("高优先级", "High Priority"), appSymbol: "exclamationmark.circle.fill")
                }
            }
        }
    }

    private func metadataAccent(for dueState: TodoDueState) -> Color {
        if todo.isCompleted {
            return PanelDesign.success
        }
        return switch dueState {
        case .overdue: PanelDesign.danger
        case .today: PanelDesign.warning
        case .future, .none: todo.priority == .high ? PanelDesign.danger : PanelDesign.accent
        }
    }
}

private enum TodoFeedback: Equatable {
    case todoCreated
    case todoUpdated
    case todoDeleted
    case persistenceFailed

    var message: String {
        switch self {
        case .todoCreated: L("待办已创建", "Todo created")
        case .todoUpdated: L("待办已更新", "Todo updated")
        case .todoDeleted: L("待办已删除", "Todo deleted")
        case .persistenceFailed: L("数据库保存失败，操作已回滚", "Failed to save database; changes reverted")
        }
    }

    var systemImage: String {
        switch self {
        case .todoCreated, .todoUpdated: "checkmark.circle.fill"
        case .todoDeleted: "trash.fill"
        case .persistenceFailed: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .todoDeleted, .persistenceFailed: PanelDesign.danger
        case .todoCreated, .todoUpdated: PanelDesign.success
        }
    }
}
