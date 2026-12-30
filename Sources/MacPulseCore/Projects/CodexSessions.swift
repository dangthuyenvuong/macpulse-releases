import Foundation
import SQLite3

/// Reads the chats of the ChatGPT desktop app and the Codex CLI: the thread
/// index in `~/.codex/state_<n>.sqlite`, the turn events in each thread's
/// transcript, and the app's log for the chat on screen. All of them are
/// OpenAI's own formats, so anything unexpected is skipped, and nothing is
/// ever written.
public actor CodexCatalog: ChatCatalog {
    public static let maxSessions = 200
    /// A turn that has written nothing for this long was abandoned.
    static let turnTimeout: TimeInterval = 30 * 60
    private static let tail = 256_000

    private let home: URL
    private let logs: URL
    /// What each log file last said was on screen, kept until it changes.
    private var focusCache: [URL: (date: Date, focus: (id: String, date: Date)?)] = [:]

    /// How each transcript ends, kept until it changes.
    private var endCache: [String: (date: Date, end: TurnEnd)] = [:]

    enum TurnEnd: Equatable {
        case working
        /// Asked the user something that is not answered.
        case waiting
        case finished(Date)
        /// Stopped by the user, or nothing to tell.
        case other
    }

    private struct Thread {
        let id: String
        let directory: String
        let title: String
        let date: Date
        let isPinned: Bool
        let isArchived: Bool
        let transcript: String
    }

    public init(home: URL, logs: URL) {
        self.home = home
        self.logs = logs
    }

    public static func standard() -> CodexCatalog {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return CodexCatalog(
            home: home.appendingPathComponent(".codex"),
            logs: home.appendingPathComponent("Library/Logs/com.openai.codex")
        )
    }

    /// The folders of the app's own projects, with or without chats yet, and any
    /// other folder that has chats.
    public func projects() -> [ChatProject] {
        var found: [String: (count: Int, date: Date, title: String?)] = [:]
        for root in projectRoots() {
            found[root.path] = (0, max(root.date, found[root.path]?.date ?? .distantPast), root.title)
        }
        var paths: [String: String?] = [:]
        for thread in threads() {
            let path = paths[thread.directory] ?? Self.projectPath(of: thread.directory)
            paths[thread.directory] = path
            guard let path else { continue }
            let old = found[path] ?? (0, .distantPast, nil)
            found[path] = (old.count + 1, max(old.date, thread.date), old.title)
        }
        return found.map {
            ChatProject(path: $0.key, sessionCount: $0.value.count, lastActivity: $0.value.date, title: $0.value.title)
        }
        .sorted { $0.lastActivity > $1.lastActivity }
    }

    public func sessions(of path: String, pins: [String: Bool] = [:]) -> [ChatSession] {
        var paths: [String: String?] = [:]
        let chats = threads().compactMap { thread -> ChatSession? in
            let project = paths[thread.directory] ?? Self.projectPath(of: thread.directory)
            paths[thread.directory] = project
            guard project == path else { return nil }
            return ChatSession(
                app: .codex, id: thread.id, title: thread.title, directory: thread.directory,
                lastActivity: thread.date, isPinned: pins[thread.id] ?? thread.isPinned,
                isPinnedInApp: thread.isPinned, isArchived: thread.isArchived
            )
        }
        // Pinned first, so an old pinned chat is not cut off.
        return Array(chats.sorted {
            ($0.isPinned ? 0 : 1, $1.lastActivity) < ($1.isPinned ? 0 : 1, $0.lastActivity)
        }.prefix(Self.maxSessions))
    }

    public func taskChats() -> [String: UUID] {
        let query = """
            SELECT id, substr(first_user_message, instr(first_user_message, '[macpulse-task:'), 60)
            FROM threads
            WHERE instr(first_user_message, '[macpulse-task:') > 0 AND source NOT LIKE '{%'
              AND COALESCE(thread_source, '') NOT IN ('subagent', 'guardian_review')
            ORDER BY recency_at_ms DESC LIMIT 200
            """
        let found = rows(query) { row in
            let id = Self.text(row, 0)
            return TaskPrompt.taskID(in: Self.text(row, 1))
                .flatMap { task in UUID(uuidString: id).map { _ in (id, task) } }
        }
        return Dictionary(found.compactMap { $0 }) { first, _ in first }
    }

    public func firstMessage(of id: String) -> String? {
        // Only a real id goes into the query.
        guard UUID(uuidString: id) != nil else { return nil }
        let query = "SELECT substr(first_user_message, 1, \(FirstMessage.maxLength)) FROM threads WHERE id = '\(id)'"
        return rows(query) { FirstMessage.text(of: [Self.text($0, 0)]) }.first
    }

    public func busySessionIDs() -> Set<String> {
        let earliest = Date().addingTimeInterval(-Self.turnTimeout)
        var result: Set<String> = []
        // Only the latest used can be running.
        for thread in threads().prefix(40) {
            var url = URL(fileURLWithPath: thread.transcript)
            url.removeAllCachedResourceValues()
            // Old transcripts are compressed, and gone under their first name.
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                      .contentModificationDate,
                  date > earliest, Self.isWorking(Self.end(of: url))
            else { continue }
            result.insert(thread.id)
        }
        return result
    }

    public func activity() -> [ChatActivity] {
        let now = Date()
        var paths: [String: String?] = [:]
        // Only the latest used can have something new.
        return threads().prefix(40).compactMap { thread in
            var url = URL(fileURLWithPath: thread.transcript)
            url.removeAllCachedResourceValues()
            guard !thread.isArchived,
                  let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                      .contentModificationDate,
                  now.timeIntervalSince(date) < ChatActivity.unreadLifetime
            else { return nil }
            if endCache[thread.transcript]?.date != date {
                endCache[thread.transcript] = (date, Self.turnEnd(Self.end(of: url)))
            }
            let project = paths[thread.directory] ?? Self.projectPath(of: thread.directory)
            paths[thread.directory] = project
            guard let project, let end = endCache[thread.transcript]?.end else { return nil }
            switch end {
            case .working:
                guard now.timeIntervalSince(date) < Self.turnTimeout else { return nil }
                return ChatActivity(id: thread.id, project: project, isBusy: true, finishedAt: nil)
            case .waiting:
                return ChatActivity(id: thread.id, project: project, isBusy: false, finishedAt: nil, isWaiting: true)
            case .finished(let finished):
                return ChatActivity(id: thread.id, project: project, isBusy: false, finishedAt: finished)
            case .other:
                return nil
            }
        }
    }

    /// Whether the last turn in a transcript's end is still going.
    static func isWorking(_ data: Data) -> Bool {
        turnEnd(data) == .working
    }

    static func turnEnd(_ data: Data) -> TurnEnd {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var ended: TurnEnd?
        // What came after a question and can answer it.
        var outputs: Set<String> = []
        var replies: [String] = []
        for line in data.split(separator: 0x0A).reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let payload = object["payload"] as? [String: Any],
                  let kind = payload["type"] as? String
            else { continue }
            if object["type"] as? String == "response_item" {
                let call = payload["call_id"] as? String
                switch kind {
                case "function_call_output":
                    if let call { outputs.insert(call) }
                case "message" where payload["role"] as? String == "user":
                    replies += (payload["content"] as? [[String: Any]] ?? [])
                        .compactMap { $0["text"] as? String }
                        .filter { $0.hasPrefix("<send_user_message_question_reply>") }
                case "function_call":
                    guard let call else { continue }
                    // The plain form holds the turn until its output; the async
                    // one is accepted at once and answered by a later message.
                    switch payload["name"] as? String {
                    case "request_user_input" where !outputs.contains(call):
                        return .waiting
                    case "request_user_input_async" where !replies.contains(where: { $0.contains(call) }):
                        return .waiting
                    default: continue
                    }
                default: continue
                }
                continue
            }
            guard object["type"] as? String == "event_msg" else { continue }
            switch kind {
            case "task_started": return ended ?? .working
            case "task_complete":
                // A question asked during the turn can still be open.
                if ended == nil {
                    let date = (object["timestamp"] as? String).flatMap { try? format.parse($0) }
                    ended = date.map(TurnEnd.finished) ?? .other
                }
            case "turn_aborted": return ended ?? .other
            default: continue
            }
        }
        // A long turn has pushed its start out of what was read.
        return ended ?? (data.count >= tail ? .working : .other)
    }

    public func focusedSession() -> (id: String, date: Date)? {
        var best: (id: String, date: Date)?
        // The logs are in a folder for each day, so the last few are enough.
        for day in dayFolders().prefix(5) {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: day, includingPropertiesForKeys: [.contentModificationDateKey]
            )) ?? []
            for var url in urls.prefix(200) where url.pathExtension == "log" {
                url.removeAllCachedResourceValues()
                guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate
                else { continue }
                if focusCache[url]?.date != date {
                    let found = Self.focus(in: String(decoding: Self.end(of: url), as: UTF8.self))
                    // Later lines can push the last one out of what is read.
                    focusCache[url] = (date, found ?? focusCache[url]?.focus)
                }
                if let focus = focusCache[url]?.focus, focus.date > (best?.date ?? .distantPast) {
                    best = focus
                }
            }
            if best != nil { break }
        }
        return best
    }

    /// The app writes this line each time another chat is brought on screen.
    static func focus(in log: String) -> (id: String, date: Date)? {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        for line in log.split(separator: "\n").reversed()
        where line.contains("browser sidebar owner sync") {
            guard let field = line.range(of: "conversationId=") else { continue }
            let id = String(line[field.upperBound...].prefix { $0 != " " })
            // A new chat has no id yet, and the one before it is not on screen.
            guard UUID(uuidString: id) != nil,
                  let date = try? format.parse(String(line.prefix { $0 != " " }))
            else { return nil }
            return (id, date)
        }
        return nil
    }

    /// The project a folder's chats belong to; nil for throwaway folders. A
    /// worktree the app made belongs to its repository.
    static func projectPath(of directory: String) -> String? {
        if directory.contains("/.codex/worktrees/"),
           let link = try? String(contentsOfFile: directory + "/.git", encoding: .utf8),
           link.hasPrefix("gitdir: "),
           let end = link.range(of: "/.git/worktrees/") {
            return ClaudeCatalog.projectPath(of: String(link[link.index(link.startIndex, offsetBy: 8)..<end.lowerBound]))
        }
        return ClaudeCatalog.projectPath(of: directory)
    }

    // MARK: - Files

    private static func end(of url: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(tail) ? size - UInt64(tail) : 0)
        return (try? handle.readToEnd()) ?? Data()
    }

    private func dayFolders() -> [URL] {
        func children(_ url: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .filter { Int($0.lastPathComponent) != nil }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        var days: [URL] = []
        for year in children(logs).prefix(2) {
            for month in children(year).prefix(2) { days += children(month) }
        }
        return days
    }

    /// The number in the name is the version of its layout; the highest is used.
    private var database: URL? {
        let urls = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url -> (Int, URL)? in
            let name = url.lastPathComponent
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"),
                  let version = Int(name.dropFirst(6).dropLast(7))
            else { return nil }
            return (version, url)
        }.max { $0.0 < $1.0 }?.1
    }

    /// Runs a query on the thread index, opened for reading only. A table or
    /// column that is not there gives no rows.
    private func rows<Row>(_ query: String, read: (OpaquePointer) -> Row?) -> [Row] {
        guard let database else { return [] }
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(handle, 200)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        var result: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let row = read(statement) { result.append(row) }
        }
        return result
    }

    private static func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    private static func date(_ statement: OpaquePointer, _ column: Int32) -> Date {
        Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, column)) / 1000)
    }

    /// Each folder of each project made in the app.
    private func projectRoots() -> [(path: String, title: String, date: Date)] {
        let query = """
            SELECT r.path, p.name, p.updated_at_ms,
                   (SELECT COUNT(*) FROM project_roots o WHERE o.project_id = p.id)
            FROM project_roots r JOIN projects p ON p.id = r.project_id
            ORDER BY p.updated_at_ms, r.position LIMIT 500
            """
        return rows(query) { row in
            let path = Self.text(row, 0)
            let name = Self.text(row, 1)
            guard path.hasPrefix("/"), !name.isEmpty else { return nil }
            // A project with several folders says which one this is.
            let folder = URL(fileURLWithPath: path).lastPathComponent
            let title = sqlite3_column_int(row, 3) > 1 ? "\(name) · \(folder)" : name
            return (path, title, Self.date(row, 2))
        }
    }

    /// The chats a person started, latest used first: not those of subagents.
    private func threads() -> [Thread] {
        let query = """
            SELECT id, cwd, substr(COALESCE(NULLIF(name, ''), NULLIF(title, ''), preview), 1, 400),
                   recency_at_ms,
                   -- Pinned by the flag, or by being put in the app's section for that.
                   is_pinned OR COALESCE(thread_section_id IN
                       (SELECT id FROM thread_sections WHERE name = 'Pinned'), 0),
                   archived, rollout_path
            FROM threads
            WHERE preview <> '' AND source NOT LIKE '{%'
              AND COALESCE(thread_source, '') NOT IN ('subagent', 'guardian_review')
            ORDER BY recency_at_ms DESC LIMIT 5000
            """
        return rows(query) { row in
            let id = Self.text(row, 0)
            let title = TaskPrompt.title(Self.text(row, 2)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // The id goes into links and a shell.
            guard UUID(uuidString: id) != nil, !title.isEmpty else { return nil }
            return Thread(
                id: id, directory: Self.text(row, 1), title: String(title.prefix(80)),
                date: Self.date(row, 3),
                isPinned: sqlite3_column_int(row, 4) != 0,
                isArchived: sqlite3_column_int(row, 5) != 0,
                transcript: Self.text(row, 6)
            )
        }
    }
}
