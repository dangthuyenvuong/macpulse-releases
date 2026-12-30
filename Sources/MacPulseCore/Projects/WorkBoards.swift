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
    /// The lines of `.macpulse/plan/tinh-nang.md` this task works on.
    public var features: [String]?
    /// The title as it was typed, while the features name the task.
    public var ownTitle: String?

    public init(columnID: UUID) {
        self.init(id: UUID(), columnID: columnID)
    }

    init(id: UUID, columnID: UUID) {
        self.id = id
        self.columnID = columnID
        created = Date()
    }

    /// A task is named after its features while it has any, and gets the title
    /// typed for it back when the last one is taken off.
    public mutating func setFeatures(_ next: [String]) {
        // A title the features did not make was typed: it is the one to go back to.
        let named = features.map(Self.title(naming:)) ?? ownTitle ?? ""
        if title != named { ownTitle = title }
        features = next.isEmpty ? nil : next
        title = next.isEmpty ? ownTitle ?? "" : Self.title(naming: next)
        if next.isEmpty { ownTitle = nil }
    }

    /// A reworded feature, in the list and in a title made of it.
    public mutating func renameFeature(_ old: String, to new: String) {
        guard let current = features, current.contains(old) else { return }
        let next = current.map { $0 == old ? new : $0 }
        if title == Self.title(naming: current) { title = Self.title(naming: next) }
        features = next
    }

    static func title(naming features: [String]) -> String {
        features.map { feature in
            var name = feature.trimmingCharacters(in: .whitespacesAndNewlines)
            while name.hasSuffix(".") { name.removeLast() }
            return name
        }
        .joined(separator: "; ")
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
        card.features = features
        card.ownTitle = ownTitle
        card.checklist = checklist?.map { ChecklistItem($0.text) }
        return card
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
        take(\.archived); take(\.comments); take(\.timerStarted); take(\.trackedSeconds); take(\.features); take(\.ownTitle)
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

        public let id: UUID
        public var name: String
        public var color: Color?
        /// Set by an earlier version's column settings; still honored.
        public var autoCompleteOnMove: Bool?

        /// Whether a card entering the column is done.
        public var finishesCards: Bool { autoCompleteOnMove == true || name == "Hoàn thành" }
        /// Its cards wait for the user to check the work, and may be committed from there.
        public var awaitsReview: Bool { name == "Kiểm tra lại" }

        public init(_ name: String) {
            self.init(id: UUID(), name: name)
        }

        init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }

    public let id: UUID
    public var name: String
    public var columns = [Column("Cần làm"), Column("Đang làm"), Column("Hoàn thành")]
    public var cards: [WorkCard] = []
    public var templates: [WorkCard]?
    /// How an AI is to work on this board's tasks, in Markdown.
    public var instructions: String?

    public static let defaultInstructions = """
    - Chỉ làm công việc ở cột "Cần làm", ưu tiên cao làm trước.
    - Bắt đầu làm thì chuyển công việc sang "Đang làm".
    - Yêu cầu chưa rõ thì hỏi lại, không tự đoán.
    - Làm xong phải kiểm chứng (build, test, chạy thử) rồi mới đánh dấu checklist và chuyển sang "Kiểm tra lại".
    - Không tự chuyển sang "Hoàn thành".
    - Chưa làm được thì giữ nguyên công việc và ghi rõ lý do.
    - Không commit, push hay xóa dữ liệu khi chưa được yêu cầu.
    """

    public init(_ name: String, instructions: String = WorkBoard.defaultInstructions) {
        self.init(id: UUID(), name: name)
        self.instructions = instructions
    }

    init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    /// Cards still to be done: neither fully ticked nor in a column that finishes them.
    public var openCount: Int {
        let finished = Set(columns.filter(\.finishesCards).map(\.id))
        return cards.filter { $0.archived == nil && $0.percent < 100 && !finished.contains($0.columnID) }.count
    }

    /// The tasks offered for a commit: those whose work waits to be checked.
    public var commitTargets: [WorkCard] {
        columns.filter(\.awaitsReview).flatMap { ordered(cards, in: $0) }
    }

    /// Every card on the board. A commit may name one that is not offered: a
    /// commit taken back brings its tasks along.
    public var namedCards: [WorkCard] {
        columns.flatMap { ordered(cards, in: $0) }
    }

    /// The cards shown in a column, in order: pinned first.
    public func ordered(_ list: [WorkCard], in column: Column) -> [WorkCard] {
        let result = list.filter { $0.columnID == column.id && $0.archived == nil }
        return result.filter { $0.pinned == true } + result.filter { $0.pinned != true }
    }

    /// What happens to a card that has just entered a column.
    private func entered(_ card: inout WorkCard, column: Column) {
        card.log("Chuyển sang “\(column.name)”")
        if column.finishesCards {
            card.setCompleted(true)
        }
    }

    /// Moves a card to a column, before another card or else to the end.
    public mutating func move(_ id: UUID, to columnID: UUID, before target: UUID? = nil) {
        guard let column = columns.first(where: { $0.id == columnID }),
              let index = cards.firstIndex(where: { $0.id == id }), target != id else { return }
        var card = cards[index]
        if card.columnID != columnID {
            card.columnID = columnID
            entered(&card, column: column)
        }
        cards.remove(at: index)
        cards.insert(card, at: target.flatMap { t in cards.firstIndex { $0.id == t } } ?? cards.endIndex)
    }

    /// A card for work a chat is already doing, so it starts as in hand. Without
    /// a column named so, it goes to the first one that does not finish cards.
    public mutating func addTaskInHand(title: String, notes: String = "") -> WorkCard? {
        guard let column = columns.first(where: { $0.name == "Đang làm" })
            ?? columns.first(where: { !$0.finishesCards }) ?? columns.first else { return nil }
        var card = WorkCard(columnID: column.id)
        card.title = String(title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120))
        card.notes = notes
        upsert(card)
        return cards.last
    }

    /// Work has begun on a card: it leaves "to do" where there is a column for
    /// work in hand. A card anywhere else stays.
    public mutating func start(_ id: UUID) {
        guard let card = cards.first(where: { $0.id == id }), card.archived == nil,
              columns.first(where: { $0.id == card.columnID })?.name == "Cần làm",
              let target = columns.first(where: { $0.name == "Đang làm" }) else { return }
        move(id, to: target.id)
    }

    /// The work of a card has been committed: it goes to the column that finishes
    /// cards, if there is one. A card already in such a column stays.
    public mutating func finish(_ id: UUID) {
        guard let card = cards.first(where: { $0.id == id }), card.archived == nil,
              columns.first(where: { $0.id == card.columnID })?.finishesCards != true,
              let target = columns.first(where: \.finishesCards) else { return }
        move(id, to: target.id)
    }

    /// Adds or replaces a card.
    public mutating func upsert(_ edited: WorkCard) {
        var card = edited
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else {
            card.log("Tạo công việc")
            cards.append(card)
            return
        }
        let old = cards[index]
        if card.columnID != old.columnID, let column = columns.first(where: { $0.id == card.columnID }) {
            entered(&card, column: column)
        }
        if card.title != old.title, !old.title.isEmpty { card.log("Đổi tên thành “\(card.title)”") }
        if (card.percent == 100) != (old.percent == 100) {
            card.log(card.percent == 100 ? "Đánh dấu hoàn thành" : "Mở lại công việc")
        }
        cards[index] = card
    }

    public mutating func archiveCards(in column: UUID, at now: Date = Date()) {
        for i in cards.indices where cards[i].columnID == column && cards[i].archived == nil {
            cards[i].archived = now
            cards[i].log("Lưu trữ")
        }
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

    public mutating func add(_ name: String, instructions: String = WorkBoard.defaultInstructions) {
        let board = WorkBoard(name, instructions: instructions)
        boards.append(board)
        selectedID = board.id
    }

    public mutating func remove(_ id: UUID) {
        boards.removeAll { $0.id == id }
        if selectedID == id { selectedID = boards.first?.id }
    }
}

