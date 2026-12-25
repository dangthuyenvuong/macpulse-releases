import Foundation

/// A folder Claude Code has chats for.
public struct ClaudeProject: Identifiable, Hashable, Sendable {
    public let path: String
    public let sessionCount: Int
    public let lastActivity: Date

    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }

    /// Starts a new Code chat for a folder in the Claude desktop app.
    public static func newChatURL(folder: String) -> URL? {
        // Everything else is escaped: the app would read a bare "+" as a space.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        return folder.addingPercentEncoding(withAllowedCharacters: plain)
            .flatMap { URL(string: "claude://code/new?folder=\($0)") }
    }
}

/// One chat that `claude --resume` can open again.
public struct ClaudeSession: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    /// Where it has to be resumed from.
    public let directory: String
    public let lastActivity: Date
    public let isPinned: Bool
    /// What the desktop app says, which a pin made elsewhere may differ from.
    public let isPinnedInApp: Bool
    public let isArchived: Bool

    public init(
        id: String, title: String, directory: String, lastActivity: Date,
        isPinned: Bool, isPinnedInApp: Bool? = nil, isArchived: Bool
    ) {
        self.id = id
        self.title = title
        self.directory = directory
        self.lastActivity = lastActivity
        self.isPinned = isPinned
        self.isPinnedInApp = isPinnedInApp ?? isPinned
        self.isArchived = isArchived
    }

    /// Shows this chat in the Claude desktop app, which adds it there first if it
    /// was made in a terminal. The link is Claude's own and undocumented.
    public var desktopURL: URL? {
        // Only a real id goes into the link.
        UUID(uuidString: id) == nil ? nil : URL(string: "claude://resume?session=\(id)")
    }
}

/// Reads Claude Code's chats: the transcripts under `~/.claude/projects`, with the
/// titles the desktop app keeps for them. Nothing is ever written. Both formats
/// are Claude's own, so anything unexpected is skipped.
public actor ClaudeCatalog {
    public static let maxSessions = 200

    private let transcripts: URL
    private let desktop: URL
    private let live: URL
    /// Parsed transcripts, kept until their file changes.
    private var cache: [URL: (date: Date, head: Head)] = [:]

    /// When each desktop record was last on screen, kept until its file changes.
    private var focusCache: [URL: (date: Date, id: String?, focused: Double)] = [:]

    private struct Head {
        var directory: String?
        var title: String?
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
    public func projects() -> [ClaudeProject] {
        var found: [String: (count: Int, date: Date)] = [:]
        for (_, project, files) in index(desktopSessions()) {
            for file in files {
                let old = found[project] ?? (0, .distantPast)
                found[project] = (old.count + 1, max(old.date, file.date))
            }
        }
        return found.map { ClaudeProject(path: $0.key, sessionCount: $0.value.count, lastActivity: $0.value.date) }
            .sorted { $0.lastActivity > $1.lastActivity }
    }

    /// The chats of one project, ordered as the desktop app does: pinned ones
    /// first, each group most recently used first.
    public func sessions(of path: String, pins: [String: Bool] = [:]) -> [ClaudeSession] {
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
            return ClaudeSession(
                id: file.id,
                title: title,
                directory: directory,
                // Its own time where there is one: opening a chat can touch the file.
                lastActivity: app?.date ?? file.date,
                isPinned: isPinned(file.id),
                isPinnedInApp: app?.isPinned ?? false,
                isArchived: app?.isArchived ?? false
            )
        }
        .sorted { (rank($0.id), $1.lastActivity) < (rank($1.id), $0.lastActivity) }
    }

    /// The chats the AI is working on right now. Claude Code keeps one record
    /// per running process, named after its PID.
    public func busySessionIDs() -> Set<String> {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: live, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        var result: Set<String> = []
        for url in urls.filter({ $0.pathExtension == "json" }).prefix(500) {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 100_000,
                  let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["status"] as? String == "busy",
                  let id = object["sessionId"] as? String,
                  // A process that crashed leaves its record behind.
                  let pid = (object["pid"] as? Int).flatMap(pid_t.init(exactly:)), pid > 0,
                  kill(pid, 0) == 0 || errno == EPERM
            else { continue }
            result.insert(id)
        }
        return result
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
        head.title = (named ?? suggested ?? asked).flatMap(Self.oneLine)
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
            at: desktop, includingPropertiesForKeys: [.fileSizeKey]
        )
        var seen = 0
        while let url = enumerator?.nextObject() as? URL, seen < 5_000 {
            seen += 1
            guard url.pathExtension == "json", url.lastPathComponent.hasPrefix("local_"),
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 5_000_000,
                  let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = object["cliSessionId"] as? String
            else { continue }
            let milliseconds = object["lastActivityAt"] as? Double
            result[id] = DesktopSession(
                title: (object["title"] as? String).flatMap(Self.oneLine),
                origin: object["originCwd"] as? String,
                date: milliseconds.map { Date(timeIntervalSince1970: $0 / 1000) },
                // "Starred" in the record is what the app shows as pinned.
                isPinned: object["isStarred"] as? Bool ?? false,
                isArchived: object["isArchived"] as? Bool ?? false,
                priorIDs: object["priorCliSessionIds"] as? [String] ?? []
            )
        }
        return result
    }
}
