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

    @Test func boardInstructionsAreSaved() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let store = WorkBoardStore(projectsFile: base.appendingPathComponent("p.json"), project: UUID(), root: base)

        let saved = try store.update(fallback: WorkBoards()) { $0.add("Mới", instructions: "Hỏi trước") }.boards
        #expect(saved.boards[0].instructions == WorkBoard.defaultInstructions)
        #expect(try store.load()?.boards.last?.instructions == "Hỏi trước")

        // Emptied by the user: the default does not come back.
        _ = try store.update(fallback: saved) { $0.boards[1].instructions = "" }
        #expect(try store.load()?.boards.last?.instructions == "")
    }

    @Test func archivedTasksLeaveTheSharedFolder() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.base) }
        let store = fixture.store
        let start = try store.update(fallback: WorkBoards()) { data in
            data.boards[0].cards = [WorkCard(columnID: data.boards[0].columns[0].id)]
        }.boards
        let board = start.boards[0], card = board.cards[0]
        let shared = fixture.task(card.id, board: board.id)
        let kept = store.boardFolder(board.id).appendingPathComponent("archived/\(card.id.uuidString).json")
        let ignore = store.folder.deletingLastPathComponent().appendingPathComponent(".gitignore")
        #expect(!fixture.exists(ignore))

        let archived = try store.update(fallback: start) { $0.boards[0].cards[0].archived = Date() }.boards
        #expect(!fixture.exists(shared) && fixture.exists(kept))
        #expect(try String(contentsOf: ignore, encoding: .utf8).contains("boards/*/archived/"))
        #expect(try store.load() == archived)
        let file = store.boardFolder(board.id).appendingPathComponent("board.json")
        #expect(try !String(contentsOf: file, encoding: .utf8).contains(card.id.uuidString))

        // As saved by an earlier version: loading files it away.
        try FileManager.default.moveItem(at: kept, to: shared)
        #expect(try store.load() == archived)
        #expect(!fixture.exists(shared) && fixture.exists(kept))

        // Reopened on another machine and pulled: that copy wins.
        try JSONEncoder().encode(card).write(to: shared)
        #expect(try store.load() == start)
        #expect(fixture.exists(shared) && !fixture.exists(kept))

        let again = try store.update(fallback: start) { $0.boards[0].cards[0].archived = Date() }.boards
        _ = try store.update(fallback: again) { $0.boards[0].cards = [] }
        #expect(!fixture.exists(shared) && !fixture.exists(kept))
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
        #expect(board.templates == nil)
    }

    @Test func openCountLeavesOutFinishedCards() {
        var board = WorkBoard("A")
        let todo = board.columns[0].id, doing = board.columns[1].id, done = board.columns[2].id
        var ticked = WorkCard(columnID: todo)
        ticked.setCompleted(true)
        var archived = WorkCard(columnID: todo)
        archived.archived = Date()
        board.cards = [WorkCard(columnID: todo), WorkCard(columnID: doing), WorkCard(columnID: done), ticked, archived]
        #expect(board.openCount == 2)
        board.columns[1].autoCompleteOnMove = true
        #expect(board.openCount == 1)
    }

    @Test func enteringTheDoneColumnFinishesACard() {
        var board = WorkBoard("A")
        let todo = board.columns[0].id, done = board.columns[2].id
        var card = WorkCard(columnID: todo)
        card.checklist = [.init("x")]
        board.upsert(card)
        board.move(card.id, to: done)
        #expect(board.cards[0].percent == 100)

        // A column renamed after an earlier version set it to finish cards.
        board.columns[1].autoCompleteOnMove = true
        var other = WorkCard(columnID: todo)
        board.upsert(other)
        other.columnID = board.columns[1].id
        board.upsert(other)
        #expect(board.cards[1].percent == 100)
    }

    @Test func orderAndPin() {
        var board = WorkBoard("A")
        let column = board.columns[0].id
        let cards = (0..<3).map { _ in WorkCard(columnID: column) }
        board.cards = cards
        board.move(cards[2].id, to: column, before: cards[0].id)
        #expect(board.cards.map(\.id) == [cards[2].id, cards[0].id, cards[1].id])
        board.cards[1].pinned = true
        #expect(board.ordered(board.cards, in: board.columns[0]).first?.id == cards[0].id)
        board.moveColumn(column, onto: board.columns[2].id)
        #expect(board.columns[2].id == column)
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

    @Test func deletingATaskRemovesItsPictures() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let store = WorkBoardStore(projectsFile: base.appendingPathComponent("p.json"), project: UUID(), root: base)
        let source = base.appendingPathComponent("shot.png")
        try Data([1]).write(to: source)
        var fallback = WorkBoards()
        let board = fallback.boards[0].id, column = fallback.boards[0].columns[0].id
        let own = try store.addImage(source, board: board)
        let shared = try store.addImage(source, board: board)
        let mine = store.boardFolder(board).appendingPathComponent("images/mine.png")
        try Data([1]).write(to: mine)
        var removed = WorkCard(columnID: column)
        removed.notes = "![a](\(own))\n![b](\(shared))\n![c](images/mine.png)"
        var archived = WorkCard(columnID: column)
        archived.notes = "![b](\(shared))"
        archived.archived = Date()
        fallback = try store.update(fallback: fallback) { $0.boards[0].cards = [removed, archived] }.boards

        let next = try store.update(fallback: fallback) { $0.boards[0].cards.removeAll { $0.id == removed.id } }.boards
        #expect(store.imageURL(own, board: board) == nil)
        #expect(store.imageURL(shared, board: board) != nil)
        // A file the app did not add stays.
        #expect(FileManager.default.fileExists(atPath: mine.path))

        _ = try store.update(fallback: next) { $0.boards[0].cards = [] }
        #expect(store.imageURL(shared, board: board) == nil)
    }

    @Test func picturesTakenOutOfADescriptionAreDeleted() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let store = WorkBoardStore(projectsFile: base.appendingPathComponent("p.json"), project: UUID(), root: base)
        let source = base.appendingPathComponent("shot.png")
        try Data([1]).write(to: source)
        var boards = WorkBoards()
        let board = boards.boards[0].id, column = boards.boards[0].columns[0].id
        let gone = try store.addImage(source, board: board)
        let shared = try store.addImage(source, board: board)
        var card = WorkCard(columnID: column)
        card.notes = "![b](\(shared))"
        boards = try store.update(fallback: boards) { $0.boards[0].cards = [card] }.boards

        let mine = store.boardFolder(board).appendingPathComponent("images/mine.png")
        try Data([1]).write(to: mine)
        let copied = try store.addImage(source, board: board)

        try store.trashUnusedImages(board: board, keeping: "![](\(copied))") {
            try FileManager.default.removeItem(at: $0)
        }
        #expect(store.imageURL(gone, board: board) == nil)
        #expect(store.imageURL(copied, board: board) != nil)
        // A file the app did not add stays.
        #expect(FileManager.default.fileExists(atPath: mine.path))
        #expect(store.imageURL(shared, board: board) != nil)
    }

    @Test func picturesOfArchivedTasksStayOutOfGit() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let store = WorkBoardStore(projectsFile: base.appendingPathComponent("p.json"), project: UUID(), root: base)
        let source = base.appendingPathComponent("shot.png")
        try Data([1]).write(to: source)
        var boards = WorkBoards()
        let board = boards.boards[0].id, column = boards.boards[0].columns[0].id
        let own = try store.addImage(source, board: board)
        let shared = try store.addImage(source, board: board)
        var done = WorkCard(columnID: column)
        done.notes = "![a](\(own))\n![b](\(shared))"
        var other = WorkCard(columnID: column)
        other.notes = "![b](\(shared))"
        boards = try store.update(fallback: boards) { $0.boards[0].cards = [done, other] }.boards
        func setArchived(_ date: Date?) throws -> WorkBoards {
            try store.update(fallback: boards) { data in
                if let i = data.boards[0].cards.firstIndex(where: { $0.id == done.id }) {
                    data.boards[0].cards[i].archived = date
                }
            }.boards
        }
        func path(_ image: String) -> String? { store.imageURL(image, board: board)?.path }

        _ = try setArchived(Date())
        #expect(path(own)?.contains("/archived/images/") == true)
        #expect(path(shared)?.contains("/archived/") == false)

        _ = try setArchived(nil)
        #expect(path(own)?.contains("/archived/") == false)

        _ = try setArchived(Date())
        _ = try store.update(fallback: boards) { $0.boards[0].cards.removeAll { $0.id == done.id } }
        #expect(path(own) == nil && path(shared) != nil)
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

@Test func featuresNameATaskUntilTheLastIsTakenOff() {
    var card = WorkCard(columnID: UUID())
    card.title = "Của tôi"
    card.setFeatures(["Một."])
    #expect(card.title == "Một")
    card.setFeatures(["Một.", "Hai"])
    #expect(card.title == "Một; Hai")
    card.renameFeature("Hai", to: "Ba.")
    #expect(card.title == "Một; Ba")
    card.setFeatures([])
    #expect(card.title == "Của tôi")
    #expect(card.features == nil && card.ownTitle == nil)

    // Nothing typed: back to nothing.
    var blank = WorkCard(columnID: UUID())
    blank.setFeatures(["Một"])
    blank.setFeatures([])
    #expect(blank.title.isEmpty && blank.isBlank)
}

@Test func aTitleTypedOverTheFeaturesIsTheOneToGoBackTo() {
    var card = WorkCard(columnID: UUID())
    card.setFeatures(["Một"])
    card.title = "Sửa tay"
    card.setFeatures(["Một", "Hai"])
    #expect(card.title == "Một; Hai")
    card.setFeatures([])
    #expect(card.title == "Sửa tay")
}
