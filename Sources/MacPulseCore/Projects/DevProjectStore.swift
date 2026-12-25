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
    /// Chats pinned or unpinned here, where that differs from the Claude app.
    public var chatPins: [String: Bool]?
    /// The chat last open in each project, keyed by the project's id.
    public var activeChats: [String: String]?

    public init(projects: [DevProject] = [], selectedID: UUID? = nil) {
        self.projects = projects
        self.selectedID = selectedID
    }

    /// Adds the folder, or selects the existing entry if it is already listed.
    public mutating func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let existing = projects.first(where: { $0.path == path }) {
            selectedID = existing.id
            return
        }
        let project = DevProject(path: path)
        projects.append(project)
        selectedID = project.id
    }

    /// Points an entry at another path, keeping its identity and what is open in it.
    public mutating func move(_ id: UUID, to url: URL) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        var moved = DevProject(id: id, path: url.standardizedFileURL.path)
        moved.claudeProject = projects[index].claudeProject
        moved.codexProject = projects[index].codexProject
        projects[index] = moved
    }

    public mutating func setChatProject(_ path: String?, app: ChatApp, for id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        switch app {
        case .claude: projects[index].claudeProject = path
        case .codex: projects[index].codexProject = path
        }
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

    /// Removes the entry only. Selection moves to the neighbouring tab.
    public mutating func remove(_ id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        projects.remove(at: index)
        for app in ChatApp.allCases { activeChats?[Self.chatKey(app, id)] = nil }
        if selectedID == id {
            selectedID = projects.isEmpty ? nil : projects[min(index, projects.count - 1)].id
        }
    }
}

/// Persists the list as JSON. It lives in Application Support rather than Caches
/// because macOS may purge Caches, and the list must only shrink when the user removes a tab.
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
