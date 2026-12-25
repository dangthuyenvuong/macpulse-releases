import AppKit
import MacPulseCore
import SwiftUI

/// The task dialog: properties, checklist and description on the left, comments
/// and history on the right. Changes are saved as they are made; a new card
/// left empty is never stored.
struct WorkCardEditor: View {
    let board: WorkBoard
    let change: ((inout WorkBoard) -> Void) -> Bool
    let close: () -> Void

    private enum Tab: String, CaseIterable { case comments = "Bình luận", history = "Lịch sử thay đổi" }

    @State private var card: WorkCard
    @State private var discarded = false
    @State private var expanded = false
    @AppStorage("projects.taskActivityPanel") private var showsActivity = true
    @State private var tab = Tab.comments
    @State private var comment = ""
    @State private var showingDates = false
    @State private var showingProgress = false
    @State private var deleting = false
    @State private var blocked: WorkBoard.MoveBlock?
    @State private var saveFailed = false
    @FocusState private var titleFocused: Bool
    @FocusState private var focusedItem: UUID?
    /// Kept from the first showing: later the key window is the dialog itself,
    /// and sizing from it made the dialog shrink with every change.
    @State private var windowSize: CGSize
    /// Optional fields added with "Thêm field" but not filled in yet.
    @State private var added: Set<Field> = []
    @State private var choosingAssignee = false
    @State private var choosingStatus = false
    @State private var choosingField = false

    private enum Field: String, CaseIterable {
        case priority = "Ưu tiên", checklist = "Việc con", time = "Thời gian làm"

        var icon: String {
            switch self {
            case .priority: "flag"
            case .checklist: "checklist"
            case .time: "timer"
            }
        }
    }

    init(card: WorkCard, board: WorkBoard,
         change: @escaping ((inout WorkBoard) -> Void) -> Bool, close: @escaping () -> Void) {
        _card = State(initialValue: card)
        self.board = board
        self.change = change
        self.close = close
        let parent = NSApp.mainWindow?.contentView?.bounds.size
        _windowSize = State(initialValue: parent ?? CGSize(width: 1280, height: 820))
    }

    private var stored: WorkCard? { board.cards.first { $0.id == card.id } }
    private var column: WorkBoard.Column? { board.columns.first { $0.id == card.columnID } }
    private var hasChecklist: Bool { !(card.checklist ?? []).isEmpty }

    private var size: CGSize {
        let limit = CGSize(width: max(600, windowSize.width - 48), height: max(420, windowSize.height - 64))
        let wanted = expanded
            ? CGSize(width: 1720, height: 1080)
            : CGSize(width: showsActivity ? 1120 : 900, height: 760)
        return CGSize(width: min(wanted.width, limit.width), height: min(wanted.height, limit.height))
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if card.archived != nil { archivedBanner }
                        properties
                        Divider().padding(.top, 24).padding(.bottom, 12)
                        if shows(.checklist) { checklist.padding(.bottom, 8) }
                        description
                    }
                    .padding(.bottom, 20)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            if showsActivity {
                Rectangle().fill(Theme.divider).frame(width: 1).padding(.vertical, 24)
                activity
                    .frame(width: 294)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 24)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(Theme.sidebarBackground)
        // Esc and a click outside close it; there is no close button.
        .background {
            Button("Đóng", action: close).keyboardShortcut(.cancelAction).hidden()
            OutsideClick(action: close)
        }
        .tooltipHost()
        // Only a new card starts in the title; macOS would otherwise select it.
        .onAppear {
            let isNew = stored == nil
            DispatchQueue.main.async {
                if isNew { titleFocused = true }
                else { NSApp.windows.compactMap(\.attachedSheet).first?.makeFirstResponder(nil) }
            }
        }
        // Saved a moment after the last change, and when the dialog goes.
        .task(id: card) {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { save() }
        }
        .onChange(of: card.columnID) { save() }
        .onDisappear { save() }
        .alert("Xóa công việc này?", isPresented: $deleting) {
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) {
                let id = card.id
                if change({ $0.cards.removeAll { $0.id == id } }) { finish() }
            }
        }
        .alert(
            "Không chuyển được công việc",
            isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } }),
            presenting: blocked
        ) { _ in
            Button("Đã hiểu", role: .cancel) {}
        } message: { Text($0.message) }
    }

    private func save() {
        guard !discarded else { return }
        var next = card
        next.title = next.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let old = stored {
            // The history is the board's, not the dialog's.
            next.history = old.history
            // A title is never cleared by accident.
            if next.title.isEmpty { next.title = old.title }
            guard next != old else { return }
        } else if next.isBlank {
            return
        }
        var block: WorkBoard.MoveBlock?
        var result: WorkCard?
        let moved = stored.map { $0.columnID != next.columnID } ?? false
        saveFailed = !change {
            block = $0.upsert(next)
            result = $0.cards.first { $0.id == next.id }
        }
        guard !saveFailed, let result else { return }
        card.history = result.history
        // A column can change the card: one that was refused, or one that completes it.
        if let block {
            blocked = block
            card.columnID = result.columnID
        } else if moved {
            card.progress = result.progress
            card.checklist = result.checklist
        }
    }

    /// Closes without saving again, for a card that has just been removed.
    private func finish() {
        discarded = true
        close()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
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

            TextField("Tên công việc", text: $card.title)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .bold))
                .focused($titleFocused)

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

            IconButton(
                title: expanded ? "Thu nhỏ" : "Mở rộng",
                icon: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                side: 28
            ) { expanded.toggle() }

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
            IconButton(
                title: showsActivity ? "Ẩn hoạt động" : "Hiện hoạt động",
                icon: "sidebar.right", side: 28, isActive: showsActivity
            ) { showsActivity.toggle() }
        }
        .padding(.bottom, 12)
    }

    private var progressPicker: some View {
        VStack(spacing: 2) {
            if hasChecklist {
                Text("Tiến độ tính theo việc con.").font(.system(size: 12)).padding(8)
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

    private func shows(_ field: Field) -> Bool {
        if added.contains(field) { return true }
        switch field {
        case .priority: return card.priority != .normal
        case .checklist: return hasChecklist
        case .time: return column?.allowTimeTracking == true || card.seconds() > 0
        }
    }

    private var properties: some View {
        let hidden = Field.allCases.filter { !shows($0) }
        return VStack(alignment: .leading, spacing: 2) {
            row("Người tạo", "person") {
                WorkAvatar(name: NSFullUserName(), side: 30)
                Text(NSFullUserName())
            }
            row("Thời gian", "calendar") {
                Button { showingDates = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                        Text(dateText)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(card.schedule == nil ? Theme.secondaryText : Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Theme.cardBackgroundStrong, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showingDates, arrowEdge: .bottom) { datePopover }
                if let days = duration, days > 1 {
                    Text("\(days) ngày").foregroundStyle(Theme.secondaryText)
                }
                if card.percent < 100, let color = card.deadlineColor {
                    Text(card.deadlineStatus() == .overdue ? "Quá hạn" : card.deadlineStatus() == .today ? "Hôm nay" : "Sắp đến hạn")
                        .foregroundStyle(color)
                }
            }
            row("Người phụ trách", "person.2") {
                Button { choosingAssignee = true } label: {
                    HStack(spacing: 8) {
                        if card.assignee.isEmpty {
                            Image(systemName: "eye.slash")
                            Text("Chưa gán")
                        } else {
                            WorkAvatar(name: card.assignee, side: 24)
                            Text(card.assignee).foregroundStyle(Color.white)
                        }
                    }
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $choosingAssignee, arrowEdge: .bottom) { assigneePicker }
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
            if shows(.priority) {
                row(Field.priority.rawValue, Field.priority.icon) {
                    Picker("Ưu tiên", selection: $card.priority) {
                        ForEach(WorkCard.Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            if shows(.time) {
                row(Field.time.rawValue, Field.time.icon) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let total = card.seconds(at: context.date)
                        Text(String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60))
                            .monospacedDigit()
                    }
                    Button(card.isTiming ? "Dừng" : "Bắt đầu") { card.toggleTimer() }
                }
            }
            // Time is only tracked in the columns that allow it.
            if hidden.contains(where: { $0 != .time }) {
                Button { choosingField = true } label: {
                    Label("Thêm field", systemImage: "plus")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $choosingField, arrowEdge: .bottom) {
                    VStack(spacing: 2) {
                        ForEach(hidden.filter { $0 != .time }, id: \.self) { field in
                            WorkMenuRow(title: field.rawValue, icon: field.icon) {
                                choosingField = false
                                added.insert(field)
                                if field == .checklist { addItem(after: nil) }
                            }
                        }
                    }
                    .padding(6)
                    .frame(width: 180)
                }
            }
        }
        .font(.system(size: 13))
    }

    private var assigneePicker: some View {
        let people = Set([NSFullUserName()] + board.cards.map(\.assignee).filter { !$0.isEmpty }).sorted()
        return VStack(alignment: .leading, spacing: 4) {
            TextField("Tên người phụ trách", text: $card.assignee)
                .textFieldStyle(.roundedBorder)
                .onSubmit { choosingAssignee = false }
            WorkMenuRow(title: "Chưa gán", icon: "eye.slash") {
                card.assignee = ""
                choosingAssignee = false
            }
            ForEach(people, id: \.self) { name in
                WorkMenuRow(title: name, icon: "person") {
                    card.assignee = name
                    choosingAssignee = false
                }
            }
        }
        .padding(8)
        .frame(width: 240)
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

    private var dateText: String {
        guard let range = card.schedule else { return "Chọn khoảng ngày" }
        let style = Date.FormatStyle.vietnamese.day(.twoDigits).month(.twoDigits).year()
        let first = range.lowerBound.formatted(style), last = range.upperBound.formatted(style)
        return first == last ? first : "\(first) → \(last)"
    }

    private var duration: Int? {
        guard let range = card.schedule else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: range.lowerBound), to: calendar.startOfDay(for: range.upperBound)
        ).day.map { $0 + 1 }
    }

    private var datePopover: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let start = Binding(get: { card.start ?? card.due ?? today }, set: { value in
            card.start = Calendar.current.startOfDay(for: value)
            if (card.due ?? value) < value { card.due = card.start }
            if card.due == nil { card.due = card.start }
        })
        let due = Binding(get: { card.due ?? card.start ?? today }, set: { value in
            card.due = Calendar.current.startOfDay(for: value)
            if let first = card.start, first > value { card.start = card.due }
        })
        return VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    Text("Bắt đầu").font(.caption)
                    DatePicker("Bắt đầu", selection: start, displayedComponents: .date)
                }
                VStack(alignment: .leading) {
                    Text("Hạn chót").font(.caption)
                    DatePicker("Hạn chót", selection: due, displayedComponents: .date)
                }
            }
            .datePickerStyle(.graphical)
            .labelsHidden()
            HStack {
                Button("Xóa ngày") {
                    card.start = nil
                    card.due = nil
                    showingDates = false
                }
                .disabled(card.schedule == nil)
                Spacer()
                Button("Hôm nay") { due.wrappedValue = today }
                Button("Xong") { showingDates = false }
            }
        }
        .padding(14)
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
                    .strikethrough(item.done)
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

    private var description: some View {
        ZStack(alignment: .topLeading) {
            MarkdownEditorView(text: card.notes, inset: NSSize(width: 0, height: 6)) { card.notes = $0 }
                // It scrolls by itself, so it takes a set share of the dialog.
                .frame(height: max(240, size.height - 380))
            if card.notes.isEmpty {
                Text("Mô tả công việc này…")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Comments and history

    private var activity: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: tab == item ? .semibold : .regular))
                            .foregroundStyle(tab == item ? Color.white : Theme.secondaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(tab == item ? BoardStyle.accent : .clear).frame(height: 2)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            Divider()
            if saveFailed {
                Text("Chưa lưu được").font(.caption).foregroundStyle(Theme.yellow).padding(.top, 6)
            }
            let entries = tab == .comments ? card.comments ?? [] : (stored?.history ?? []).reversed()
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: tab == .comments ? "bubble" : "clock").font(.system(size: 24))
                    Text(tab == .comments ? "Chưa có bình luận nào" : "Chưa có thay đổi nào")
                        .font(.system(size: 13, weight: .semibold))
                    Text(tab == .comments ? "Hãy là người đầu tiên để lại bình luận." : "Các thay đổi sẽ hiện ở đây.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 52)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(entries) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(markdown(entry.text)).font(.system(size: 12)).textSelection(.enabled)
                                Text(entry.date.formatted(.vietnamese.day().month().hour().minute()))
                                    .font(.system(size: 10)).foregroundStyle(Theme.tertiaryText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contextMenu {
                                if tab == .comments {
                                    Button("Xóa bình luận", role: .destructive) {
                                        card.comments?.removeAll { $0.id == entry.id }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
                .defaultScrollAnchor(tab == .comments ? .bottom : .top)
            }
            if tab == .comments {
                Divider().padding(.bottom, 12)
                WorkCommentBox(text: $comment) {
                    let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    card.comments = (card.comments ?? []) + [.init(text)]
                    comment = ""
                }
            }
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
