import CoreGraphics
import Foundation

/// What the window showed last time, so the next launch can bring it back.
/// The list of projects itself lives in `DevProjectStore`.
public struct AppState: Codable, Equatable, Sendable {
    public struct Table: Codable, Equatable, Sendable {
        public var sortColumn: String
        public var sortAscending: Bool
        public var expandedGroups: Set<String>

        public init(sortColumn: String, sortAscending: Bool, expandedGroups: Set<String>) {
            self.sortColumn = sortColumn
            self.sortAscending = sortAscending
            self.expandedGroups = expandedGroups
        }
    }

    public struct Activity: Codable, Equatable, Sendable {
        public var tab: String?
        public var search = ""
        public var memoryTable: Table?
        public var cpuTable: Table?

        public init() {}
    }

    public struct Cleanup: Codable, Equatable, Sendable {
        public var screen: String
        public var category: String?

        public init(screen: String, category: String? = nil) {
            self.screen = screen
            self.category = category
        }
    }

    public struct Skills: Codable, Equatable, Sendable {
        public var providerID: String?
        public var extraProviderIDs: Set<String> = []
        public var section: String?
        public var search = ""
        public var skillID: String?
        public var configID: String?
        public var projectPath: String?
        /// Unsaved editor text, and the file contents it was edited from.
        public var draft: String?
        public var draftBase: String?

        public init() {}
    }

    public struct Terminal: Codable, Equatable, Sendable {
        public var number: Int
        public var directory: String
        public var output: String
        /// Set for a terminal that ran a task.
        public var title: String?
        /// The name the user gave it.
        public var name: String?

        public init(number: Int, directory: String, output: String, title: String? = nil, name: String? = nil) {
            self.name = name
            self.title = title
            self.number = number
            self.directory = directory
            self.output = output
        }
    }

    public struct Terminals: Codable, Equatable, Sendable {
        public var sessions: [Terminal]
        public var activeIndex: Int?
        public var isVisible: Bool
        public var nextNumber: Int
        /// The shown tab and panel, counting task terminals. Optional so that
        /// older state still loads.
        public var activeNumber: Int?
        public var showsPanel: Bool?
        /// Names of running terminals, keyed by their UUID string.
        public var names: [String: String]?
        /// The Claude Code chat each running terminal resumed, keyed like `names`.
        public var claudeSessions: [String: String]?
        /// Flutter terminals by host UUID, and whether the CLI advertised hot reload.
        public var flutterSessions: [String: Bool]?
        public var flutterRestartReady: Set<String>?

        public init(sessions: [Terminal], activeIndex: Int?, isVisible: Bool, nextNumber: Int) {
            self.sessions = sessions
            self.activeIndex = activeIndex
            self.isVisible = isVisible
            self.nextNumber = nextNumber
        }
    }

    /// Editor text that has not been saved to its file.
    public struct Draft: Codable, Equatable, Sendable {
        public var text: String
        /// The file contents it was edited from, so saving can tell that the
        /// file has changed since.
        public var base: String

        public init(text: String, base: String) {
            self.text = text
            self.base = base
        }
    }

    public struct Project: Codable, Equatable, Sendable {
        public var expanded: Set<String> = []
        public var openFile: String?
        public var tabs: EditorTabs?
        public var selection: String?
        /// Which view the left column showed.
        public var sidebarMode: String?
        public var terminals: Terminals?
        /// Keyed by file path. Optional so that older state still loads.
        public var drafts: [String: Draft]?
        /// Unfinished commit messages, keyed by repository root.
        public var commitMessages: [String: String]?
        /// The tasks picked for the next commit, keyed by repository root.
        public var commitTaskIDs: [String: [UUID]]?
        /// Open rows of the database tree.
        public var databaseExpanded: [String]?
        /// Where tables were dragged to, by diagram and then table.
        public var diagrams: [String: [String: CGPoint]]?

        public init() {}
    }

    public var section: String?
    public var activity: Activity?
    public var cleanup: Cleanup?
    public var skills: Skills?
    /// Keyed by the project's UUID string.
    public var projects: [String: Project] = [:]
    /// The page each pinned website was on, keyed by its UUID string.
    public var websitePages: [String: URL]?
    /// The space-erp server boards are linked from, when not the usual one.

    public init() {}
}

/// Stored as JSON readable only by the user, because it holds terminal output.
public struct AppStateStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = AppStateStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacPulse/state.json")
    }

    /// A missing or unreadable file only means starting fresh. An unreadable
    /// one is set aside first, because it may hold unsaved text.
    public func load() -> AppState {
        guard let data = try? Data(contentsOf: fileURL) else { return AppState() }
        if let state = try? JSONDecoder().decode(AppState.self, from: data) {
            return state
        }
        let backup = fileURL.appendingPathExtension("bak")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: fileURL, to: backup)
        return AppState()
    }

    public func save(_ state: AppState) throws {
        let manager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        // Restrict the temporary file before it takes the real one's place.
        let temporary = directory.appendingPathComponent(".\(fileURL.lastPathComponent).tmp")
        guard manager.createFile(
            atPath: temporary.path,
            contents: try JSONEncoder().encode(state),
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(temporary.path, fileURL.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

public enum TerminalTranscript {
    /// The tail of a terminal's text, without the blank rows below the cursor.
    public static func trimmed(_ text: String, maxLines: Int = 1000, maxCharacters: Int = 100_000) -> String {
        var lines = text.replacingOccurrences(of: "\0", with: " ")
            .split(separator: "\n", omittingEmptySubsequences: false)
        while let last = lines.last, last.allSatisfy(\.isWhitespace) {
            lines.removeLast()
        }
        return String(lines.suffix(maxLines).joined(separator: "\n").suffix(maxCharacters))
    }
}
