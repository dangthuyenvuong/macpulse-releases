import Foundation
import Logging
import MacPulseCore
import NIOSSL
import PostgresNIO

public struct DatabaseSchema: Equatable, Sendable {
    public struct Table: Equatable, Sendable {
        public var name: String
        public var isView: Bool
    }

    public var name: String
    public var tables: [Table]
}

public struct DatabaseError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}

/// Talks to a PostgreSQL server. Only `run` can write to it. Each call opens its own connection and
/// closes it, so nothing stays connected between clicks.
public enum PostgresBrowser {
    /// Connects and returns the server's version.
    public static func test(_ connection: DatabaseConnection, password: String?) async throws -> String {
        try await withConnection(connection, password: password, database: connection.database) {
            let rows = try await $0.query("SELECT current_setting('server_version')", logger: logger)
            for try await version in rows.decode(String.self) { return version }
            return ""
        }
    }

    public static func databases(_ connection: DatabaseConnection, password: String?) async throws -> [String] {
        try await withConnection(connection, password: password, database: connection.database) {
            let rows = try await $0.query("""
                SELECT datname::text FROM pg_database
                WHERE datallowconn AND NOT datistemplate ORDER BY 1 LIMIT 1000
                """, logger: logger)
            var names: [String] = []
            for try await name in rows.decode(String.self) { names.append(name) }
            return names
        }
    }

    public static func schemas(
        _ connection: DatabaseConnection, password: String?, database: String
    ) async throws -> [DatabaseSchema] {
        try await withConnection(connection, password: password, database: database) {
            // Empty schemas are listed too, hence the outer join.
            let rows = try await $0.query(#"""
                SELECT n.nspname::text, COALESCE(c.relname::text, ''), COALESCE(c.relkind::text, '')
                FROM pg_namespace n
                LEFT JOIN pg_class c ON c.relnamespace = n.oid
                    AND c.relkind IN ('r', 'p', 'v', 'm', 'f') AND NOT c.relispartition
                WHERE n.nspname NOT LIKE 'pg\_%' AND n.nspname <> 'information_schema'
                ORDER BY 1, 2 LIMIT 5000
                """#, logger: logger)
            var schemas: [DatabaseSchema] = []
            for try await (schema, table, kind) in rows.decode((String, String, String).self) {
                if schemas.last?.name != schema { schemas.append(DatabaseSchema(name: schema, tables: [])) }
                if !table.isEmpty {
                    schemas[schemas.count - 1].tables.append(.init(name: table, isView: kind == "v" || kind == "m"))
                }
            }
            return schemas
        }
    }

    static var logger: Logger {
        Logger(label: "macpulse.postgres", factory: { _ in SwiftLogNoOpLogHandler() })
    }

    static func withConnection<Value: Sendable>(
        _ connection: DatabaseConnection, password: String?, database: String,
        _ body: (PostgresConnection) async throws -> Value
    ) async throws -> Value {
        do {
            var configuration = PostgresConnection.Configuration(
                host: connection.host,
                port: connection.port,
                username: connection.username,
                password: connection.authentication == .password ? password : nil,
                database: database,
                tls: try tls(connection.sslMode)
            )
            configuration.options.connectTimeout = .seconds(10)
            let session = try await PostgresConnection.connect(
                configuration: configuration, id: 1, logger: logger
            )
            do {
                let value = try await body(session)
                try? await session.close()
                return value
            } catch {
                try? await session.close()
                throw error
            }
        } catch let error as DatabaseError {
            throw error
        } catch {
            throw DatabaseError(message: message(for: error))
        }
    }

    private static func tls(_ mode: DatabaseConnection.SSLMode) throws -> PostgresConnection.Configuration.TLS {
        if mode == .disable { return .disable }
        var settings = TLSConfiguration.makeClientConfiguration()
        if mode != .verifyFull { settings.certificateVerification = .none }
        let context = try NIOSSLContext(configuration: settings)
        return mode == .prefer ? .prefer(context) : .require(context)
    }

    static func message(for error: any Error) -> String {
        // PostgresNIO hides details in `description` on purpose.
        guard let error = error as? PSQLError else { return error.localizedDescription }
        if let text = error.serverInfo?[.message] { return text }
        switch error.code {
        case .connectionError:
            return "Không kết nối được tới server. Kiểm tra host, port và server đã chạy chưa."
        case .sslUnsupported: return "Server không hỗ trợ SSL."
        case .authMechanismRequiresPassword: return "Server yêu cầu mật khẩu."
        case .unsupportedAuthMechanism: return "Kiểu xác thực của server chưa được hỗ trợ."
        case .serverClosedConnection: return "Server đã đóng kết nối."
        default:
            return error.underlying.map { String(describing: $0) } ?? "Lỗi kết nối (\(error.code))."
        }
    }
}
