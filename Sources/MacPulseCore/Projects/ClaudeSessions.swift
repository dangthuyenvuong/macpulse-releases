import Foundation

/// Reads Claude Code's chats: the transcripts under `~/.claude/projects`, with the
/// titles the desktop app keeps for them. Nothing is ever written. Both formats
/// are Claude's own, so anything unexpected is skipped.
public actor ClaudeCatalog: ChatCatalog {
    public static let maxSessions = 200

    private let transcripts: URL
    private let desktop: URL
    private let live: URL
    /// Parsed transcripts, kept until their file changes.
    private var cache: [URL: (date: Date, head: Head)] = [:]

    /// When each desktop record was last on screen, kept until its file changes.
    private var focusCache: [URL: (date: Date, id: String?, focused: Double)] = [:]

    /// Parsed desktop records, kept until their file changes.
    private var recordCache: [URL: (date: Date, id: String, session: DesktopSession)] = [:]

    private struct Head {
        var directory: String?
        var title: String?
        var task: UUID?
    }

    private struct File {
        let id: String
        let url: URL
        let date: Date
    }

    private struct DesktopSession {
        var title: String?
        var origin: String?
        var date: Date?
        var isPinned: Bool
        var isArchived: Bool
        var priorIDs: [String]
        var directory: String?
        var finished: Date?
        var focused: Date?
        var isNamedByUser = false
    }

    public init(transcripts: URL, desktop: URL, live: URL) {
        self.transcripts = transcripts
        self.desktop = desktop
        self.live = live
    }

    public static func standard() -> ClaudeCatalog {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ClaudeCatalog(
            transcripts: home.appendingPathComponent(".claude/projects"),
            desktop: home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions"),
            live: home.appendingPathComponent(".claude/sessions")
        )
    }

    /// The project a folder's chats belong to; nil for throwaway folders.
    static func projectPath(of directory: String) -> String? {
        let path = directory.range(of: "/.claude/worktrees/").map { String(directory[..<$0.lowerBound]) }
            ?? directory
        let isThrowaway = path.contains("/scratch-workspaces/")
            || ["/tmp", "/private/tmp"].contains { path == $0 || path.hasPrefix($0 + "/") }
        return isThrowaway ? nil : path
    }

    /// Most recently used first.
    public func projects() -> [ChatProject] {
        var found: [String: (count: Int, date: Date)] = [:]
        for (_, project, files) in index(desktopSessions()) {
            for file in files {
                let old = found[project] ?? (0, .distantPast)
                found[project] = (old.count + 1, max(old.date, file.date))
            }
        }
        return found.map { ChatProject(path: $0.key, sessionCount: $0.value.count, lastActivity: $0.value.date) }
            .sorted { $0.lastActivity > $1.lastActivity }
    }

    /// The chats of one project, ordered as the desktop app does: pinned ones
    /// first, each group most recently used first.
    public func sessions(of path: String, pins: [String: Bool] = [:]) -> [ChatSession] {
        let known = desktopSessions()
        // A chat that was continued under a new id is listed once.
        let replaced = Set(known.values.flatMap(\.priorIDs))
        func isPinned(_ id: String) -> Bool { pins[id] ?? known[id]?.isPinned ?? false }
        func rank(_ id: String) -> Int { isPinned(id) ? 0 : 1 }
        let files = index(known).filter { $0.project == path }.flatMap(\.files)
            .filter { !replaced.contains($0.id) }
            // Pinned first, so an old pinned chat is not cut off.
            .sorted { (rank($0.id), $1.date) < (rank($1.id), $0.date) }
            .prefix(Self.maxSessions)
        return files.compactMap { file in
            let head = head(of: file)
            let app = known[file.id]
            guard let directory = head.directory, let title = app?.title ?? head.title else { return nil }
            return ChatSession(
                id: file.id,
                title: title,
                directory: directory,
                // Its own time where there is one: opening a chat can touch the file.
                lastActivity: app?.date ?? file.date,
                isPinned: isPinned(file.id),
                isPinnedInApp: app?.isPinned ?? false,
                isArchived: app?.isArchived ?? false,
                isNamedByUser: app?.isNamedByUser ?? false
            )
        }
        .sorted { (rank($0.id), $1.lastActivity) < (rank($1.id), $0.lastActivity) }
    }

    /// The chats the AI is working on right now. Claude Code keeps one record
    /// per running process, named after its PID.
    public func busySessionIDs() -> Set<String> {
        Set(running().filter { !$0.value.isWaiting }.keys)
    }

    /// A chat a background job holds, which the desktop app will not open until
    /// the job is stopped.
    public struct BackgroundJob: Equatable, Sendable {
        public let id: String
        public let isBusy: Bool
        public let isWaiting: Bool
        /// Its Remote Control id, when it has one.
        public var remoteID: String? = nil

        /// The desktop app shows a session by this while the job goes on. Only a
        /// real id goes into the link.
        public var liveURL: URL? {
            guard let remoteID, remoteID.wholeMatch(of: /session_[A-Za-z0-9]+/) != nil else { return nil }
            return URL(string: "claude://code/\(remoteID)")
        }
    }

    public func backgroundJob(of sessionID: String) -> BackgroundJob? {
        records().first { $0["sessionId"] as? String == sessionID && $0["kind"] as? String == "bg" }
            .flatMap { record in
                (record["jobId"] as? String).map {
                    BackgroundJob(
                        id: $0, isBusy: record["status"] as? String == "busy",
                        isWaiting: record["status"] as? String == "waiting",
                        remoteID: record["bridgeSessionId"] as? String
                    )
                }
            }
    }

    /// The records of the processes still running.
    private func records() -> [[String: Any]] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: live, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        var result: [[String: Any]] = []
        for url in urls.filter({ $0.pathExtension == "json" }).prefix(500) {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 100_000,
                  let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  // A process that crashed leaves its record behind.
                  let pid = (object["pid"] as? Int).flatMap(pid_t.init(exactly:)), pid > 0,
                  kill(pid, 0) == 0 || errno == EPERM
            else { continue }
            result.append(object)
        }
        return result
    }

    /// Each chat that is working, or waiting for an answer, with the folder its
    /// process runs in.
    private func running() -> [String: (directory: String, isWaiting: Bool)] {
        var result: [String: (directory: String, isWaiting: Bool)] = [:]
        for object in records() {
            guard let status = object["status"] as? String, status == "busy" || status == "waiting",
                  let id = object["sessionId"] as? String
            else { continue }
            result[id] = (object["cwd"] as? String ?? "", status == "waiting")
        }
        return result
    }

    /// Background chats that finished a turn: the desktop app has no record of them.
    private func finishedInBackground() -> [String: (directory: String, date: Date)] {
        var result: [String: (directory: String, date: Date)] = [:]
        for object in records() where object["kind"] as? String == "bg" && object["status"] as? String == "idle" {
            guard let id = object["sessionId"] as? String, let date = object["statusUpdatedAt"] as? Double
            else { continue }
            result[id] = (object["cwd"] as? String ?? "", Date(timeIntervalSince1970: date / 1000))
        }
        return result
    }

    /// Only a chat the desktop app has a record of can be told apart as unread:
    /// it says when the last turn ended and when the chat was last brought up.
    public func activity() -> [ChatActivity] {
        let known = desktopSessions()
        let live = running()
        let background = finishedInBackground()
        let replaced = Set(known.values.flatMap(\.priorIDs))
        // A record can outlive its transcript, and such a chat is not listed.
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: transcripts, includingPropertiesForKeys: nil
        )) ?? []
        let listed = Set(folders.prefix(500).flatMap { files(in: $0).map(\.id) })
        return listed.subtracting(replaced).compactMap { id in
            let record = known[id]
            let state = live[id]
            let finished = record?.finished ?? background[id]?.date
            guard record?.isArchived != true, state != nil || finished != nil,
                  let directory = record?.origin ?? record?.directory ?? state?.directory ?? background[id]?.directory,
                  let project = Self.projectPath(of: directory)
            else { return nil }
            return ChatActivity(
                id: id, project: project, isBusy: state?.isWaiting == false,
                finishedAt: state == nil ? finished : nil, seenAt: record?.focused,
                isWaiting: state?.isWaiting == true
            )
        }
        .sorted { $0.id < $1.id }
    }

    /// The task named in the first message of each recently used chat that has one.
    public func taskChats() -> [String: UUID] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: transcripts, includingPropertiesForKeys: nil
        )) ?? []
        let recent = folders.prefix(500).flatMap { files(in: $0) }
            .filter { Date().timeIntervalSince($0.date) < ChatActivity.unreadLifetime }
            .sorted { $0.date > $1.date }
            .prefix(Self.maxSessions)
        var result: [String: UUID] = [:]
        for file in recent { result[file.id] = head(of: file).task }
        return result
    }

    public func firstMessage(of id: String) -> String? {
        guard UUID(uuidString: id) != nil else { return nil }
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: transcripts, includingPropertiesForKeys: nil
        )) ?? []
        let file = folders.prefix(500).lazy.map { $0.appendingPathComponent("\(id).jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let file, let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // Enough for a first message with pictures in it.
        let data = (try? handle.read(upToCount: 8_000_000)) ?? Data()
        for line in data.split(separator: 0x0A) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["type"] as? String == "user", object["isMeta"] as? Bool != true,
                  object["isCompactSummary"] as? Bool != true
            else { continue }
            let content = (object["message"] as? [String: Any])?["content"]
            let parts = (content as? String).map { [$0] }
                ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
            if let text = FirstMessage.text(of: parts) { return text }
        }
        return nil
    }

    /// The chat the desktop app showed last, which is the open one, and when it
    /// was brought up.
    public func focusedSession() -> (id: String, date: Date)? {
        let enumerator = FileManager.default.enumerator(
            at: desktop, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )
        var seen = 0
        var best: (id: String, focused: Double)?
        while let url = enumerator?.nextObject() as? URL, seen < 5_000 {
            seen += 1
            var url = url
            // Read afresh: a URL remembers what it was told before.
            url.removeAllCachedResourceValues()
            guard url.pathExtension == "json", url.lastPathComponent.hasPrefix("local_"),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, size <= 5_000_000,
                  let date = values.contentModificationDate
            else { continue }
            if focusCache[url]?.date != date {
                let object = (try? Data(contentsOf: url))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                focusCache[url] = (date, object?["cliSessionId"] as? String,
                                   object?["lastFocusedAt"] as? Double ?? 0)
            }
            guard let record = focusCache[url], let id = record.id, record.focused > (best?.focused ?? 0)
            else { continue }
            best = (id, record.focused)
        }
        return best.map { ($0.id, Date(timeIntervalSince1970: $0.focused / 1000)) }
    }

    // MARK: - Files

    /// Each transcript under the project it belongs to.
    private func index(_ known: [String: DesktopSession]) -> [(folder: URL, project: String, files: [File])] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: transcripts, includingPropertiesForKeys: nil
        )) ?? []
        var result: [(folder: URL, project: String, files: [File])] = []
        for folder in folders.prefix(500) {
            let files = files(in: folder)
            // One folder holds the chats started in one directory.
            var directory: String?
            for file in files.sorted(by: { $0.date > $1.date }).prefix(5) where directory == nil {
                directory = head(of: file).directory
            }
            var grouped: [String: [File]] = [:]
            for file in files {
                // The desktop app knows the repository behind a worktree elsewhere.
                guard let from = known[file.id]?.origin ?? directory,
                      let project = Self.projectPath(of: from)
                else { continue }
                grouped[project, default: []].append(file)
            }
            result += grouped.map { (folder, $0.key, $0.value) }
        }
        return result
    }

    private func files(in folder: URL) -> [File] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return urls.compactMap { url in
            // Resuming types the id into a shell, so only a real id will do.
            let id = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "jsonl", UUID(uuidString: id) != nil,
                  let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                      .contentModificationDate
            else { return nil }
            return File(id: id, url: url, date: date)
        }
    }

    private func head(of file: File) -> Head {
        if let cached = cache[file.url], cached.date == file.date { return cached.head }
        var head = Head()
        var named: String?
        var suggested: String?
        var asked: String?
        if let handle = try? FileHandle(forReadingFrom: file.url) {
            defer { try? handle.close() }
            // The start has the folder and first message, the end the latest title.
            var data = (try? handle.read(upToCount: 256_000)) ?? Data()
            if let size = try? handle.seekToEnd(), size > 256_000 {
                try? handle.seek(toOffset: max(256_000, size - 64_000))
                data.append(0x0A)
                data.append((try? handle.readToEnd()) ?? Data())
            }
            for line in data.split(separator: 0x0A) {
                guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
                else { continue }
                if head.directory == nil { head.directory = object["cwd"] as? String }
                switch object["type"] as? String {
                case "custom-title": named = object["customTitle"] as? String ?? named
                case "ai-title": suggested = object["aiTitle"] as? String ?? suggested
                case "summary": suggested = object["summary"] as? String ?? suggested
                case "user" where asked == nil && object["isMeta"] as? Bool != true:
                    asked = Self.text(of: object)
                default: break
                }
            }
        }
        head.title = (named ?? suggested ?? asked.map(TaskPrompt.title)).flatMap(Self.oneLine)
        head.task = asked.flatMap(TaskPrompt.taskID)
        cache[file.url] = (file.date, head)
        return head
    }

    private static func text(of message: [String: Any]) -> String? {
        let content = (message["message"] as? [String: Any])?["content"]
        let text = content as? String
            ?? (content as? [[String: Any]])?.lazy.compactMap { $0["text"] as? String }
                .first { !$0.hasPrefix("<") }
        // Slash commands and reminders are stored as tags, not something typed.
        return text.flatMap { $0.hasPrefix("<") ? nil : $0 }
    }

    private static func oneLine(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(80))
    }

    /// The desktop app's records, keyed by the transcript they are about.
    private func desktopSessions() -> [String: DesktopSession] {
        var result: [String: DesktopSession] = [:]
        let enumerator = FileManager.default.enumerator(
            at: desktop, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )
        var seen = 0
        while let url = enumerator?.nextObject() as? URL, seen < 5_000 {
            seen += 1
            guard url.pathExtension == "json", url.lastPathComponent.hasPrefix("local_"),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, size <= 5_000_000,
                  let modified = values.contentModificationDate
            else { continue }
            if let cached = recordCache[url], cached.date == modified {
                result[cached.id] = cached.session
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = object["cliSessionId"] as? String
            else { continue }
            func date(_ key: String) -> Date? {
                (object[key] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            }
            let session = DesktopSession(
                title: (object["title"] as? String).flatMap(Self.oneLine),
                origin: object["originCwd"] as? String,
                date: date("lastActivityAt"),
                // "Starred" in the record is what the app shows as pinned.
                isPinned: object["isStarred"] as? Bool ?? false,
                isArchived: object["isArchived"] as? Bool ?? false,
                priorIDs: object["priorCliSessionIds"] as? [String] ?? [],
                directory: object["cwd"] as? String,
                finished: date("lastTurnEdgeAt"),
                focused: date("lastFocusedAt"),
                isNamedByUser: object["titleSource"] as? String == "user"
            )
            recordCache[url] = (modified, id, session)
            result[id] = session
        }
        return result
    }
}
