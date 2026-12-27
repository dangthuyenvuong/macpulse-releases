import Foundation
import MacPulseCore
import MacPulseDatabase
import Testing

@Suite("Database connections")
struct DatabaseTests {
    @Test("reads and writes PostgreSQL addresses")
    func addresses() throws {
        let url = try #require(PostgresURL("jdbc:postgresql://db.example.com:6000/shop?sslmode=require"))
        #expect(url.host == "db.example.com")
        #expect(url.port == 6000)
        #expect(url.database == "shop")
        #expect(url.sslMode == .require)

        let short = try #require(PostgresURL("postgres://me:p%40ss@localhost"))
        #expect(short.port == 5432)
        #expect(short.database == "postgres")
        #expect(short.username == "me")
        #expect(short.password == "p@ss")

        #expect(PostgresURL("mysql://localhost/x") == nil)
        #expect(PostgresURL.jdbc(host: "::1", port: 5432, database: "a b") == "jdbc:postgresql://[::1]:5432/a%20b")
    }

    @Test("names a table tab and gives back the address of a connection")
    func tabs() throws {
        let ref = TableRef(connectionID: UUID(), database: "my db", schema: "a/b", table: "User%20")
        #expect(TableRef(path: ref.path) == ref)
        #expect(TableRef(path: "/tmp/file") == nil)

        let connection = DatabaseConnection(
            projectID: UUID(), host: "db.example.com", port: 6000, database: "shop",
            username: "a@b", sslMode: .require
        )
        let url = try #require(PostgresURL(PostgresURL.string(connection)))
        #expect(url.host == "db.example.com")
        #expect(url.username == "a@b")
        #expect(url.database == "shop")
        #expect(url.sslMode == .require)
        #expect(url.password == nil)
    }

    @Test("saves connections privately")
    func store() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DatabaseStore(fileURL: folder.appendingPathComponent("databases.json"))
        #expect(try store.load().isEmpty)
        let connection = DatabaseConnection(projectID: UUID(), name: "Local")
        try store.save([connection])
        #expect(try store.load() == [connection])
        let mode = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions]
        #expect(mode as? Int == 0o600)
    }

    @Test func aRefusedConnectionNamesTheAddress() async {
        // Port 1 is privileged and unused, so nothing answers.
        let connection = DatabaseConnection(projectID: UUID(), host: "127.0.0.1", port: 1, sslMode: .disable)
        do {
            _ = try await PostgresBrowser.test(connection, password: "x")
            Issue.record("connected")
        } catch {
            #expect(error.localizedDescription
                == "127.0.0.1:1 từ chối kết nối: không có server nào đang chạy ở cổng này.")
        }
    }

    /// Needs a throwaway server holding `seed` below: MACPULSE_TEST_POSTGRES_URL=postgres://user:password@host:port/db
    @Test(
        "browses a live PostgreSQL server",
        .enabled(if: ProcessInfo.processInfo.environment["MACPULSE_TEST_POSTGRES_URL"] != nil)
    )
    func live() async throws {
        let url = try #require(PostgresURL(ProcessInfo.processInfo.environment["MACPULSE_TEST_POSTGRES_URL"] ?? ""))
        var connection = DatabaseConnection(
            projectID: UUID(), host: url.host, port: url.port, database: url.database,
            username: url.username ?? "postgres"
        )
        let version = try await PostgresBrowser.test(connection, password: url.password)
        #expect(!version.isEmpty)
        #expect(try await PostgresBrowser.databases(connection, password: url.password).contains(url.database))
        let schemas = try await PostgresBrowser.schemas(connection, password: url.password, database: url.database)
        #expect(schemas.contains { $0.name == "public" })

        let database = url.database
        let page = try await PostgresBrowser.rows(
            connection, password: url.password, database: database,
            schema: "public", table: "Order Items", filter: "\"note\" IS NULL -- comment", limit: 2
        )
        #expect(page.columns.map(\.name) == ["id", "userId", "note"])
        #expect(page.rows == [["1", "1", nil], ["2", "1", nil]])
        #expect(page.hasMore)
        // The filter cannot change anything.
        for filter in ["true); DELETE FROM users; --", "nextval('counter') > 0"] {
            await #expect(throws: DatabaseError.self) {
                try await PostgresBrowser.rows(
                    connection, password: url.password, database: database,
                    schema: "public", table: "Order Items", filter: filter
                )
            }
        }
        let structure = try await PostgresBrowser.structure(
            connection, password: url.password, database: database, schema: "public", table: "Order Items"
        )
        #expect(structure.columns.first?.isPrimaryKey == true)
        #expect(structure.foreignKeys.first?.referencedTable == "users")
        #expect(structure.foreignKeys.first?.columns == ["userId"])
        #expect(structure.neighbors.map(\.table) == ["users"])
        #expect(!structure.indexes.isEmpty)

        let results = try await PostgresBrowser.run(
            connection, password: url.password, database: database, script: """
                create temp table t(id int);
                insert into t values (1), (2);
                select 12.50::numeric, -0.05::numeric, 10000::numeric, true, date '2024-02-29',
                    timestamp '1999-12-31 23:59:59.5', array[1,null,3], '{"a":1}'::jsonb,
                    interval '1 year 2 days 03:00', null::text,
                    'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid from t limit 1;
                select * from missing;
                select 1
                """
        )
        #expect(results.map(\.command) == ["CREATE TABLE", "INSERT", "SELECT", ""])
        #expect(results[1].count == 2)
        #expect(results[2].rows == [[
            "12.50", "-0.05", "10000", "true", "2024-02-29", "1999-12-31 23:59:59.5",
            "{1,NULL,3}", "{\"a\": 1}", "1 years 2 days 03:00:00", nil,
            "a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11",
        ]])
        #expect(results[3].error?.contains("missing") == true)

        // Saving is all or nothing.
        var changes = TableChanges()
        changes.set("it's \\ fine", column: "note", of: ["4"], original: "gift 4")
        changes.delete(["5"])
        let statements = changes.statements(schema: "public", table: "Order Items", keyColumns: ["id"])
        await #expect(throws: DatabaseError.self) {
            try await PostgresBrowser.save(
                connection, password: url.password, database: database,
                statements: statements + ["DELETE FROM users WHERE id = 999"]
            )
        }
        func notes() async throws -> [[String?]] {
            try await PostgresBrowser.rows(
                connection, password: url.password, database: database,
                schema: "public", table: "Order Items", filter: "id IN (4, 5)"
            ).rows.map { [$0[0], $0[2]] }
        }
        #expect(try await notes() == [["4", "gift 4"], ["5", "gift 5"]])
        try await PostgresBrowser.save(connection, password: url.password, database: database, statements: statements)
        #expect(try await notes() == [["4", "it's \\ fine"]])

        await #expect(throws: DatabaseError.self) {
            try await PostgresBrowser.test(connection, password: "wrong")
        }
        connection.port = 1
        await #expect(throws: DatabaseError.self) {
            try await PostgresBrowser.test(connection, password: url.password)
        }
    }
}
