import Foundation
import Testing
@testable import MacPulseCore

/// space-erp as docs/space-erp-sync.md describes it, in memory.
private final class FakeServer: SyncServer, @unchecked Sendable {
    var columns = [SyncSnapshot.Column(id: "todo", title: "Cần làm"), SyncSnapshot.Column(id: "done", title: "Hoàn thành", autoComplete: true)]
    var tasks: [SyncTask] = []
    var images: [String: Data] = [:]
    var writes = 0
    var offline = false
    var editableColumns = false
    private var version = 0

    private func next() -> String {
        version += 1
        return "v\(version)"
    }

    func edit(_ id: String, _ change: (inout SyncFields) -> Void) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        var fields = tasks[i].fields
        change(&fields)
        tasks[i] = SyncTask(id: id, fields: fields, version: next())
    }

    @discardableResult
    func add(_ id: String, _ title: String, notes: String = "") -> String {
        let fields = SyncFields(title: title, markdown: notes, columnId: "todo", priority: "normal", progress: 0, archived: false)
        tasks.append(SyncTask(id: id, fields: fields, version: next()))
        return id
    }

    func snapshot() async throws -> SyncSnapshot {
        if offline { throw SyncError.unreachable }
        return SyncSnapshot(
            board: .init(id: "board", name: "Web"), columns: columns, tasks: tasks,
            editableColumns: editableColumns ? true : nil
        )
    }

    func putColumn(_ id: String, title: String, create: Bool) async throws {
        writes += 1
        if let i = columns.firstIndex(where: { $0.id == id }) {
            columns[i].title = title
        } else {
            guard create else { throw SyncError.gone }
            columns.append(.init(id: id, title: title))
        }
    }

    func deleteColumn(_ id: String) async throws {
        writes += 1
        guard !tasks.contains(where: { $0.columnId == id }) else { throw SyncError.conflict }
        columns.removeAll { $0.id == id }
    }

    func orderColumns(_ ids: [String]) async throws {
        writes += 1
        columns = columns.enumerated().sorted {
            (ids.firstIndex(of: $0.element.id) ?? .max, $0.offset) < (ids.firstIndex(of: $1.element.id) ?? .max, $1.offset)
        }.map(\.element)
    }

    func put(_ id: String, baseVersion: String?, fields: SyncFields) async throws -> SyncTask {
        writes += 1
        if let i = tasks.firstIndex(where: { $0.id == id }) {
            if tasks[i].fields == fields { return tasks[i] }
            guard tasks[i].version == baseVersion else { throw SyncError.conflict }
            tasks[i] = SyncTask(id: id, fields: fields, version: next())
            return tasks[i]
        }
        guard baseVersion == nil else { throw SyncError.gone }
        tasks.append(SyncTask(id: id, fields: fields, version: next()))
        return tasks[tasks.count - 1]
    }

    func delete(_ id: String, baseVersion: String) async throws {
        writes += 1
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard tasks[i].version == baseVersion else { throw SyncError.conflict }
        tasks.remove(at: i)
    }

    func reorder(column: String, ids: [String]) async throws {
        writes += 1
        let slots = tasks.indices.filter { tasks[$0].columnId == column }
        let sorted = slots.map { tasks[$0] }.sorted { (ids.firstIndex(of: $0.id) ?? .max) < (ids.firstIndex(of: $1.id) ?? .max) }
        for (slot, task) in zip(slots, sorted) { tasks[slot] = task }
    }

    func upload(_ name: String, data: Data) async throws { images[name] = data }
    func download(_ name: String) async throws -> Data {
        guard let data = images[name] else { throw SyncError.notFound }
        return data
    }
}

@MainActor
private struct Machine {
    let root: URL
    let store: WorkBoardStore
    let link = BoardLink(server: URL(string: "https://erp.test")!, key: "erp_sync_x", boardID: "board", name: "Web")
    let server: FakeServer
    let board = SyncID.local("board")

    init(_ server: FakeServer) throws {
        self.server = server
        root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = WorkBoardStore(projectsFile: root.appendingPathComponent("support/projects.json"), project: UUID(), root: root)
        _ = try store.addLinkedBoard(link, fallback: WorkBoards())
    }

    var columns: [String] {
        get throws { try #require(try store.load()?.boards.first { $0.id == board }).columns.map(\.name) }
    }

    @discardableResult
    func sync() async throws -> BoardSync.Outcome {
        try await BoardSync(store: store, board: board, link: link, server: server).run()
    }

    var cards: [WorkCard] {
        get throws { try #require(try store.load()?.boards.first { $0.id == board }).cards }
    }

    func card(_ title: String) throws -> WorkCard {
        try #require(try cards.first { $0.title == title })
    }

    func edit(_ change: (inout WorkBoard) -> Void) throws {
        _ = try store.update(fallback: WorkBoards()) { data in
            if let i = data.boards.firstIndex(where: { $0.id == board }) { change(&data.boards[i]) }
        }
    }

    func editCard(_ title: String, _ change: (inout WorkCard) -> Void) throws {
        var card = try card(title)
        change(&card)
        try edit { $0.upsert(card) }
    }

    func file(_ path: String) -> URL { root.appendingPathComponent(".macpulse/\(path)") }
    func taskFile(_ id: UUID) -> URL { file("boards/\(board.uuidString)/tasks/\(id.uuidString).json") }
}

@MainActor
@Suite struct BoardSyncTests {
    private func editable() async throws -> (FakeServer, Machine) {
        let server = FakeServer()
        server.editableColumns = true
        let machine = try Machine(server)
        try await machine.sync()
        return (server, machine)
    }

    @Test func columnChangesMadeHereReachTheServer() async throws {
        let (server, machine) = try await editable()
        #expect(server.writes == 0)

        try machine.edit { board in
            board.columns[0].name = "Đang chờ"
            board.columns.append(.init("Kiểm tra"))
            board.moveColumn(board.columns[2].id, onto: board.columns[0].id)
        }
        var card = WorkCard(columnID: try #require(try machine.store.load()?.boards.first { $0.id == machine.board }).columns[0].id)
        card.title = "in the new column"
        try machine.edit { $0.upsert(card) }
        try await machine.sync()

        #expect(server.columns.map(\.title) == ["Kiểm tra", "Đang chờ", "Hoàn thành"])
        #expect(server.tasks.map(\.columnId) == [server.columns[0].id])
        #expect(try machine.columns == server.columns.map(\.title))
        let writes = server.writes
        let outcome = try await machine.sync()
        #expect(!outcome.changedLocally)
        #expect(server.writes == writes)
    }

    @Test func columnChangesMadeOnTheWebStay() async throws {
        let (server, machine) = try await editable()
        server.columns[0].title = "Web name"
        server.columns.append(.init(id: "extra", title: "Extra"))
        try await machine.sync()
        #expect(try machine.columns == ["Web name", "Hoàn thành", "Extra"])

        server.columns.removeAll { $0.id == "extra" }
        try await machine.sync()
        #expect(try machine.columns == ["Web name", "Hoàn thành"])
        #expect(server.writes == 0)
    }

    @Test func deletingAColumnDeletesItsCardsAndKeepsMovedOnes() async throws {
        let server = FakeServer()
        server.editableColumns = true
        server.add("a", "stays")
        server.add("b", "goes")
        let machine = try Machine(server)
        try await machine.sync()

        try machine.editCard("stays") { $0.columnID = SyncID.local("done") }
        try machine.edit { $0.removeColumn(SyncID.local("todo")) }
        try await machine.sync()

        #expect(server.columns.map(\.id) == ["done"])
        #expect(server.tasks.map(\.id) == ["a"])
        #expect(server.tasks[0].columnId == "done")
        #expect(try machine.cards.map(\.title) == ["stays"])
    }

    @Test func aColumnWithACardAddedOnTheWebComesBack() async throws {
        let (server, machine) = try await editable()
        try machine.edit { $0.removeColumn(SyncID.local("todo")) }
        server.add("new", "added on web")

        let outcome = try await machine.sync()
        #expect(outcome.problems.count == 1)
        #expect(try machine.columns == ["Cần làm", "Hoàn thành"])
        try await machine.sync()
        #expect(try machine.card("added on web").columnID == SyncID.local("todo"))
        #expect(server.tasks[0].columnId == "todo")
    }

    @Test func anOlderServerKeepsItsColumns() async throws {
        let server = FakeServer()
        let machine = try Machine(server)
        try await machine.sync()
        try machine.edit { $0.columns[0].name = "mine" }
        let outcome = try await machine.sync()
        #expect(!outcome.editableColumns)
        #expect(try machine.columns == ["Cần làm", "Hoàn thành"])
        #expect(server.writes == 0)
    }

    @Test func linkingPullsColumnsAndTasks() async throws {
        let server = FakeServer()
        server.add("0123456789abcdef01234567", "old id", notes: "- [ ] step")
        server.add(UUID().uuidString.lowercased(), "new id")
        let machine = try Machine(server)
        try await machine.sync()

        let board = try #require(try machine.store.load()?.boards.first { $0.id == machine.board })
        #expect(board.name == "Web")
        #expect(board.columns.map(\.name) == ["Cần làm", "Hoàn thành"])
        #expect(board.cards.map(\.title) == ["old id", "new id"])
        #expect(try machine.card("old id").todos.total == 1)
        #expect(server.writes == 0)
        let ignore = try String(contentsOf: machine.file(".gitignore"), encoding: .utf8)
        #expect(ignore.contains("boards/\(machine.board.uuidString)/*"))
        #expect(ignore.contains("!boards/\(machine.board.uuidString)/link.json"))

        // Nothing changed: nothing is written either way.
        let outcome = try await machine.sync()
        #expect(!outcome.changedLocally)
        #expect(server.writes == 0)
    }

    @Test func editsGoBothWays() async throws {
        let server = FakeServer()
        server.add("a", "a")
        server.add("b", "b")
        let machine = try Machine(server)
        try await machine.sync()

        try machine.editCard("a") { $0.notes = "from mac"; $0.priority = .high }
        server.edit("b") { $0.markdown = "from web" }
        try await machine.sync()

        #expect(server.tasks[0].markdown == "from mac")
        #expect(server.tasks[0].priority == "high")
        #expect(try machine.card("b").notes == "from web")
        let writes = server.writes
        try await machine.sync()
        #expect(server.writes == writes)
    }

    @Test func newCardsAndChecklistsReachTheServer() async throws {
        let server = FakeServer()
        let machine = try Machine(server)
        try await machine.sync()

        var card = WorkCard(columnID: SyncID.local("todo"))
        card.title = "mine"
        card.notes = "text"
        card.checklist = [WorkCard.ChecklistItem("sub")]
        try machine.edit { $0.upsert(card) }
        try await machine.sync()

        #expect(server.tasks.map(\.id) == [card.id.uuidString.lowercased()])
        #expect(server.tasks[0].markdown == "text\n- [ ] sub")
        #expect(try machine.card("mine").checklist == nil)
        #expect(try machine.card("mine").notes == "text\n- [ ] sub")
    }

    @Test func differentFieldsMergeAndSameTextKeepsBoth() async throws {
        let server = FakeServer()
        server.add("a", "a", notes: "base")
        let machine = try Machine(server)
        try await machine.sync()

        try machine.editCard("a") { $0.priority = .urgent }
        server.edit("a") { $0.markdown = "web" }
        try await machine.sync()
        #expect(server.tasks[0].priority == "urgent")
        #expect(server.tasks[0].markdown == "web")

        try machine.editCard("a") { $0.notes = "mac" }
        server.edit("a") { $0.markdown = "web again" }
        try await machine.sync()
        try await machine.sync()
        #expect(try machine.card("a").notes == "web again")
        #expect(try machine.card("a" + BoardSync.conflictSuffix).notes == "mac")
        #expect(server.tasks.count == 2)
    }

    @Test func deletingHereDeletesThereButALostFileComesBack() async throws {
        let server = FakeServer()
        server.add("a", "a")
        server.add("b", "b")
        let machine = try Machine(server)
        try await machine.sync()

        let a = try machine.card("a").id
        let b = try machine.card("b").id
        try machine.edit { $0.cards.removeAll { $0.id == a } }
        try FileManager.default.removeItem(at: machine.taskFile(b))
        try await machine.sync()

        #expect(server.tasks.map(\.id) == ["b"])
        #expect(try machine.cards.map(\.title) == ["b"])
        #expect(machine.store.deletedCards(board: machine.board).isEmpty)
    }

    @Test func offlineDeleteSurvivesUntilSent() async throws {
        let server = FakeServer()
        server.add("a", "a")
        let machine = try Machine(server)
        try await machine.sync()

        server.offline = true
        let a = try machine.card("a").id
        try machine.edit { $0.cards.removeAll { $0.id == a } }
        await #expect(throws: SyncError.unreachable) { try await machine.sync() }
        server.offline = false
        try await machine.sync()
        #expect(server.tasks.isEmpty)
    }

    @Test func serverDeletesUnlessEditedHere() async throws {
        let server = FakeServer()
        server.add("a", "a")
        server.add("b", "b")
        let machine = try Machine(server)
        try await machine.sync()

        try machine.editCard("b") { $0.notes = "still wanted" }
        server.tasks = []
        try await machine.sync()
        #expect(try machine.cards.map(\.title) == ["b"])
        #expect(server.tasks.map(\.markdown) == ["still wanted"])
        // What the server removed is not sent back as a delete.
        #expect(machine.store.deletedCards(board: machine.board).isEmpty)
    }

    @Test func orderFollowsWhoeverMoved() async throws {
        let server = FakeServer()
        for name in ["a", "b", "c"] { server.add(name, name) }
        let machine = try Machine(server)
        try await machine.sync()

        let ids = try Dictionary(uniqueKeysWithValues: machine.cards.map { ($0.title, $0.id) })
        try machine.edit { $0.move(ids["c"]!, to: SyncID.local("todo"), before: ids["a"]!) }
        try await machine.sync()
        #expect(server.tasks.map(\.id) == ["c", "a", "b"])

        server.tasks.reverse()
        try await machine.sync()
        #expect(try machine.cards.map(\.title) == ["b", "a", "c"])
        #expect(server.tasks.map(\.id) == ["b", "a", "c"])
    }

    @Test func picturesTravelBothWays() async throws {
        let server = FakeServer()
        let theirs = "\(UUID().uuidString).png"
        server.images[theirs] = Data([1])
        server.add("a", "a", notes: "![](images/\(theirs))")
        let machine = try Machine(server)
        try await machine.sync()
        #expect(machine.store.imageURL("images/\(theirs)", board: machine.board) != nil)

        let source = machine.root.appendingPathComponent("p.png")
        try Data([2]).write(to: source)
        let path = try machine.store.addImage(source, board: machine.board)
        try machine.editCard("a") { $0.notes += "\n![](\(path))" }
        try await machine.sync()
        #expect(server.images[String(path.dropFirst("images/".count))] == Data([2]))
    }

    @Test func obsoleteLinkAloneDoesNotRestoreAnERPBoard() async throws {
        let server = FakeServer()
        server.add("a", "a")
        let machine = try Machine(server)
        try await machine.sync()

        let folder = machine.file("boards/\(machine.board.uuidString)")
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name != "link.json" {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        let other = WorkBoardStore(
            projectsFile: machine.root.appendingPathComponent("other/projects.json"), project: UUID(), root: machine.root
        )
        #expect(other.linkedBoards() == [machine.board])
        #expect(!other.hasSynced(board: machine.board, link: machine.link))
        #expect(try other.load()?.boards.contains { $0.id == machine.board } != true)
        #expect(server.writes == 0)
    }

    @Test func unlinkKeepsTheTasks() async throws {
        let server = FakeServer()
        server.add("a", "a")
        let machine = try Machine(server)
        try await machine.sync()

        try machine.store.removeLink(board: machine.board)
        #expect(machine.store.link(board: machine.board) == nil)
        #expect(try machine.cards.map(\.title) == ["a"])
        let ignore = try String(contentsOf: machine.file(".gitignore"), encoding: .utf8)
        #expect(!ignore.contains(machine.board.uuidString))
    }

    @Test func onlyEncryptedOrLocalServersGetTheKey() {
        #expect(BoardLink.allows(URL(string: "https://erp.spacedev.vn")!))
        #expect(BoardLink.allows(URL(string: "http://localhost:8080")!))
        #expect(!BoardLink.allows(URL(string: "http://erp.spacedev.vn")!))
        #expect(!BoardLink.allows(URL(string: "file:///tmp")!))
    }
}
