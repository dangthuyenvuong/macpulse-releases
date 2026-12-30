import Foundation

/// A desktop app with coding chats that Projects can list and dock.
public enum ChatApp: String, CaseIterable, Sendable {
    case claude, codex

    /// What the view in Projects is called.
    public var title: String { self == .claude ? "Claude Code" : "ChatGPT" }
    /// What the app itself is called.
    public var appName: String { self == .claude ? "Claude" : "ChatGPT" }
    /// The ChatGPT app is the former Codex app and kept its identifier.
    public var bundleID: String { self == .claude ? "com.anthropic.claudefordesktop" : "com.openai.codex" }

    /// Starts a new chat for a folder in the desktop app. A prompt is only filled
    /// in: the user sends it.
    public func newChatURL(folder: String, prompt: String? = nil) -> URL? {
        // Everything else is escaped: the app would read a bare "+" as a space.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        let base = self == .claude ? "claude://code/new?folder=" : "codex://threads/new?path="
        let text = prompt.flatMap { $0.addingPercentEncoding(withAllowedCharacters: plain) }
        let extra = text.map { (self == .claude ? "&q=" : "&prompt=") + $0 } ?? ""
        return folder.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: base + $0 + extra) }
    }

    /// Shows a chat in the desktop app. Only a real id goes into the link.
    public func chatURL(id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return URL(string: self == .claude ? "claude://resume?session=\(id)" : "codex://threads/\(id)")
    }
}

/// A folder an app has chats for.
public struct ChatProject: Identifiable, Hashable, Sendable {
    public let path: String
    public let sessionCount: Int
    public let lastActivity: Date
    /// What the app calls it, where it has projects with names of their own.
    public var title: String? = nil

    public var id: String { path }
    public var name: String { title ?? URL(fileURLWithPath: path).lastPathComponent }
}

/// One chat that can be opened again, in its app or in a terminal.
public struct ChatSession: Identifiable, Hashable, Sendable {
    public let app: ChatApp
    public let id: String
    public let title: String
    /// Where it has to be resumed from.
    public let directory: String
    public let lastActivity: Date
    public let isPinned: Bool
    /// What the desktop app says, which a pin made elsewhere may differ from.
    public let isPinnedInApp: Bool
    public let isArchived: Bool
    /// The user named it in the app, rather than the app itself.
    public let isNamedByUser: Bool

    public init(
        app: ChatApp = .claude, id: String, title: String, directory: String, lastActivity: Date,
        isPinned: Bool, isPinnedInApp: Bool? = nil, isArchived: Bool, isNamedByUser: Bool = false
    ) {
        self.app = app
        self.id = id
        self.title = title
        self.directory = directory
        self.lastActivity = lastActivity
        self.isPinned = isPinned
        self.isPinnedInApp = isPinnedInApp ?? isPinned
        self.isArchived = isArchived
        self.isNamedByUser = isNamedByUser
    }

    /// The link is the app's own.
    public var desktopURL: URL? { app.chatURL(id: id) }
}

/// Reads one app's chats. Nothing is ever written.
public protocol ChatCatalog: Sendable {
    /// Most recently used first.
    func projects() async -> [ChatProject]
    /// Pinned first, each group most recently used first.
    func sessions(of path: String, pins: [String: Bool]) async -> [ChatSession]
    /// The chats the AI is working on right now.
    func busySessionIDs() async -> Set<String>
    /// The chats working or lately finished, of every project.
    func activity() async -> [ChatActivity]
    /// The task named in the first message of each recently used chat that has one.
    func taskChats() async -> [String: UUID]
    /// What the user first wrote in a chat, for a task made of it.
    func firstMessage(of id: String) async -> String?
    /// The chat the desktop app showed last, and when it was brought up.
    func focusedSession() async -> (id: String, date: Date)?
}

/// A first message as the user would know it, without what the apps add.
enum FirstMessage {
    static let maxLength = 20_000
    private static let added = ["<system-reminder>", "<command-", "<local-command", "<ide_", "[Request interrupted"]

    static func text(of parts: [String]) -> String? {
        let typed = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { part in !added.contains(where: part.hasPrefix) }
            .joined(separator: "\n\n")
            // Pasted text is the user's; only the tags around it are not.
            .replacing(/<\/?pasted_content[^>\n]*>/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? nil : String(typed.prefix(maxLength))
    }
}
