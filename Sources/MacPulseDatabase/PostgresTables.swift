import Foundation
import MacPulseCore
import PostgresNIO

public struct TableColumn: Equatable, Sendable {
    public var name: String
    public var type: String
    public var isNullable: Bool
    public var defaultValue: String
    public var isPrimaryKey: Bool

    public init(
        name: String, type: String = "", isNullable: Bool = true, defaultValue: String = "",
        isPrimaryKey: Bool = false
    ) {
        self.name = name
        self.type = type
        self.isNullable = isNullable
        self.defaultValue = defaultValue
        self.isPrimaryKey = isPrimaryKey
    }
}

public struct ForeignKey: Equatable, Sendable {
    public var name: String
    public var schema: String
    public var table: String
    public var columns: [String]
    public var referencedSchema: String
    public var referencedTable: String
    public var referencedColumns: [String]
}

public struct TableStructure: Equatable, Sendable {
    public struct Index: Equatable, Sendable {
        public var name: String
        public var definition: String
    }

    /// A table on the other end of a foreign key.
    public struct Neighbor: Equatable, Sendable {
        public var schema: String
        public var table: String
        public var columns: [TableColumn]
    }

    public var columns: [TableColumn]
    public var indexes: [Index]
    /// Keys of this table and keys pointing at it.
    public var foreignKeys: [ForeignKey]
    public var neighbors: [Neighbor]
}

public struct TablePage: Equatable, Sendable {
    public var columns: [TableColumn]
    public var rows: [[String?]]
    public var hasMore: Bool

    public init(columns: [TableColumn], rows: [[String?]], hasMore: Bool) {
        self.columns = columns
        self.rows = rows
        self.hasMore = hasMore
    }
}

extension PostgresBrowser {
    /// Longer values are cut, so one huge cell cannot fill memory.
    public static let cellLimit = 2000

    /// Rows of a table. `filter` is what follows WHERE, as the user typed it:
    /// it runs in a read-only transaction, and only as a single statement.
    public static func rows(
        _ connection: DatabaseConnection, password: String?, database: String,
        schema: String, table: String, filter: String = "", offset: Int = 0, limit: Int = 200
    ) async throws -> TablePage {
        try await withConnection(connection, password: password, database: database) { session in
            try await session.query("BEGIN READ ONLY", logger: logger)
            try await session.query("SET LOCAL statement_timeout = '30s'", logger: logger)
            let columns = try await columns(session, schema: schema, table: table)
            guard !columns.isEmpty else { return TablePage(columns: [], rows: [], hasMore: false) }

            let selected = columns.map { "left(\(quoted($0.name))::text, \(cellLimit))" }
            var sql = "SELECT \(selected.joined(separator: ", ")) FROM \(quoted(schema)).\(quoted(table))"
            let condition = filter.trimmingCharacters(in: .whitespacesAndNewlines)
            // On its own lines, so a trailing comment cannot swallow the rest.
            if !condition.isEmpty { sql += " WHERE (\n\(condition)\n)" }
            // Without an order, pages may repeat or skip rows.
            let key = columns.filter(\.isPrimaryKey).map { quoted($0.name) }
            if !key.isEmpty { sql += " ORDER BY \(key.joined(separator: ", "))" }
            sql += " LIMIT \(max(1, limit) + 1) OFFSET \(max(0, offset))"

            var rows: [[String?]] = []
            for try await row in try await session.query(PostgresQuery(unsafeSQL: sql), logger: logger) {
                rows.append(try row.map { try $0.decode(String?.self) })
            }
            let hasMore = rows.count > limit
            return TablePage(columns: columns, rows: Array(rows.prefix(limit)), hasMore: hasMore)
        }
    }

    public static func structure(
        _ connection: DatabaseConnection, password: String?, database: String,
        schema: String, table: String
    ) async throws -> TableStructure {
        try await withConnection(connection, password: password, database: database) { session in
            let columns = try await columns(session, schema: schema, table: table)

            var indexes: [TableStructure.Index] = []
            let indexRows = try await session.query("""
                SELECT indexname::text, indexdef FROM pg_indexes
                WHERE schemaname = \(schema) AND tablename = \(table) ORDER BY 1
                """, logger: logger)
            for try await (name, definition) in indexRows.decode((String, String).self) {
                indexes.append(.init(name: name, definition: definition))
            }

            var keys: [ForeignKey] = []
            let keyRows = try await session.query("""
                SELECT con.conname::text, sn.nspname::text, s.relname::text,
                    ARRAY(SELECT a.attname::text FROM unnest(con.conkey) WITH ORDINALITY k(n, i)
                        JOIN pg_attribute a ON a.attrelid = con.conrelid AND a.attnum = k.n ORDER BY k.i),
                    tn.nspname::text, t.relname::text,
                    ARRAY(SELECT a.attname::text FROM unnest(con.confkey) WITH ORDINALITY k(n, i)
                        JOIN pg_attribute a ON a.attrelid = con.confrelid AND a.attnum = k.n ORDER BY k.i)
                FROM pg_constraint con
                JOIN pg_class s ON s.oid = con.conrelid JOIN pg_namespace sn ON sn.oid = s.relnamespace
                JOIN pg_class t ON t.oid = con.confrelid JOIN pg_namespace tn ON tn.oid = t.relnamespace
                WHERE con.contype = 'f' AND ((sn.nspname = \(schema) AND s.relname = \(table))
                    OR (tn.nspname = \(schema) AND t.relname = \(table)))
                ORDER BY 1 LIMIT 100
                """, logger: logger)
            for try await row in keyRows.decode(
                (String, String, String, [String], String, String, [String]).self
            ) {
                keys.append(ForeignKey(
                    name: row.0, schema: row.1, table: row.2, columns: row.3,
                    referencedSchema: row.4, referencedTable: row.5, referencedColumns: row.6
                ))
            }

            var neighbors: [TableStructure.Neighbor] = []
            var seen: Set<[String]> = [[schema, table]]
            for key in keys {
                for other in [[key.schema, key.table], [key.referencedSchema, key.referencedTable]]
                where neighbors.count < 12 && seen.insert(other).inserted {
                    neighbors.append(.init(
                        schema: other[0], table: other[1],
                        columns: try await self.columns(session, schema: other[0], table: other[1])
                    ))
                }
            }
            return TableStructure(columns: columns, indexes: indexes, foreignKeys: keys, neighbors: neighbors)
        }
    }

    private static func columns(
        _ session: PostgresConnection, schema: String, table: String
    ) async throws -> [TableColumn] {
        let rows = try await session.query("""
            SELECT a.attname::text, format_type(a.atttypid, a.atttypmod), NOT a.attnotnull,
                COALESCE(pg_get_expr(d.adbin, d.adrelid), ''),
                COALESCE(a.attnum = ANY(i.indkey), false)
            FROM pg_attribute a
            JOIN pg_class c ON c.oid = a.attrelid
            JOIN pg_namespace n ON n.oid = c.relnamespace
            LEFT JOIN pg_attrdef d ON d.adrelid = c.oid AND d.adnum = a.attnum
            LEFT JOIN pg_index i ON i.indrelid = c.oid AND i.indisprimary
            WHERE n.nspname = \(schema) AND c.relname = \(table) AND a.attnum > 0 AND NOT a.attisdropped
            ORDER BY a.attnum
            """, logger: logger)
        var columns: [TableColumn] = []
        for try await row in rows.decode((String, String, Bool, String, Bool).self) {
            columns.append(TableColumn(
                name: row.0, type: row.1, isNullable: row.2, defaultValue: row.3, isPrimaryKey: row.4
            ))
        }
        return columns
    }

    private static func quoted(_ identifier: String) -> String {
        "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
