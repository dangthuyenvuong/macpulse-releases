import Foundation
import Testing
import MacPulseCore

struct WorkBoardTests {
    private struct Fixture {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = UUID()
        var root: URL { base.appendingPathComponent("repo") }
        var store: WorkBoardStore {
            WorkBoardStore(projectsFile: base.appendingPathComponent("projects.json"), project: project, root: root)
        }

        init() throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func task(_ card: UUID, board: UUID) -> URL {
            store.folder.appendingPathComponent("\(board.uuidString)/tasks/\(card.uuidString).json")
        }

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    @Test func boardsAreSavedInsideTheProject() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let store = fixture.store
        #expect(try store.load() == nil)
        // Looking at the default board writes nothing into the project.
        _ = try store.update(fallback: WorkBoards()) { _ in }
        #expect(!fixture.exists(store.folder))
        let rules = store.folder.deletingLastPathComponent().appendingPathComponent("AGENTS.md")
        #expect(!fixture.exists(rules))

        var card = WorkCard(columnID: UUID())
        var other = card
        let saved = try store.update(fallback: WorkBoards()) { data in
            data.add("Sprint")
            card.columnID = data.boards[1].columns[0].id
            card.title = "Kiểm thử"
            other = card.copy(to: card.columnID)
            data.boards[1].cards = [card, other]
        }.boards
        let board = saved.boards[1]
        #expect(fixture.exists(fixture.task(card.id, board: board.id)))
        #expect(try store.load() == saved)
        // The rules are written once and then belong to the user.
        #expect(fixture.exists(rules))
        try Data("mine".utf8).write(to: rules)

        let removed = try store.update(fallback: saved) { $0.boards[1].cards.removeFirst() }.boards
        #expect(!fixture.exists(fixture.task(card.id, board: board.id)))
        #expect(try store.load() == removed)
        #expect(try String(contentsOf: rules, encoding: .utf8) == "mine")

        _ = try store.update(fallback: removed) { $0.remove(board.id) }
        #expect(!fixture.exists(store.folder.appendingPathComponent(board.id.uuidString)))
        #expect(try store.load()?.boards.map(\.id) == [saved.boards[0].id])
    }

    @Test func changesMadeOutsideAreKept() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let store = fixture.store
        let stale = try store.update(fallback: WorkBoards()) { $0.boards[0].name = "A" }.boards
        let board = stale.boards[0]
        // As if pulled from git: a task the app has not seen, in a column that is gone.
        let pulled = WorkCard(columnID: UUID())
        try JSONEncoder().encode(pulled).write(to: fixture.task(pulled.id, board: board.id))
        let next = try store.update(fallback: stale) { $0.boards[0].name = "B" }.boards
        #expect(next.boards[0].cards.map(\.id) == [pulled.id])
        #expect(next.boards[0].cards[0].columnID == board.columns[0].id)
        #expect(fixture.exists(fixture.task(pulled.id, board: board.id)))

        try Data("<<<<<<< HEAD".utf8).write(to: fixture.task(pulled.id, board: board.id))
        #expect(throws: CocoaError.self) { try store.load() }
    }

    @Test func oldBoardsMoveIntoTheProject() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let store = fixture.store
        var old = WorkBoards()
        old.add("Sprint")
        old.boards[1].cards = [WorkCard(columnID: old.boards[1].columns[0].id)]
        try FileManager.default.createDirectory(
            at: store.legacyFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(old).write(to: store.legacyFile)
        #expect(try store.load() == old)
        #expect(!fixture.exists(store.legacyFile))
        #expect(fixture.exists(store.legacyFile.appendingPathExtension("migrated")))
        #expect(try store.load() == old)
    }

    @Test func linksAndMissingFoldersAreRefused() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let elsewhere = fixture.base.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let link = fixture.root.appendingPathComponent(".macpulse")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)
        #expect(throws: CocoaError.self) { try fixture.store.load() }
        try FileManager.default.removeItem(at: fixture.root)
        #expect(throws: CocoaError.self) {
            try fixture.store.update(fallback: WorkBoards()) { $0.add("x") }
        }
        #expect(!fixture.exists(fixture.root))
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

    @Test func todosInTheDescriptionCountTowardsProgress() {
        var card = WorkCard(columnID: UUID())
        card.notes = "- [x] a\n- [ ] b\n```\n- [ ] code\n```"
        card.checklist = [.init("c"), .init("d")]
        #expect(card.todos.total == 4 && card.percent == 25)
        card.setCompleted(true)
        #expect(card.notes == "- [x] a\n- [x] b\n```\n- [ ] code\n```")
        #expect(card.percent == 100)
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

struct MarkdownShortcutTests {
    @Test func slashOpensAtTheStartOfALine() {
        #expect(MarkdownShortcuts.slash(in: "a\n/to", caret: 5)?.query == "to")
        #expect(MarkdownShortcuts.slash(in: "- /", caret: 3)?.range == NSRange(location: 0, length: 3))
        #expect(MarkdownShortcuts.slash(in: "a /", caret: 3) == nil)
        #expect(MarkdownShortcuts.slash(in: "```\n/", caret: 5) == nil)
        #expect(MarkdownShortcuts.slash(in: "/usr/bin", caret: 8) == nil)
        #expect(NoteBlock.matching("tieu de").count == 3)
        #expect(NoteBlock.matching("anh").contains(.image))
    }

    @Test func bracketsBecomeAToDo() {
        #expect(MarkdownShortcuts.todoBracket(in: "[", at: 1) == NSRange(location: 0, length: 1))
        #expect(MarkdownShortcuts.todoBracket(in: "- [", at: 3) == NSRange(location: 0, length: 3))
        #expect(MarkdownShortcuts.todoBracket(in: "a [", at: 3) == nil)
    }

    @Test func imageLines() {
        #expect(MarkdownOutline.lines(of: "![a](images/x.png)")[0].kind == .image("images/x.png"))
        #expect(MarkdownOutline.lines(of: "see ![a](x.png)")[0].kind == .paragraph)
    }

    @Test func picturesStayInTheBoard() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let store = WorkBoardStore(projectsFile: base.appendingPathComponent("p.json"), project: UUID(), root: base)
        let source = base.appendingPathComponent("shot.PNG")
        try Data([1, 2, 3]).write(to: source)
        let board = UUID()
        let path = try store.addImage(source, board: board)
        #expect(store.imageURL(path, board: board) != nil)
        #expect(store.imageURL("images/../../shot.PNG", board: board) == nil)
        #expect(store.imageURL("../shot.PNG", board: board) == nil)
    }

    @Test func anOpenTaskFollowsChangesWithoutLosingItsEdits() {
        let old = WorkCard(columnID: UUID())
        var editing = old
        editing.title = "typing "
        var new = old
        new.title = "typing"
        new.columnID = UUID()
        let merged = editing.merging(old: old, new: new)
        #expect(merged.title == "typing " && merged.columnID == new.columnID)
    }
}
