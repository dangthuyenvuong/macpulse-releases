import Foundation
import MacPulseCore
import NIOConcurrencyHelpers
import NIOCore
import PostgresNIO

/// What one statement of a script did.
public struct StatementResult: Equatable, Sendable {
    public var statement: String
    /// The server's word for it, such as `SELECT` or `INSERT`.
    public var command: String
    /// Rows returned or changed, when the server says.
    public var count: Int?
    public var columns: [String]
    public var rows: [[String?]]
    public var isTruncated: Bool
    public var error: String?
}

extension PostgresBrowser {
    public static let scriptRowLimit = 500

    /// Runs the statements of a script on one connection, in order, stopping at
    /// the first that fails. Unlike browsing, this can change the database.
    public static func run(
        _ connection: DatabaseConnection, password: String?, database: String, script: String
    ) async throws -> [StatementResult] {
        let statements = SQLScript.statements(script)
        return try await withConnection(connection, password: password, database: database) { session in
            // Cancelling closes the connection, which ends the running statement.
            try await withTaskCancellationHandler {
                var results: [StatementResult] = []
                for statement in statements {
                    try Task.checkCancellation()
                    let result = await execute(statement, on: session)
                    results.append(result)
                    if result.error != nil { break }
                }
                return results
            } onCancel: {
                let _: EventLoopFuture<Void> = session.close()
            }
        }
    }

    private static func execute(_ statement: String, on session: PostgresConnection) async -> StatementResult {
        let collected = NIOLockedValueBox((columns: [String](), rows: [[String?]](), truncated: false))
        do {
            let future: EventLoopFuture<PostgresQueryMetadata> = session.query(
                PostgresQuery(unsafeSQL: statement), logger: logger
            ) { row in
                collected.withLockedValue { box in
                    if box.columns.isEmpty { box.columns = row.map(\.columnName) }
                    if box.rows.count < scriptRowLimit {
                        box.rows.append(row.map(PostgresText.value))
                    } else {
                        box.truncated = true
                    }
                }
            }
            let metadata = try await future.get()
            let box = collected.withLockedValue { $0 }
            return StatementResult(
                statement: statement, command: metadata.command, count: metadata.rows,
                columns: box.columns, rows: box.rows, isTruncated: box.truncated
            )
        } catch {
            return StatementResult(
                statement: statement, command: "", count: nil, columns: [], rows: [],
                isTruncated: false, error: message(for: error)
            )
        }
    }
}

extension PostgresBrowser {
    /// Writes edited and deleted rows in one transaction: all of them or none.
    /// Each statement must reach exactly one row.
    public static func save(
        _ connection: DatabaseConnection, password: String?, database: String, statements: [String]
    ) async throws {
        try await withConnection(connection, password: password, database: database) { session in
            try await session.query("BEGIN", logger: logger)
            for statement in statements {
                let future: EventLoopFuture<PostgresQueryMetadata> = session.query(
                    PostgresQuery(unsafeSQL: statement), logger: logger
                ) { _ in }
                // Closing the connection on a throw rolls everything back.
                guard try await future.get().rows == 1 else {
                    throw DatabaseError(message: "Một dòng đã bị sửa hoặc xóa ở nơi khác. Chưa có gì được lưu.\n\(statement.prefix(300))")
                }
            }
            try await session.query("COMMIT", logger: logger)
        }
    }
}
