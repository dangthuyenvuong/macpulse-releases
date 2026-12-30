import AppKit
import MacPulseCore
import SwiftUI

/// The task dialog: status, priority, checklist and description. Changes are saved as they are made; a new card
/// left empty is never stored.
struct WorkCardEditor: View {
    let board: WorkBoard
    let model: ProjectsViewModel
    let projectID: UUID
    /// Where pictures in the description are kept; nil when there is nowhere.
    let blocks: MarkdownBlockSupport?
    let change: ((inout WorkBoard) -> Void) -> Bool
    let close: () -> Void

    @State private var card: WorkCard
    @State private var discarded = false
    @State private var openedNew: Bool
    @State private var showingProgress = false
    @State private var deleting = false
    @State private var saveFailed = false
    @FocusState private var titleFocused: Bool
    @FocusState private var focusedItem: UUID?
    @State private var choosingStatus = false

    init(card: WorkCard, board: WorkBoard, model: ProjectsViewModel, projectID: UUID, blocks: MarkdownBlockSupport?,
         change: @escaping ((inout WorkBoard) -> Void) -> Bool, close: @escaping () -> Void) {
        _card = State(initialValue: card)
        _openedNew = State(initialValue: !board.cards.contains { $0.id == card.id })
        self.board = board
        self.model = model
        self.projectID = projectID
        self.blocks = blocks
        self.change = change
        self.close = close
    }

    private var stored: WorkCard? { board.cards.first { $0.id == card.id } }
    private var column: WorkBoard.Column? { board.columns.first { $0.id == card.columnID } }
    private var hasChecklist: Bool { !(card.checklist ?? []).isEmpty }

    var body: some View {
        GeometryReader { proxy in
            content(height: proxy.size.height)
        }
        .frame(minWidth: 560, minHeight: 420)
    }

    private func content(height: CGFloat) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header.padding(.horizontal, 28)
                if saveFailed {
                    Text("Chưa lưu được").font(.caption).foregroundStyle(Theme.yellow)
                }
                // One scrollbar, at the window's edge, for everything below the title.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if card.archived != nil { archivedBanner }
                        properties
                        // A task that is not stored yet has no file to hand over.
                        if stored != nil {
                            TaskChatSection(
                                model: model, project: projectID, task: card.id, archived: card.archived != nil,
                                commit: column?.awaitsReview == true && card.archived == nil ? {
                                    save()
                                    if !saveFailed { model.commitTask(card, project: projectID) }
                                } : nil
                            ) { app, inWorktree, background in
                                save()
                                guard !saveFailed else { return }
                                if let background {
                                    model.runInBackground(
                                        card, board: board.id, project: projectID,
                                        options: background, inWorktree: inWorktree
                                    )
                                } else {
                                    model.assign(card, board: board.id, project: projectID, to: app, inWorktree: inWorktree)
                                }
                            }
                            .padding(.top, 16)
                        }
                        Divider().padding(.top, 24).padding(.bottom, 12)
                        if hasChecklist { checklist.padding(.bottom, 8) }
                        description(height: max(240, height - 380))
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 20)
                }
            }
            .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.sidebarBackground)
        .tooltipHost()
        // Only a new card starts in the title; macOS would otherwise select it.
        .onAppear {
            let isNew = stored == nil
            DispatchQueue.main.async {
                if isNew { titleFocused = true }
                else { WorkCardWindow.current?.makeFirstResponder(nil) }
            }
        }
        // Saved a moment after the last change, and when the dialog goes.
        .task(id: card) {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { save() }
        }
        .onChange(of: card.columnID) { save() }
        .onDisappear { closing() }
        // Closing the window or quitting must not lose the last words typed.
        .onReceive(NotificationCenter.default.publisher(for: .workCardWillClose)) { _ in closing() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in closing() }
        // The board stays usable beside this window, and git may change it too.
        .onChange(of: stored) { old, new in
            guard let old else { return }
            if let new { card = card.merging(old: old, new: new) } else { finish() }
        }
        .alert("Xóa công việc này?", isPresented: $deleting) {
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) {
                let id = card.id
                if change({ $0.cards.removeAll { $0.id == id } }) { finish() }
            }
        }
    }

    private func save() {
        guard !discarded else { return }
        var next = card
        // The field wraps, but a title is one line.
        next.title = next.title.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let old = stored {
            // The history is the board's, not the dialog's.
            next.history = old.history
            // A title is never cleared by accident; taking off the last feature
            // of a task it named does mean to.
            let unnamed = old.features != nil && next.features == nil
            if next.title.isEmpty, !unnamed { next.title = old.title }
            guard next != old else { return }
        } else if next.isBlank {
            return
        }
        var result: WorkCard?
        let moved = stored.map { $0.columnID != next.columnID } ?? false
        saveFailed = !change {
            $0.upsert(next)
            result = $0.cards.first { $0.id == next.id }
        }
        guard !saveFailed, let result else { return }
        card.history = result.history
        // The column a card enters may complete it.
        if moved {
            card.progress = result.progress
            card.checklist = result.checklist
        }
    }

    /// Pictures are only cleared out once undo can no longer bring them back. One
    /// whose line is on the clipboard may still be pasted into another task.
    private func closing() {
        save()
        guard !saveFailed else { return }
        // A new task saved for a feature that was then taken off holds nothing.
        if openedNew, card.isBlank, card.features == nil, stored?.isBlank == true {
            let id = card.id
            if change({ $0.cards.removeAll { $0.id == id } }) { discarded = true }
        }
        blocks?.discardUnused(NSPasteboard.general.string(forType: .string) ?? "")
    }

    /// Closes without saving again, for a card that has just been removed.
    private func finish() {
        discarded = true
        close()
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                card.setCompleted(card.percent != 100)
            } label: {
                Image(systemName: card.percent == 100 ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(card.percent == 100 ? Theme.green : Theme.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tooltip(card.percent == 100 ? "Mở lại công việc" : "Đánh dấu hoàn thành")
            .accessibilityLabel(card.percent == 100 ? "Mở lại công việc" : "Đánh dấu hoàn thành")

            TextField("Tên công việc", text: $card.title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .bold))
                .focused($titleFocused)
                .onSubmit { titleFocused = false }

            Button { showingProgress = true } label: {
                HStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.15), lineWidth: 2.5)
                        Circle().trim(from: 0, to: Double(card.percent) / 100)
                            .stroke(Theme.green, lineWidth: 2.5)
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 16, height: 16)
                    Text("\(card.percent)%").font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingProgress, arrowEdge: .bottom) { progressPicker }

            if stored != nil {
                BoardMenu(title: "Thao tác khác") {
                    Button(card.pinned == true ? "Bỏ ghim" : "Ghim") { card.pinned = card.pinned != true }
                    Button("Nhân bản") {
                        save()
                        var copy = card.copy(to: card.columnID)
                        copy.title += " (bản sao)"
                        if change({ $0.upsert(copy) }) { close() }
                    }
                    Button(card.archived == nil ? "Lưu trữ" : "Khôi phục") {
                        card.archived = card.archived == nil ? Date() : nil
                        save()
                        close()
                    }
                    Divider()
                    Button("Xóa…", role: .destructive) { deleting = true }
                }
            }
        }
        .padding(.bottom, 12)
    }

    private var progressPicker: some View {
        VStack(spacing: 2) {
            if card.todos.total > 0 {
                Text("Tiến độ tính theo checklist.").font(.system(size: 12)).padding(8)
            } else {
                ForEach(Array(stride(from: 0, through: 100, by: 10)), id: \.self) { step in
                    WorkMenuRow(title: "\(step)%", icon: step == card.percent ? "checkmark" : "circle.dotted") {
                        card.progress = step
                        showingProgress = false
                    }
                }
            }
        }
        .padding(6)
        .frame(width: 180)
    }

    private var archivedBanner: some View {
        HStack {
            Text("Công việc đã lưu trữ").foregroundStyle(Theme.secondaryText)
            Spacer()
            Button("Khôi phục") { card.archived = nil }
        }
        .font(.system(size: 12))
        .padding(10)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Properties

    private var properties: some View {
        VStack(alignment: .leading, spacing: 2) {
            row("Người tạo", "person") {
                WorkAvatar(name: NSFullUserName(), side: 30)
                Text(NSFullUserName())
            }
            row("Trạng thái", "circle.circle") {
                let tint = column?.color.flatMap { $0 == .gray ? nil : $0.swatch }
                    ?? WorkBoard.Column.Color.blue.swatch
                Button { choosingStatus = true } label: {
                    Text(column?.name ?? "")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(tint.opacity(0.18), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $choosingStatus, arrowEdge: .bottom) {
                    VStack(spacing: 2) {
                        ForEach(board.columns) { item in
                            WorkMenuRow(title: item.name, icon: item.id == card.columnID ? "checkmark" : "circle") {
                                choosingStatus = false
                                card.columnID = item.id
                            }
                        }
                    }
                    .padding(6)
                    .frame(width: 200)
                }
            }
            row("Ưu tiên", "flag") {
                Picker("Ưu tiên", selection: $card.priority) {
                    ForEach(WorkCard.Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            FeatureRow(model: model, projectID: projectID, features: Binding(
                get: { card.features },
                set: { features in
                    // A field being edited would not show the new title.
                    titleFocused = false
                    card.setFeatures(features ?? [])
                }
            )) { content in
                row("Tính năng", "sparkles") { content }
            }
        }
        .font(.system(size: 13))
    }

    private func row(_ title: String, _ icon: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16)
                Text(title)
            }
            .foregroundStyle(Theme.secondaryText)
            .frame(width: 208, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .frame(minHeight: 36)
    }

    // MARK: - Checklist and description

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(card.checklist ?? []) { item in
                HStack(spacing: 8) {
                    Toggle(item.text, isOn: Binding(
                        get: { item.done },
                        set: { done in editItem(item.id) { $0.done = done } }
                    ))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    TextField("Việc con", text: Binding(
                        get: { item.text },
                        set: { text in editItem(item.id) { $0.text = text } }
                    ))
                    .textFieldStyle(.plain)
                    .focused($focusedItem, equals: item.id)
                    .onSubmit { addItem(after: item.id) }
                    BoardMenu(title: "Tùy chọn việc con") {
                        Button("Chuyển thành công việc") {
                            var task = WorkCard(columnID: board.columns.first?.id ?? card.columnID)
                            task.title = item.text
                            if change({ $0.upsert(task) }) { removeItem(item.id) }
                        }
                        .disabled(item.text.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Xóa", role: .destructive) { removeItem(item.id) }
                    }
                }
                .font(.system(size: 13))
                .frame(minHeight: 26)
            }
            Button { addItem(after: nil) } label: {
                Label("Thêm việc con", systemImage: "plus")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func editItem(_ id: UUID, _ body: (inout WorkCard.ChecklistItem) -> Void) {
        if let i = card.checklist?.firstIndex(where: { $0.id == id }) { body(&card.checklist![i]) }
    }

    private func addItem(after id: UUID?) {
        var list = card.checklist ?? []
        let item = WorkCard.ChecklistItem()
        list.insert(item, at: list.firstIndex { $0.id == id }.map { $0 + 1 } ?? list.endIndex)
        card.checklist = list
        focusedItem = item.id
    }

    private func removeItem(_ id: UUID) {
        card.checklist?.removeAll { $0.id == id }
    }

    private func description(height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            MarkdownEditorView(
                text: card.notes, inset: NSSize(width: 3, height: 6), blocks: blocks, minHeight: height
            ) { card.notes = $0 }
            // The words still line up with the rest of the dialog.
            .padding(.horizontal, -3)
            if card.notes.isEmpty {
                Text("Mô tả công việc này… Gõ / để chèn khối, [] để tạo việc cần làm")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.top, 6)
                    // Beside the caret, not over it.
                    .padding(.leading, 3)
                    .allowsHitTesting(false)
            }
        }
    }
}
