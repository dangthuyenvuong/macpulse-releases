import Foundation
import Testing
@testable import MacPulseCore

@Suite("Claude Code chats")
struct ClaudeSessionsTests {
    private func write(_ lines: [[String: Any]], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        try Data(text.joined(separator: "\n").utf8).write(to: url)
    }

    @Test("Lists one project's chats with their best title, worktrees included")
    func chats() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-claude-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = (0..<6).map { _ in UUID().uuidString.lowercased() }
        let projects = root.appendingPathComponent("projects")
        func chat(_ folder: String, _ id: String, _ cwd: String, _ extra: [[String: Any]] = []) throws {
            try write([["type": "user", "cwd": cwd, "message": ["content": "hello\n  there"]]] + extra,
                      to: projects.appendingPathComponent("\(folder)/\(id).jsonl"))
        }
        try chat("-shop", ids[0], "/w/shop")
        try chat("-shop", ids[1], "/w/shop", [["type": "custom-title", "customTitle": "Named"]])
        try chat("-shop-tree", ids[2], "/w/shop/.claude/worktrees/a")
        try chat("-shop", ids[3], "/w/shop")
        try chat("-other", ids[4], "/w/other")
        try chat("-scratch", ids[5], "/private/tmp/x")
        try chat("-shop", "not-an-id; rm", "/w/shop")
        try write([["cliSessionId": ids[0], "title": "From the app", "isStarred": true, "lastActivityAt": 1000,
                    "priorCliSessionIds": [ids[3]]]],
                  to: root.appendingPathComponent("desktop/a/b/local_1.json"))

        let catalog = ClaudeCatalog(
            transcripts: projects, desktop: root.appendingPathComponent("desktop"),
            live: root.appendingPathComponent("sessions")
        )
        #expect(Set(await catalog.projects().map(\.path)) == ["/w/shop", "/w/other"])

        let sessions = await catalog.sessions(of: "/w/shop")
        #expect(Set(sessions.map(\.id)) == Set(ids[0...2]))
        // Pinned first although it is the oldest, then the latest used.
        #expect(sessions.first?.id == ids[0] && sessions.first?.isPinned == true)
        #expect(sessions.dropFirst().map(\.lastActivity) == sessions.dropFirst().map(\.lastActivity).sorted(by: >))
        let titles = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.title) })
        #expect(titles[ids[0]] == "From the app")
        #expect(titles[ids[1]] == "Named")
        #expect(titles[ids[2]] == "hello there")
        #expect(sessions.first { $0.id == ids[2] }?.directory == "/w/shop/.claude/worktrees/a")

        // Pins made here win over the app's.
        let repinned = await catalog.sessions(of: "/w/shop", pins: [ids[0]: false, ids[1]: true])
        #expect(repinned.first?.id == ids[1] && repinned.first?.isPinned == true)
        #expect(repinned.first { $0.id == ids[0] }?.isPinned == false)
        #expect(repinned.first { $0.id == ids[0] }?.isPinnedInApp == true)

        var list = DevProjectList()
        list.setChatPinned(true, id: ids[1], appValue: false)
        #expect(list.chatPins == [ids[1]: true])
        list.setChatPinned(false, id: ids[1], appValue: false)
        #expect(list.chatPins == nil)
    }

    @Test("The chat focused last is the open one, also after a record changes")
    func focused() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-claude-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("a/local_1.json")
        try write([["cliSessionId": "one", "lastFocusedAt": 2000]], to: first)
        try write([["cliSessionId": "two", "lastFocusedAt": 1000]], to: root.appendingPathComponent("a/local_2.json"))

        let catalog = ClaudeCatalog(transcripts: root, desktop: root, live: root)
        #expect(await catalog.focusedSession()?.id == "one")
        try write([["cliSessionId": "one", "lastFocusedAt": 500]], to: first)
        #expect(await catalog.focusedSession()?.id == "two")
    }

    @Test("Only a running process that says it is busy counts as working")
    func working() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-claude-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let mine = Int(ProcessInfo.processInfo.processIdentifier)
        try write([["pid": mine, "sessionId": "working", "status": "busy"]], to: root.appendingPathComponent("1.json"))
        try write([["pid": mine, "sessionId": "waiting", "status": "idle"]], to: root.appendingPathComponent("2.json"))
        // No process has this PID: macOS stops at 99998.
        try write([["pid": 999_999, "sessionId": "crashed", "status": "busy"]], to: root.appendingPathComponent("3.json"))
        try write([["sessionId": "no-pid", "status": "busy"]], to: root.appendingPathComponent("4.json"))
        try write([["pid": mine, "sessionId": "asking", "status": "waiting", "waitingFor": "input needed"]],
                  to: root.appendingPathComponent("5.json"))

        let catalog = ClaudeCatalog(transcripts: root, desktop: root, live: root)
        #expect(await catalog.busySessionIDs() == ["working"])
    }

    @Test func linksToTheDesktopAppOnlyForARealID() {
        func chat(_ id: String) -> ChatSession {
            ChatSession(id: id, title: "t", directory: "/", lastActivity: .now, isPinned: false, isArchived: false)
        }
        let id = "52C1CEC3-3B9D-42B4-9EB3-C1CB510D171A"
        #expect(chat(id).desktopURL?.absoluteString == "claude://resume?session=\(id)")
        #expect(chat("x&folder=/").desktopURL == nil)
    }

    @Test func escapesTheFolderOfANewChat() {
        #expect(ChatApp.claude.newChatURL(folder: "/w/a b+c&d")?.absoluteString
            == "claude://code/new?folder=/w/a%20b%2Bc%26d")
    }
}
