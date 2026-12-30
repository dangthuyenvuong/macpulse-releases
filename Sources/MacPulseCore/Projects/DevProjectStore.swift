import Foundation

/// A folder or VS Code workspace file the user pinned in the Projects screen. Only
/// the reference is stored; nothing is modified or removed by adding or removing it.
public struct DevProject: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let path: String
    /// The Claude Code project folder whose chats are shown here.
    public var claudeProject: String?
    /// The folder whose ChatGPT chats are shown here.
    public var codexProject: String?
    /// The Compose files the user picked for the Docker view.
    public var composeFiles: [String]?

    public init(id: UUID = UUID(), path: String) {
        self.id = id
        self.path = path
    }

    public func chatProject(for app: ChatApp) -> String? {
        app == .claude ? claudeProject : codexProject
    }

    public var isWorkspace: Bool { VSCodeWorkspace.isWorkspaceFile(path) }

    public var name: String {
        let url = URL(fileURLWithPath: path)
        return isWorkspace ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: !isWorkspace) }

    /// The roots to show. A workspace file is read each time, so edits to it count.
    public func loadFolders() throws -> [WorkspaceFolder] {
        isWorkspace ? try VSCodeWorkspace.folders(at: path) : [WorkspaceFolder(path: path)]
    }
}

public struct DevProjectList: Codable, Equatable, Sendable {
    public var projects: [DevProject]
    public var selectedID: UUID?
    /// Projects whose tab was closed, newest first, kept so they can be reopened.
    public var closed: [DevProject]?
    /// Chats pinned or unpinned here, where that differs from the Claude app.
    public var chatPins: [String: Bool]?
    /// The chat last open in each project, keyed by the project's id.
    public var activeChats: [String: String]?
    /// Up to when each finished chat was seen here.
    public var chatSeen: [String: Date]?
    /// When that began to be noted; what finished earlier is not unread.
    public var chatSeenSince: Date?
    /// When each chat was marked done here.
    public var chatDone: [String: Date]?
    /// Names given to chats here.
    public var chatNames: [String: String]?
    /// The task each chat handed over here was started for.
    public var taskChatNames: [String: String]?

    public init(projects: [DevProject] = [], selectedID: UUID? = nil) {
        self.projects = projects
        self.selectedID = selectedID
    }

    public var closedProjects: [DevProject] { closed ?? [] }

    /// Every project that was ever opened and not forgotten: the tabs first.
    public var known: [DevProject] { projects + closedProjects }

    /// Adds the folder, or selects the existing tab if it is already open. A closed
    /// project comes back as the entry it was.
    public mutating func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let existing = projects.first(where: { $0.path == path }) {
            selectedID = existing.id
            return
        }
        let project = closedProjects.first { $0.path == path } ?? DevProject(path: path)
        dropClosed { $0.path == path }
        projects.append(project)
        selectedID = project.id
    }

    /// Points an entry at another path, keeping its identity and what is open in it.
    public mutating func move(_ id: UUID, to url: URL) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        var moved = DevProject(id: id, path: url.standardizedFileURL.path)
        moved.claudeProject = projects[index].claudeProject
        moved.codexProject = projects[index].codexProject
        moved.composeFiles = projects[index].composeFiles
        projects[index] = moved
    }

    public mutating func setChatProject(_ path: String?, app: ChatApp, for id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        switch app {
        case .claude: projects[index].claudeProject = path
        case .codex: projects[index].codexProject = path
        }
    }

    public mutating func addComposeFiles(_ files: [String], to id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let old = projects[index].composeFiles ?? []
        let new = files.filter { !old.contains($0) }
        projects[index].composeFiles = old.isEmpty && new.isEmpty ? nil : old + new
    }

    public mutating func removeComposeFile(_ file: String, from id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let rest = (projects[index].composeFiles ?? []).filter { $0 != file }
        projects[index].composeFiles = rest.isEmpty ? nil : rest
    }

    public func activeChat(app: ChatApp, of id: UUID) -> String? {
        activeChats?[Self.chatKey(app, id)]
    }

    public mutating func setActiveChat(_ chat: String, app: ChatApp, of id: UUID) {
        activeChats = (activeChats ?? [:]).merging([Self.chatKey(app, id): chat]) { $1 }
    }

    /// Claude's keys stay as they were saved before there were other apps.
    private static func chatKey(_ app: ChatApp, _ id: UUID) -> String {
        app == .claude ? id.uuidString : "\(app.rawValue):\(id.uuidString)"
    }

    /// `appValue` is what the Claude app says; agreeing with it needs no record.
    public mutating func setChatPinned(_ pinned: Bool, id: String, appValue: Bool) {
        var pins = chatPins ?? [:]
        pins[id] = pinned == appValue ? nil : pinned
        chatPins = pins.isEmpty ? nil : pins
    }

    /// A chat that went on after being marked done is open again.
    public func isChatDone(_ id: String, lastActivity: Date) -> Bool {
        chatDone?[id].map { lastActivity <= $0 } ?? false
    }

    public mutating func setChatDone(_ done: Bool, id: String, now: Date = Date()) {
        var marks = chatDone ?? [:]
        marks[id] = done ? now : nil
        chatDone = marks.isEmpty ? nil : marks
    }

    public func isUnread(_ chat: ChatActivity, app: ChatApp, now: Date = Date()) -> Bool {
        // Claude says itself when a chat was last brought up.
        chat.isUnread(seen: chatSeen?[chat.id], since: app == .claude ? nil : chatSeenSince, now: now)
    }

    public mutating func markChatSeen(_ id: String, upTo date: Date, now: Date = Date()) {
        var seen = (chatSeen ?? [:]).filter { now.timeIntervalSince($0.value) < ChatActivity.unreadLifetime }
        seen[id] = date
        chatSeen = seen
    }

    /// A name given here, else one given in the app, else the task's, else the
    /// app's own.
    public func title(of chat: ChatSession) -> String {
        chatNames?[chat.id] ?? (chat.isNamedByUser ? nil : taskChatNames?[chat.id]) ?? chat.title
    }

    /// An empty name gives the chat back the one it would have had.
    public mutating func setChatName(_ name: String?, id: String) {
        var names = chatNames ?? [:]
        names[id] = name.flatMap(Self.chatName)
        chatNames = names.isEmpty ? nil : names
    }

    /// Set once, when the chat is linked: renaming the task later leaves it.
    public mutating func setTaskChatName(_ title: String, id: String) {
        guard taskChatNames?[id] == nil, let name = Self.chatName(title) else { return }
        taskChatNames = (taskChatNames ?? [:]).merging([id: name]) { $1 }
    }

    private static func chatName(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(80))
    }

    /// Moves a tab to a position in the row.
    public mutating func reorder(_ id: UUID, to index: Int) {
        guard let current = projects.firstIndex(where: { $0.id == id }) else { return }
        let project = projects.remove(at: current)
        projects.insert(project, at: min(max(index, 0), projects.count))
    }

    /// Closes the tab but remembers the project. Selection moves to the neighbour.
    public mutating func remove(_ id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let project = projects.remove(at: index)
        closed = [project] + closedProjects.filter { $0.path != project.path }
        if selectedID == id {
            selectedID = projects.isEmpty ? nil : projects[min(index, projects.count - 1)].id
        }
    }

    /// Drops a closed project for good. An open tab is left alone.
    public mutating func forget(_ id: UUID) {
        guard closedProjects.contains(where: { $0.id == id }) else { return }
        dropClosed { $0.id == id }
        for app in ChatApp.allCases { activeChats?[Self.chatKey(app, id)] = nil }
    }

    private mutating func dropClosed(where matches: (DevProject) -> Bool) {
        let rest = closedProjects.filter { !matches($0) }
        closed = rest.isEmpty ? nil : rest
    }
}

/// Persists the list as JSON. It lives in Application Support rather than Caches
/// because macOS may purge Caches, and the list must only shrink when the user forgets a project.
public struct DevProjectStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = DevProjectStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacPulse/projects.json")
    }

    /// A missing file is an empty list. An unreadable or corrupt file throws, so
    /// the caller can avoid overwriting it.
    public func load() throws -> DevProjectList {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return DevProjectList()
        }
        return try JSONDecoder().decode(DevProjectList.self, from: Data(contentsOf: fileURL))
    }

    public func save(_ list: DevProjectList) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(list).write(to: fileURL, options: .atomic)
    }
}
