import Foundation

/// Cells edited and rows deleted in a table, not yet written to the database.
/// Rows are named by their primary key, so changes survive a reload.
public struct TableChanges: Equatable, Sendable {
    public typealias Key = [String]

    public private(set) var edits: [Key: [String: String?]] = [:]
    public private(set) var deletions: Set<Key> = []

    public init() {}

    public var isEmpty: Bool { edits.isEmpty && deletions.isEmpty }
    /// Rows that saving would change.
    public var rowCount: Int { deletions.union(edits.keys).count }

    public func value(_ column: String, of key: Key) -> String?? {
        edits[key]?[column]
    }

    /// Setting a cell back to what it was drops the edit.
    public mutating func set(_ value: String?, column: String, of key: Key, original: String?) {
        var row = edits[key] ?? [:]
        if value == original {
            row.removeValue(forKey: column)
        } else {
            row.updateValue(value, forKey: column)
        }
        edits[key] = row.isEmpty ? nil : row
    }

    public mutating func delete(_ key: Key) {
        deletions.insert(key)
    }

    /// One statement per row, each meant to change exactly that row.
    public func statements(schema: String, table: String, keyColumns: [String]) -> [String] {
        guard !keyColumns.isEmpty else { return [] }
        let target = "\(Self.identifier(schema)).\(Self.identifier(table))"
        func condition(_ key: Key) -> String {
            zip(keyColumns, key).map { "\(Self.identifier($0)) = \(Self.literal($1))" }
                .joined(separator: " AND ")
        }
        let updates = edits.filter { !deletions.contains($0.key) }
            .sorted { $0.key.lexicographicallyPrecedes($1.key) }
            .map { key, columns in
                let values = columns.sorted { $0.key < $1.key }
                    .map { "\(Self.identifier($0.key)) = \(Self.literal($0.value))" }
                return "UPDATE \(target) SET \(values.joined(separator: ", ")) WHERE \(condition(key))"
            }
        let removals = deletions.sorted { $0.lexicographicallyPrecedes($1) }
            .map { "DELETE FROM \(target) WHERE \(condition($0))" }
        return removals + updates
    }

    public static func identifier(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// An E'…' string reads the same whatever the server's escaping settings,
    /// and takes the type of the column it meets.
    public static func literal(_ value: String?) -> String {
        guard let value else { return "NULL" }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "''")
        return "E'\(escaped)'"
    }
}
