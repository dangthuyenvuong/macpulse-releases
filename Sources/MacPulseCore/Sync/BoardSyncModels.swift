import Foundation

// The shapes of docs/space-erp-sync.md, and what each machine remembers about a
// linked board.

/// `.macpulse/boards/<board>/link.json`. It travels with the project, so whoever
/// can read it can edit the board.
public struct BoardLink: Codable, Equatable, Sendable {
    public var server: URL
    public var key: String
    public var projectKey: String?
    /// The board's id on the server.
    public var boardID: String
    public var name: String

    public static let defaultServer = URL(string: "https://erp.spacedev.vn")!

    public init(server: URL, key: String, boardID: String, name: String) {
        self.server = server
        self.key = key
        self.boardID = boardID
        self.name = name
    }

    public init(server: URL = Self.defaultServer, projectKey: String, board: UUID) {
        self.init(server: server, key: "", boardID: board.uuidString.lowercased(), name: "")
        self.projectKey = projectKey
    }

    /// The key is only sent encrypted, or to this computer.
    public static func allows(_ server: URL) -> Bool {
        guard let host = server.host(), !host.isEmpty, server.user() == nil else { return false }
        return server.scheme == "https"
            || (server.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
    }

    /// A link that came with a project to another server is used only after a yes.
    public var isDefaultServer: Bool {
        server.scheme == "https" && server.host() == Self.defaultServer.host()
    }
}

public enum SyncID {
    /// The id used here for something the server names. Old data has 24-hex ids,
    /// which always map to the same UUID, on every machine.
    public static func local(_ server: String) -> UUID {
        if let id = UUID(uuidString: server) { return id }
        var bytes: [UInt8] = []
        for seed: UInt64 in [0xcbf2_9ce4_8422_2325, 0x6c62_272e_07bb_0142] {
            var hash = seed
            for byte in "space-erp:\(server)".utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
            }
            withUnsafeBytes(of: hash.bigEndian) { bytes.append(contentsOf: $0) }
        }
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

/// The synced part of a task.
public struct SyncFields: Codable, Equatable, Sendable {
    public var title: String
    public var markdown: String
    public var columnId: String
    public var priority: String
    public var progress: Int
    public var archived: Bool
    public var checklist: [WorkCard.ChecklistItem]?

    public init(title: String, markdown: String, columnId: String, priority: String, progress: Int, archived: Bool, checklist: [WorkCard.ChecklistItem]? = nil) {
        self.title = title
        self.markdown = markdown
        self.columnId = columnId
        self.priority = priority
        self.progress = progress
        self.archived = archived
        self.checklist = checklist
    }
}

public struct SyncTask: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var markdown: String
    public var columnId: String
    public var priority: String
    public var progress: Int
    public var archived: Bool
    public var checklist: [WorkCard.ChecklistItem]?
    public var version: String

    public init(id: String, fields: SyncFields, version: String) {
        self.id = id
        title = fields.title
        markdown = fields.markdown
        columnId = fields.columnId
        priority = fields.priority
        progress = fields.progress
        archived = fields.archived
        checklist = fields.checklist
        self.version = version
    }

    public var fields: SyncFields {
        SyncFields(
            title: title, markdown: markdown, columnId: columnId,
            priority: priority, progress: progress, archived: archived, checklist: checklist
        )
    }
}

public struct SyncSnapshot: Codable, Sendable {
    public struct Board: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var instructions: String?
        public var deleted: Bool?
        public init(id: String, name: String, instructions: String? = nil, deleted: Bool? = nil) {
            self.id = id
            self.name = name
            self.instructions = instructions
            self.deleted = deleted
        }
    }

    public struct Column: Codable, Sendable {
        public var id: String
        public var title: String
        public var autoComplete: Bool
        public init(id: String, title: String, autoComplete: Bool = false) {
            self.id = id
            self.title = title
            self.autoComplete = autoComplete
        }
    }

    public var board: Board
    public var columns: [Column]
    public var tasks: [SyncTask]
    /// The server takes column changes. Older ones leave this out.
    public var editableColumns: Bool?

    public init(board: Board, columns: [Column], tasks: [SyncTask], editableColumns: Bool? = nil) {
        self.board = board
        self.columns = columns
        self.tasks = tasks
        self.editableColumns = editableColumns
    }
}

/// What this machine last agreed on with the server. It tells which side changed.
/// Kept beside the projects list, never in the project: git must not move it.
public struct SyncState: Codable, Equatable, Sendable {
    public struct Card: Codable, Equatable, Sendable {
        public var serverID: String
        public var version: String
        /// The card as it was here when both sides agreed.
        public var fields: SyncFields

        public init(serverID: String, version: String, fields: SyncFields) {
            self.serverID = serverID
            self.version = version
            self.fields = fields
        }
    }

    public struct Column: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
    }

    public var server: URL
    public var boardID: String
    public var projectKey: String?
    public var metadata: SyncSnapshot.Board?
    /// The server's columns in order. Nil until agreed, and for a server whose
    /// columns are edited on the web only.
    public var columns: [Column]?
    /// By the card's local id.
    public var cards: [String: Card] = [:]
    /// Server task ids in order, by server column id.
    public var order: [String: [String]] = [:]
    public var uploadedImages: Set<String> = []

    public init(server: URL, boardID: String) {
        self.server = server
        self.boardID = boardID
    }
}
