import Foundation
import SQLite3
import Testing
@testable import MacPulseCore

@Suite("ChatGPT chats")
struct CodexSessionsTests {
    @Test("Lists one project's chats without subagents, pins first")
    func chats() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-codex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ids = (0..<5).map { _ in UUID().uuidString.lowercased() }
        let transcript = root.appendingPathComponent("a.jsonl")
        try Data(#"{"type":"event_msg","payload":{"type":"task_started"}}"#.utf8).write(to: transcript)

        var handle: OpaquePointer?
        #expect(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        func run(_ sql: String) {
            #expect(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        }
        run("""
            CREATE TABLE threads (id TEXT, cwd TEXT, name TEXT, title TEXT, preview TEXT, recency_at_ms INTEGER,
                is_pinned INTEGER, archived INTEGER, rollout_path TEXT, source TEXT, thread_source TEXT,
                thread_section_id TEXT, first_user_message TEXT);
            CREATE TABLE thread_sections (id TEXT, name TEXT)
            """)
        func add(_ id: String, name: String = "", recency: Int, pinned: Int = 0, source: String = "vscode",
                 rollout: String = "/nowhere") {
            run("""
                INSERT INTO threads VALUES ('\(id)', '/w/shop', '\(name)', 'first line', 'hi', \(recency),
                    \(pinned), 0, '\(rollout)', '\(source)', 'user', NULL, '')
                """)
        }
        add(ids[0], recency: 1000, pinned: 1)
        add(ids[1], name: "Named", recency: 3000, rollout: transcript.path)
        add(ids[2], recency: 2000)
        add(ids[3], recency: 4000, source: #"{"subagent":{}}"#)
        add("not-an-id", recency: 5000)
        run("INSERT INTO thread_sections VALUES ('s', 'Pinned')")
        run("UPDATE threads SET thread_section_id = 's' WHERE id = '\(ids[0])'")
        run("UPDATE threads SET is_pinned = 0")

        let catalog = CodexCatalog(home: root, logs: root.appendingPathComponent("logs"))
        #expect(await catalog.projects().map(\.path) == ["/w/shop"])
        // A project made in the app is offered before it has any chat.
        run("""
            CREATE TABLE projects (id TEXT, name TEXT, updated_at_ms INTEGER);
            CREATE TABLE project_roots (project_id TEXT, position INTEGER, path TEXT);
            INSERT INTO projects VALUES ('p', 'My Shop', 9000);
            INSERT INTO project_roots VALUES ('p', 0, '/w/empty')
            """)
        let projects = await catalog.projects()
        #expect(projects.map(\.name) == ["My Shop", "shop"])
        #expect(projects.map(\.sessionCount) == [0, 3])
        let sessions = await catalog.sessions(of: "/w/shop")
        #expect(sessions.map(\.id) == [ids[0], ids[1], ids[2]])
        #expect(sessions.map(\.title) == ["first line", "Named", "first line"])
        #expect(sessions.first?.desktopURL?.absoluteString == "codex://threads/\(ids[0])")
        #expect(await catalog.busySessionIDs() == [ids[1]])
        let task = UUID()
        run("UPDATE threads SET first_user_message = 'Làm task\n[macpulse-task:\(task)]' WHERE id = '\(ids[2])'")
        #expect(await catalog.taskChats() == [ids[2]: task])
    }

    @Test("A turn is running until it completes or is stopped")
    func turns() {
        func data(_ kinds: [String]) -> Data {
            Data(kinds.map { #"{"type":"event_msg","payload":{"type":"\#($0)"}}"# }.joined(separator: "\n").utf8)
        }
        #expect(CodexCatalog.isWorking(data(["task_started", "token_count"])))
        #expect(!CodexCatalog.isWorking(data(["task_started", "task_complete", "token_count"])))
        #expect(!CodexCatalog.isWorking(data(["task_started", "turn_aborted"])))
        #expect(!CodexCatalog.isWorking(data([])))
    }

    @Test("A completed turn says when it ended")
    func finished() {
        let line = #"{"timestamp":"2026-01-02T03:04:05.000Z","type":"event_msg","payload":{"type":"task_complete"}}"#
        #expect(CodexCatalog.turnEnd(Data(line.utf8)) == .finished(Date(timeIntervalSince1970: 1_767_323_045)))
    }

    @Test("Reads the chat on screen from the app's log")
    func focus() {
        let id = UUID().uuidString.lowercased()
        let line = "2026-12-25T12:18:49.915Z info IAB_LIFECYCLE received browser sidebar owner sync conversationId="
        #expect(CodexCatalog.focus(in: line + id + " originWebContentsId=1\nother")?.id == id)
        #expect(CodexCatalog.focus(in: line + id + " x\n" + line + "null x") == nil)
    }

    @Test("Each app remembers its own project and open chat")
    func projects() throws {
        var list = DevProjectList()
        list.add(URL(fileURLWithPath: "/w/shop"))
        let id = try #require(list.selectedID)
        list.setChatProject("/a", app: .claude, for: id)
        list.setChatProject("/b", app: .codex, for: id)
        list.setActiveChat("1", app: .claude, of: id)
        list.setActiveChat("2", app: .codex, of: id)
        #expect(list.projects[0].chatProject(for: .claude) == "/a")
        #expect(list.projects[0].chatProject(for: .codex) == "/b")
        #expect(list.activeChat(app: .claude, of: id) == "1" && list.activeChat(app: .codex, of: id) == "2")
        // A closed tab keeps its chats; forgetting the project drops them.
        list.remove(id)
        #expect(list.activeChat(app: .codex, of: id) == "2")
        list.forget(id)
        #expect(list.activeChats?.isEmpty ?? true)
        #expect(ChatApp.codex.newChatURL(folder: "/w/a+b")?.absoluteString == "codex://threads/new?path=/w/a%2Bb")
    }

    @Test("A question with no answer yet leaves the chat waiting")
    func questions() {
        let started = #"{"type":"event_msg","payload":{"type":"task_started"}}"#
        let done = #"{"type":"event_msg","timestamp":"2026-01-01T00:00:00.000Z","payload":{"type":"task_complete"}}"#
        func call(_ name: String) -> String {
            #"{"type":"response_item","payload":{"type":"function_call","name":"\#(name)","call_id":"call_1"}}"#
        }
        let output = #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"call_1"}}"#
        let reply = #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<send_user_message_question_reply>\ncall_1"}]}}"#
        func end(_ lines: [String]) -> CodexCatalog.TurnEnd {
            CodexCatalog.turnEnd(Data(lines.joined(separator: "\n").utf8))
        }
        let async = call("request_user_input_async")
        #expect(end([started, async, output]) == .waiting)
        #expect(end([started, async, output, done]) == .waiting)
        #expect(end([started, async, output, reply]) == .working)
        #expect(end([started, call("request_user_input")]) == .waiting)
        #expect(end([started, call("request_user_input"), output]) == .working)
        // A later turn has moved past it.
        #expect(end([started, async, output, done, started]) == .working)
    }

}
