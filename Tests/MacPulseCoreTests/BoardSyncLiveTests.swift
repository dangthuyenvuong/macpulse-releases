import Foundation
import MacPulseCore
import Testing

@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MACPULSE_TEST_SYNC_URL"] != nil))
struct BoardSyncLiveTests {
    @Test func twoMachinesSyncByRemote() async throws {
        let server = try #require(ProcessInfo.processInfo.environment["MACPULSE_TEST_SYNC_URL"].flatMap(URL.init(string:)))
        try #require(["localhost", "127.0.0.1"].contains(server.host()), "Only a server on this computer")
        let name = UUID().uuidString
        let key = try #require(ProjectSyncKey.from(remote: "git@example.test:sync/\(name).git"))
        #expect(key == ProjectSyncKey.from(remote: "https://example.test/sync/\(name)"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("macpulse-sync-\(name)")
        defer { try? FileManager.default.removeItem(at: root) }

        func store(_ name: String) throws -> WorkBoardStore {
            let path = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            return WorkBoardStore(projectsFile: path.appendingPathComponent("support/projects.json"), project: UUID(), root: path)
        }

        let first = try store("one")
        let second = try store("two")
        let local = WorkBoards()
        let board = try #require(local.selected)
        var card = WorkCard(columnID: try #require(board.columns.first).id)
        card.title = "Từ máy một"
        card.checklist = [WorkCard.ChecklistItem("Còn một việc")]
        let image = root.appendingPathComponent("test.png")
        try Data([1, 2, 3]).write(to: image)
        let imagePath = try first.addImage(image, board: board.id)
        card.notes = "![](\(imagePath))"
        _ = try first.update(fallback: local) { $0.boards[0].upsert(card) }

        let link = BoardLink(server: server, projectKey: key, board: board.id)
        let client = try SyncClient(link: link)
        try await client.createBoard(board)
        let sync = BoardSync(store: first, board: board.id, link: link, server: client)
        _ = try await sync.run()
        #expect(try await client.boards().map(\.name) == [board.name])
        try second.addRemoteBoard(try await client.snapshot(), key: key)
        _ = try await BoardSync(store: second, board: board.id, link: link, server: client).run()
        let pulled = try #require(try second.load()?.boards.first?.cards.first)
        #expect(pulled.title == card.title)
        #expect(pulled.checklist == card.checklist)
        let pulledImage = try #require(second.imageURL(imagePath, board: board.id))
        #expect(try Data(contentsOf: pulledImage) == Data([1, 2, 3]))
        try await client.deleteBoard()
        #expect(try await client.boards().first?.deleted == true)
    }
}
