import Foundation
import Testing
@testable import MacPulseCore

/// Against a real space-erp on this computer, with a throwaway account:
/// `MACPULSE_TEST_SYNC_URL=http://localhost:3600 swift test --filter BoardSyncLive`
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MACPULSE_TEST_SYNC_URL"] != nil))
struct BoardSyncLiveTests {
    private struct Web {
        let base: URL
        var token = ""

        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Any {
            var request = URLRequest(url: URL(string: base.absoluteString + path)!)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as! HTTPURLResponse).statusCode
            try #require(status < 300, "\(method) \(path): \(status) \(String(decoding: data, as: UTF8.self))")
            return data.isEmpty ? [:] : (try JSONSerialization.jsonObject(with: data) as! [String: Any])["data"] ?? [:]
        }

        func object(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            try #require(try await call(method, path, body) as? [String: Any])
        }
    }

    private func machine(_ link: BoardLink) throws -> (URL, WorkBoardStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = WorkBoardStore(projectsFile: root.appendingPathComponent("support/projects.json"), project: UUID(), root: root)
        _ = try store.addLinkedBoard(link, fallback: WorkBoards())
        return (root, store)
    }

    @Test func bothSidesEndUpAlike() async throws {
        let server = try #require(ProcessInfo.processInfo.environment["MACPULSE_TEST_SYNC_URL"].flatMap(URL.init(string:)))
        try #require(["localhost", "127.0.0.1"].contains(server.host()), "Only a server on this computer")

        var web = Web(base: server)
        let email = "sync-\(UUID().uuidString.prefix(8))@example.test"
        let password = UUID().uuidString
        _ = try await web.call("POST", "/api/v1/users", ["name": "Sync Test", "email": email, "password": password])
        web.token = try #require(try await web.object("POST", "/api/v1/auth/login", ["email": email, "password": password])["accessToken"] as? String)
        let made = try await web.object("POST", "/api/v1/organizations", ["name": "Sync Org"])
        let org = try #require((made["id"] ?? (made["organization"] as? [String: Any])?["id"]) as? String)
        let project = try #require(try await web.object("POST", "/api/v1/organizations/\(org)/projects", ["name": "Sync"])["id"] as? String)
        let tasks = "/api/v1/organizations/\(org)/tasks"
        let shown = try await web.object("GET", "\(tasks)/board?projectId=\(project)")
        let boardID = try #require((shown["board"] as? [String: Any])?["id"] as? String)
        let code = try #require(try await web.object("POST", "\(tasks)/boards/\(boardID)/sync-codes")["code"] as? String)

        let link = try await SyncClient.exchange(code: code, server: server, name: "test")
        let client = try SyncClient(link: link)
        await #expect(throws: SyncError.notFound) { try await SyncClient.exchange(code: code, server: server, name: "again") }

        let columns = try await client.snapshot().columns
        let column = try #require(columns.first?.id)
        let webTask = try #require(try await web.object("POST", "\(tasks)/tasks", ["columnId": column, "title": "From web"])["id"] as? String)

        let board = SyncID.local(link.boardID)
        let (root, store) = try machine(link)
        defer { try? FileManager.default.removeItem(at: root) }
        let sync = BoardSync(store: store, board: board, link: link, server: client)
        func cards() throws -> [WorkCard] { try #require(try store.load()?.boards.first { $0.id == board }).cards }
        func edit(_ change: (inout WorkBoard) -> Void) throws {
            _ = try store.update(fallback: WorkBoards()) { data in
                if let i = data.boards.firstIndex(where: { $0.id == board }) { change(&data.boards[i]) }
            }
        }
        func settled() async throws {
            _ = try await sync.run()
            let again = try await sync.run()
            #expect(again.problems.isEmpty)
            #expect(!again.changedLocally, "a second pass must find nothing to do")
        }

        try await settled()
        #expect(try cards().map(\.title) == ["From web"])

        // A card made here, with a picture, a list and a priority.
        let source = root.appendingPathComponent("p.png")
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWmMIQAAAABJRU5ErkJggg=="))
        try png.write(to: source)
        let picture = try store.addImage(source, board: board)
        var card = WorkCard(columnID: SyncID.local(column))
        card.title = "From Mac"
        card.notes = "# Heading\n\nSome **bold** text\n\n- one\n- two\n\n```\ncode\n```\n\n![](\(picture))"
        card.checklist = [WorkCard.ChecklistItem("sub")]
        card.priority = .urgent
        try edit { $0.upsert(card) }
        try await settled()

        var snapshot = try await client.snapshot()
        let sent = try #require(snapshot.tasks.first { $0.title == "From Mac" })
        #expect(sent.priority == "urgent")
        #expect(sent.markdown.contains("Some **bold** text"))
        #expect(sent.markdown.hasSuffix("- [ ] sub"))
        #expect(try await client.download(String(picture.dropFirst("images/".count))) == png)

        // Edited on the web, moved to the last column there.
        _ = try await web.call("PATCH", "\(tasks)/tasks/\(webTask)", ["title": "Renamed on web"])
        let last = try #require(columns.last?.id)
        _ = try await web.call("POST", "\(tasks)/tasks/\(webTask)/move", ["columnId": last])
        try await settled()
        #expect(try cards().first { $0.title == "Renamed on web" }?.columnID == SyncID.local(last))

        // The same text written on both sides: both are kept.
        var mine = try #require(try cards().first { $0.title == "Renamed on web" })
        mine.title = "Written on Mac"
        try edit { $0.upsert(mine) }
        _ = try await web.call("PATCH", "\(tasks)/tasks/\(webTask)", ["title": "Written on web"])
        try await settled()
        #expect(Set(try cards().map(\.title)) == ["From Mac", "Written on web", "Written on Mac" + BoardSync.conflictSuffix])
        try edit { $0.cards.removeAll { $0.title.hasSuffix(BoardSync.conflictSuffix) } }
        try await settled()
        _ = try await web.call("PATCH", "\(tasks)/tasks/\(webTask)", ["title": "Renamed on web"])
        try await settled()

        // Deleted here while the server cannot be reached.
        try edit { $0.cards.removeAll { $0.title == "From Mac" } }
        var away = link
        away.server = URL(string: "http://localhost:1")!
        let offline = BoardSync(store: store, board: board, link: link, server: try SyncClient(link: away))
        await #expect(throws: SyncError.unreachable) { _ = try await offline.run() }
        try await settled()
        snapshot = try await client.snapshot()
        #expect(snapshot.tasks.map(\.title) == ["Renamed on web"])

        // The live stream reports a web change.
        let (changes, report) = AsyncStream.makeStream(of: Void.self)
        let listening = Task { try await client.listen { report.yield() } }
        var iterator = changes.makeAsyncIterator()
        _ = await iterator.next()
        _ = try await web.call("PATCH", "\(tasks)/tasks/\(webTask)", ["title": "Live"])
        _ = await iterator.next()
        listening.cancel()

        try await client.revoke()
        await #expect(throws: SyncError.unauthorized) { try await client.snapshot() }
    }
}
