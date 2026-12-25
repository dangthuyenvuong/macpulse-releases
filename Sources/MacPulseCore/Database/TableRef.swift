import Foundation

/// A table opened as an editor tab. Its `path` stands where a file's path would.
public struct TableRef: Hashable, Sendable {
    public static let scheme = "db://"

    public var connectionID: UUID
    public var database: String
    public var schema: String
    public var table: String

    public init(connectionID: UUID, database: String, schema: String, table: String) {
        self.connectionID = connectionID
        self.database = database
        self.schema = schema
        self.table = table
    }

    public var path: String {
        let parts = [database, schema, table].map {
            $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0
        }
        return Self.scheme + ([connectionID.uuidString] + parts).joined(separator: "/")
    }

    public init?(path: String) {
        guard path.hasPrefix(Self.scheme) else { return nil }
        let parts = path.dropFirst(Self.scheme.count)
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).removingPercentEncoding ?? String($0) }
        guard parts.count == 4, let id = UUID(uuidString: parts[0]) else { return nil }
        self.init(connectionID: id, database: parts[1], schema: parts[2], table: parts[3])
    }
}
