import Foundation
import Testing
import MacPulseCore

struct WorkBoardTests {
    @Test func selectionAndCardsStayWithProject() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        let store = WorkBoardStore(projectsFile: file, project: UUID())
        var boards = try store.load()
        let first = boards.selectedID
        boards.add("Sprint")
        var board = try #require(boards.selected)
        var card = WorkCard(columnID: board.columns[0].id)
        card.title = "Kiểm thử"
        card.due = Date(timeIntervalSinceReferenceDate: 86400)
        #expect(card.schedule?.lowerBound == card.due)
        board.cards.append(card)
        board.move(card.id, to: UUID())
        #expect(board.cards.first?.columnID == board.columns[0].id)
        board.move(card.id, to: board.columns[1].id)
        #expect(board.cards.first?.columnID == board.columns[1].id)
        boards.boards[1] = board
        try store.save(boards)
        #expect(try store.load() == boards)
        #expect(try WorkBoardStore(projectsFile: file, project: UUID()).load().boards.count == 1)
        boards.remove(board.id)
        #expect(boards.selectedID == first)
        try Data("invalid".utf8).write(to: store.file)
        #expect(throws: DecodingError.self) { try store.load() }
    }

    @Test func columnsAndPriority() throws {
        var board = WorkBoard("A")
        let first = board.columns[0].id
        var card = WorkCard(columnID: first)
        card.title = "x"
        let today = Date(timeIntervalSinceReferenceDate: 10 * 86400)
        card.due = today
        #expect(card.copy(to: first).id != card.id)
        #expect(card.copy(to: first).due == nil)
        board.cards.append(card)
        board.shiftColumn(first, by: 1)
        #expect(board.columns[1].id == first)
        board.removeColumn(first)
        #expect(board.cards.isEmpty)
        board.removeColumn(board.columns[0].id)
        board.removeColumn(board.columns[0].id)
        #expect(board.columns.count == 1)
    }

    @Test func olderBoardsStillLoad() throws {
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","name":"A","cards":[],"columns":[{"id":"00000000-0000-0000-0000-000000000002","name":"B"}]}"#
        let board = try JSONDecoder().decode(WorkBoard.self, from: Data(old.utf8))
        #expect(board.templates == nil && board.columns[0].collapsed == nil)
    }

    @Test func columnRules() {
        var board = WorkBoard("A")
        let todo = board.columns[0].id, done = board.columns[2].id
        var card = WorkCard(columnID: todo)
        card.title = "a"
        card.assignee = "An"
        card.checklist = [.init("x")]
        board.upsert(card)
        board.columns[2].requireSubtasksDone = true
        let r1 = board.move(card.id, to: done)
        #expect(r1 == .unfinishedChecklist)
        var edited = card
        edited.columnID = done
        let r2 = board.upsert(edited)
        #expect(r2 == .unfinishedChecklist)
        #expect(board.cards[0].columnID == todo)
        board.columns[2].autoCompleteOnMove = true
        let r3 = board.move(card.id, to: done)
        #expect(r3 == nil)
        #expect(board.cards[0].percent == 100)
        var other = WorkCard(columnID: todo)
        other.assignee = "an"
        board.upsert(other)
        board.columns[2].oneTaskPerAssignee = true
        let r4 = board.move(other.id, to: done)
        #expect(r4 == .assigneeBusy("an"))
    }

    @Test func orderPinAndSort() {
        var board = WorkBoard("A")
        let column = board.columns[0].id
        var cards = (0..<3).map { _ in WorkCard(columnID: column) }
        cards[1].due = Date(timeIntervalSinceReferenceDate: 100)
        cards[2].due = Date(timeIntervalSinceReferenceDate: 50)
        board.cards = cards
        board.move(cards[2].id, to: column, before: cards[0].id)
        #expect(board.cards.map(\.id) == [cards[2].id, cards[0].id, cards[1].id])
        board.columns[0].autoSortByDeadline = true
        #expect(board.ordered(board.cards, in: board.columns[0]).map(\.id) == [cards[2].id, cards[1].id, cards[0].id])
        board.cards[1].pinned = true
        #expect(board.ordered(board.cards, in: board.columns[0]).first?.id == cards[0].id)
        board.moveColumn(column, onto: board.columns[2].id)
        #expect(board.columns[2].id == column)
    }

    @Test func autoArchiveWaitsForTheNextBoundary() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var board = WorkBoard("A")
        board.columns[0].autoArchive = .daily
        board.cards = [WorkCard(columnID: board.columns[0].id)]
        let noon = Date(timeIntervalSinceReferenceDate: 43200)
        board.runAutoArchive(now: noon, calendar: calendar)
        #expect(board.cards[0].archived == nil)
        let r5 = board.runAutoArchive(now: noon.addingTimeInterval(60), calendar: calendar)
        #expect(!r5)
        board.runAutoArchive(now: noon.addingTimeInterval(86400), calendar: calendar)
        #expect(board.cards[0].archived != nil)
    }

    @Test func completingACardTicksItsChecklist() {
        var card = WorkCard(columnID: UUID())
        card.checklist = [.init("a"), .init("b")]
        card.setCompleted(true)
        #expect(card.percent == 100)
        card.setCompleted(false)
        #expect(card.percent == 0)
    }
}
