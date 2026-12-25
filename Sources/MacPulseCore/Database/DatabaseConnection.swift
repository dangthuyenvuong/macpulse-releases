import Foundation

/// A database a project can connect to. The password is never part of it.
public struct DatabaseConnection: Codable, Equatable, Identifiable, Sendable {
    public enum Authentication: String, Codable, CaseIterable, Sendable {
        case password, none
    }

    /// As libpq names them: only `verifyFull` checks the server's certificate.
    public enum SSLMode: String, Codable, CaseIterable, Sendable {
        case disable, prefer, require
        case verifyFull = "verify-full"
    }

    public var id: UUID
    public var projectID: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var database: String
    public var showAllDatabases: Bool
    public var authentication: Authentication
    public var username: String
    public var savePassword: Bool
    public var sslMode: SSLMode

    public init(
        id: UUID = UUID(), projectID: UUID, name: String = "", host: String = "localhost",
        port: Int = 5432, database: String = "postgres", showAllDatabases: Bool = false,
        authentication: Authentication = .password, username: String = "postgres",
        savePassword: Bool = true, sslMode: SSLMode = .prefer
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.host = host
        self.port = port
        self.database = database
        self.showAllDatabases = showAllDatabases
        self.authentication = authentication
        self.username = username
        self.savePassword = savePassword
        self.sslMode = sslMode
    }

    public var displayName: String {
        name.isEmpty ? "\(database)@\(host)" : name
    }
}

/// The address of a PostgreSQL server, as typed in the URL field.
public struct PostgresURL: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var database: String
    public var username: String?
    public var password: String?
    public var sslMode: DatabaseConnection.SSLMode?

    /// Accepts `jdbc:postgresql://`, `postgresql://` and `postgres://`.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("jdbc:") { text.removeFirst(5) }
        guard let parts = URLComponents(string: text),
              ["postgresql", "postgres"].contains(parts.scheme?.lowercased()),
              let host = parts.host, !host.isEmpty
        else { return nil }
        let port = parts.port ?? 5432
        guard (1...65535).contains(port) else { return nil }
        let query = Dictionary(
            (parts.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { _, last in last }
        )
        self.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        self.port = port
        let path = String(parts.path.drop(while: { $0 == "/" }))
        database = path.isEmpty ? "postgres" : path
        username = parts.user ?? query["user"]
        password = parts.password ?? query["password"]
        sslMode = query["sslmode"].flatMap(DatabaseConnection.SSLMode.init)
    }

    /// The address without its password, for editing a saved connection.
    public static func string(_ connection: DatabaseConnection) -> String {
        var parts = URLComponents()
        parts.scheme = "postgresql"
        parts.host = connection.host.contains(":") ? "[\(connection.host)]" : connection.host
        parts.port = connection.port
        parts.user = connection.username
        parts.path = "/" + connection.database
        if connection.sslMode != .prefer {
            parts.queryItems = [URLQueryItem(name: "sslmode", value: connection.sslMode.rawValue)]
        }
        return parts.string ?? ""
    }

    public static func jdbc(host: String, port: Int, database: String) -> String {
        let host = host.contains(":") ? "[\(host)]" : host
        let database = database.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? database
        return "jdbc:postgresql://\(host):\(port)/\(database)"
    }
}

/// The saved connections, readable only by the user.
public struct DatabaseStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Throws for a file that exists but cannot be read, so it is not overwritten.
    public func load() throws -> [DatabaseConnection] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        return try JSONDecoder().decode([DatabaseConnection].self, from: Data(contentsOf: fileURL))
    }

    public func save(_ connections: [DatabaseConnection]) throws {
        let manager = FileManager.default
        try manager.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(connections).write(to: fileURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
