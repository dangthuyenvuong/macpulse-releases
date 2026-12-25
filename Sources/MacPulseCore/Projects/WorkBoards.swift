import Foundation

// Fields added after the first version are optional, so older files still load.

public struct WorkCard: Identifiable, Codable, Sendable, Equatable {
    public enum Priority: String, Codable, Sendable, CaseIterable {
        case low, normal, high, urgent
    }

    public struct ChecklistItem: Identifiable, Codable, Sendable, Equatable {
        public let id: UUID
        public var text: String
        public var done = false

        public init(_ text: String = "") {
            id = UUID()
            self.text = text
        }
    }

    /// A comment, or one line of history.
    public struct Entry: Identifiable, Codable, Sendable, Equatable {
        public let id: UUID
        public var date: Date
        public var text: String

        public init(_ text: String, date: Date = Date()) {
            id = UUID()
            self.date = date
            self.text = text
        }
    }

    public enum DeadlineStatus: Sendable { case overdue, today, soon }

    public let id: UUID
    public var columnID: UUID
    public var title = ""
    public var notes = ""
    public var assignee = ""
    public var priority = Priority.normal
    public var start: Date?
    public var due: Date?
    public var progress: Int?
    public var checklist: [ChecklistItem]?
    public var pinned: Bool?
    public var archived: Date?
    public var created: Date?
    public var comments: [Entry]?
    public var history: [Entry]?
    public var timerStarted: Date?
    public var trackedSeconds: Int?

    public init(columnID: UUID) {
        id = UUID()
        self.columnID = columnID
        created = Date()
    }

    /// The sub-tasks and the to-dos written in the description, together.
    public var todos: (done: Int, total: Int) {
        let written = MarkdownOutline.lines(of: notes).compactMap { line in
            if case .todo(let done) = line.kind { done } else { nil }
        }
        let list = checklist ?? []
        return (list.filter(\.done).count + written.filter { $0 }.count, list.count + written.count)
    }

    /// The to-dos decide when there are any.
    public var percent: Int {
        let todos = todos
        if todos.total > 0 { return todos.done * 100 / todos.total }
        return min(100, max(0, progress ?? 0))
    }

    /// Finishing or reopening a card does the same to all of its to-dos.
    public mutating func setCompleted(_ done: Bool) {
        progress = done ? 100 : 0
        checklist = checklist?.map { item in
            var item = item
            item.done = done
            return item
        }
        let text = NSMutableString(string: notes)
        for line in MarkdownOutline.lines(of: notes) {
            // The mark inside `- [ ] `; one character either way, so ranges hold.
            if case .todo = line.kind {
                text.replaceCharacters(in: NSRange(location: line.marker.location + 3, length: 1), with: done ? "x" : " ")
            }
        }
        notes = text as String
    }

    /// Nothing typed in it yet, so closing its dialog discards it.
    public var isBlank: Bool {
        [title, notes].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && (checklist ?? []).allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The same content as a new card, for templates and duplicates.
    public func copy(to column: UUID) -> WorkCard {
        var card = WorkCard(columnID: column)
        card.title = title
        card.notes = notes
        card.assignee = assignee
        card.priority = priority
        card.checklist = checklist?.map { ChecklistItem($0.text) }
        return card
    }

    /// Only finished-or-not and the next three days are worth a warning.
    public func deadlineStatus(today: Date = Date(), calendar: Calendar = .current) -> DeadlineStatus? {
        guard let due else { return nil }
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: due)
        ).day ?? 0
        if days < 0 { return .overdue }
        if days == 0 { return .today }
        return days <= 3 ? .soon : nil
    }

    public var schedule: ClosedRange<Date>? {
        guard let a = start ?? due, let b = due ?? start else { return nil }
        return min(a, b)...max(a, b)
    }

    public var isTiming: Bool { timerStarted != nil }

    public func seconds(at now: Date = Date()) -> Int {
        (trackedSeconds ?? 0) + (timerStarted.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0)
    }

    public mutating func toggleTimer(at now: Date = Date()) {
        if isTiming {
            trackedSeconds = seconds(at: now)
            timerStarted = nil
        } else {
            timerStarted = now
        }
    }

    /// An open editor taking in a change made elsewhere: a field follows unless it
    /// has an edit of its own that is not saved yet.
    public func merging(old: WorkCard, new: WorkCard) -> WorkCard {
        var card = self
        func take<V: Equatable>(_ path: WritableKeyPath<WorkCard, V>) {
            if card[keyPath: path] == old[keyPath: path] { card[keyPath: path] = new[keyPath: path] }
        }
        take(\.columnID); take(\.title); take(\.notes); take(\.assignee); take(\.priority)
        take(\.start); take(\.due); take(\.progress); take(\.checklist); take(\.pinned)
        take(\.archived); take(\.comments); take(\.timerStarted); take(\.trackedSeconds)
        card.history = new.history
        return card
    }

    public mutating func log(_ text: String) {
        history = Array(((history ?? []) + [Entry(text)]).suffix(100))
    }
}

public struct WorkBoard: Identifiable, Codable, Equatable, Sendable {
    public struct Column: Identifiable, Codable, Equatable, Sendable {
        public enum Color: String, Codable, Sendable, CaseIterable {
            case green, yellow, orange, red, purple, blue, teal, lime, fuchsia, gray
        }

        public enum Archive: String, Codable, Sendable, CaseIterable {
            case daily, weekStart, weekEnd
        }

        public let id: UUID
        public var name: String
        public var collapsed: Bool?
        public var color: Color?
        public var requireSubtasksDone: Bool?
        public var allowTimeTracking: Bool?
        public var oneTaskPerAssignee: Bool?
        public var hideDeadline: Bool?
        public var autoSortByDeadline: Bool?
        public var autoCompleteOnMove: Bool?
        public var autoArchive: Archive?
        public var archivedThrough: Date?

        public init(_ name: String) {
            id = UUID()
            self.name = name
        }
    }

    public enum MoveBlock: Equatable, Sendable {
        case unfinishedChecklist
        case assigneeBusy(String)
    }

    public let id: UUID
    public var name: String
    public var columns = [Column("Cần làm"), Column("Đang làm"), Column("Hoàn thành")]
    public var cards: [WorkCard] = []
    public var templates: [WorkCard]?

    public init(_ name: String) {
        self.init(id: UUID(), name: name)
    }

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    /// The cards shown in a column, in order: pinned first, then by deadline if it asks.
    public func ordered(_ list: [WorkCard], in column: Column) -> [WorkCard] {
        var result = list.filter { $0.columnID == column.id && $0.archived == nil }
        if column.autoSortByDeadline == true {
            result.sort { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        }
        return result.filter { $0.pinned == true } + result.filter { $0.pinned != true }
    }

    /// Why a card may not enter a column; nil when it may, or is already there.
    public func moveBlock(_ card: WorkCard, to columnID: UUID) -> MoveBlock? {
        guard let column = columns.first(where: { $0.id == columnID }),
              cards.first(where: { $0.id == card.id })?.columnID != columnID else { return nil }
        if column.requireSubtasksDone == true, column.autoCompleteOnMove != true,
           card.todos.done < card.todos.total {
            return .unfinishedChecklist
        }
        let owner = card.assignee.trimmingCharacters(in: .whitespaces)
        if column.oneTaskPerAssignee == true, !owner.isEmpty,
           cards.contains(where: {
               $0.id != card.id && $0.columnID == columnID && $0.archived == nil
                   && $0.assignee.trimmingCharacters(in: .whitespaces)
                       .localizedCaseInsensitiveCompare(owner) == .orderedSame
           }) {
            return .assigneeBusy(owner)
        }
        return nil
    }

    /// What happens to a card that has just entered a column.
    private func entered(_ card: inout WorkCard, column: Column) {
        card.log("Chuyển sang “\(column.name)”")
        if column.autoCompleteOnMove == true {
            card.setCompleted(true)
        }
    }

    /// Moves a card to a column, before another card or else to the end.
    @discardableResult
    public mutating func move(_ id: UUID, to columnID: UUID, before target: UUID? = nil) -> MoveBlock? {
        guard let column = columns.first(where: { $0.id == columnID }),
              let index = cards.firstIndex(where: { $0.id == id }), target != id else { return nil }
        var card = cards[index]
        if let block = moveBlock(card, to: columnID) { return block }
        if card.columnID != columnID {
            card.columnID = columnID
            entered(&card, column: column)
        }
        cards.remove(at: index)
        cards.insert(card, at: target.flatMap { t in cards.firstIndex { $0.id == t } } ?? cards.endIndex)
        return nil
    }

    /// Adds or replaces a card. A column change that is not allowed is undone and reported.
    @discardableResult
    public mutating func upsert(_ edited: WorkCard) -> MoveBlock? {
        var card = edited
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else {
            card.log("Tạo công việc")
            cards.append(card)
            return nil
        }
        let old = cards[index]
        var block: MoveBlock?
        if card.columnID != old.columnID {
            block = moveBlock(card, to: card.columnID)
            if block != nil {
                card.columnID = old.columnID
            } else if let column = columns.first(where: { $0.id == card.columnID }) {
                entered(&card, column: column)
            }
        }
        if card.title != old.title, !old.title.isEmpty { card.log("Đổi tên thành “\(card.title)”") }
        if card.start != old.start || card.due != old.due { card.log("Đổi thời gian") }
        if card.assignee != old.assignee { card.log("Đổi người phụ trách") }
        if (card.percent == 100) != (old.percent == 100) {
            card.log(card.percent == 100 ? "Đánh dấu hoàn thành" : "Mở lại công việc")
        }
        cards[index] = card
        return block
    }

    public mutating func archiveCards(in column: UUID, at now: Date = Date()) {
        for i in cards.indices where cards[i].columnID == column && cards[i].archived == nil {
            cards[i].archived = now
            cards[i].log("Lưu trữ")
        }
    }

    /// Archives the columns whose day has come since the last time. Returns whether anything changed.
    @discardableResult
    public mutating func runAutoArchive(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        var changed = false
        for i in columns.indices {
            guard let frequency = columns[i].autoArchive else { continue }
            var boundary = calendar.startOfDay(for: now)
            if frequency != .daily {
                let weekday = frequency == .weekStart ? 2 : 1
                while calendar.component(.weekday, from: boundary) != weekday,
                      let earlier = calendar.date(byAdding: .day, value: -1, to: boundary) {
                    boundary = earlier
                }
            }
            // Switching it on must not archive at once.
            guard let done = columns[i].archivedThrough else {
                columns[i].archivedThrough = now
                changed = true
                continue
            }
            guard done < boundary else { continue }
            archiveCards(in: columns[i].id, at: now)
            columns[i].archivedThrough = now
            changed = true
        }
        return changed
    }

    /// Removes a column and its cards. A board keeps at least one column.
    public mutating func removeColumn(_ id: UUID) {
        guard columns.count > 1 else { return }
        columns.removeAll { $0.id == id }
        cards.removeAll { $0.columnID == id }
    }

    public mutating func shiftColumn(_ id: UUID, by offset: Int) {
        guard let index = columns.firstIndex(where: { $0.id == id }),
              columns.indices.contains(index + offset) else { return }
        columns.swapAt(index, index + offset)
    }

    /// Drops a column where another one is.
    public mutating func moveColumn(_ id: UUID, onto target: UUID) {
        guard let from = columns.firstIndex(where: { $0.id == id }),
              let to = columns.firstIndex(where: { $0.id == target }), from != to else { return }
        let column = columns.remove(at: from)
        columns.insert(column, at: to)
    }
}

public struct WorkBoards: Codable, Equatable, Sendable {
    public var boards: [WorkBoard]
    public var selectedID: UUID?

    public init() {
        let first = WorkBoard("Công việc")
        boards = [first]
        selectedID = first.id
    }

    init(boards: [WorkBoard], selectedID: UUID?) {
        self.boards = boards
        self.selectedID = boards.contains { $0.id == selectedID } ? selectedID : boards.first?.id
    }

    public var selected: WorkBoard? {
        boards.first { $0.id == selectedID } ?? boards.first
    }

    public mutating func add(_ name: String) {
        let board = WorkBoard(name)
        boards.append(board)
        selectedID = board.id
    }

    public mutating func remove(_ id: UUID) {
        boards.removeAll { $0.id == id }
        if selectedID == id { selectedID = boards.first?.id }
    }
}

