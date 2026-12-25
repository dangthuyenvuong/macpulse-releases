import Foundation
import MacPulseCore
import Testing

private final class FakeKeychain: SecretBackend {
    struct Refused: Error {}
    var items: [String: Data] = [:]
    var reads = 0
    var refuses = false

    func read(_ account: String) throws -> Data? {
        reads += 1
        if refuses { throw Refused() }
        return items[account]
    }

    func write(_ data: Data, account: String) -> Bool {
        items[account] = data
        return true
    }

    func delete(_ account: String) { items[account] = nil }
}

@Suite("SQL scripts and passwords")
struct SQLScriptTests {
    @Test("splits statements outside quotes and comments")
    func split() {
        let script = """
            select ';' as a, "x;y" from t; -- done; really
            /* a; /* nested; */ b; */ insert into t values (E'it\\';s');
            do $body$ begin; end $body$;
            select $1;
            -- only a comment
            """
        let statements = SQLScript.statements(script)
        #expect(statements.count == 4)
        #expect(statements[0] == "select ';' as a, \"x;y\" from t")
        #expect(statements[2] == "do $body$ begin; end $body$")
    }

    @Test("recognizes destructive statements")
    func destructive() {
        #expect(SQLScript.isDestructive("DROP TABLE users"))
        #expect(SQLScript.isDestructive("-- note\ndelete from users"))
        #expect(SQLScript.isDestructive("update users set name = 'where'"))
        #expect(!SQLScript.isDestructive("delete from users where id = 1"))
        #expect(!SQLScript.isDestructive("select 'drop'"))
    }

    @Test("tells statements from conditions")
    func statementOrCondition() {
        #expect(SQLScript.isStatement("-- all\nSELECT * FROM users"))
        #expect(!SQLScript.isStatement("id > 3 AND note = 'select'"))
        #expect(!SQLScript.isStatement(""))
    }

    @Test("copies passwords to the item of a new signer, reading the old one once")
    func newSigner() {
        let id = UUID()
        let keychain = FakeKeychain()
        #expect(PasswordVault(backend: keychain).save("secret", for: id))
        let first = PasswordVault(backend: keychain, account: "passwords.TEAM", oldAccount: "passwords")
        #expect(first.password(for: id) == "secret")
        keychain.reads = 0
        let second = PasswordVault(backend: keychain, account: "passwords.TEAM", oldAccount: "passwords")
        #expect(second.password(for: id) == "secret")
        #expect(keychain.reads == 1)
    }

    @Test("finds the line at the cursor")
    func lineAtCursor() {
        let script = "select 1;\n-- note\ndelete from t where a = 1\n  and b = 2;\nselect 'é🙂';"
        func line(_ marker: String) -> (text: String, isPartial: Bool) {
            SQLScript.line(in: script, at: (script as NSString).range(of: marker).location)
        }
        #expect(line("select 1") == ("select 1;", false))
        #expect(line("delete") == ("delete from t where a = 1", true))
        #expect(line("and b") == ("and b = 2;", true))
        #expect(SQLScript.line(in: script, at: (script as NSString).length) == ("select 'é🙂';", false))
    }

    @Test("turns edits and deletions into one statement per row")
    func changes() {
        var changes = TableChanges()
        changes.set("b", column: "name", of: ["1"], original: "a")
        changes.set("a", column: "name", of: ["1"], original: "a")
        #expect(changes.isEmpty)
        changes.set("it's \\", column: "na\"me", of: ["1"], original: "a")
        changes.set(nil, column: "note", of: ["2"], original: "x")
        changes.delete(["2"])
        #expect(changes.rowCount == 2)
        #expect(changes.statements(schema: "public", table: "t", keyColumns: ["id"]) == [
            "DELETE FROM \"public\".\"t\" WHERE \"id\" = E'2'",
            "UPDATE \"public\".\"t\" SET \"na\"\"me\" = E'it''s \\\\' WHERE \"id\" = E'1'",
        ])
    }

    @Test("asks the keychain once for every connection")
    func vault() {
        let keychain = FakeKeychain()
        let (first, second) = (UUID(), UUID())
        keychain.items[PasswordVault.account] = try? JSONEncoder().encode([first.uuidString: "a", second.uuidString: "b"])
        let vault = PasswordVault(backend: keychain)
        for _ in 0..<5 {
            #expect(vault.password(for: first) == "a")
            #expect(vault.password(for: second) == "b")
        }
        #expect(keychain.reads == 1)
    }

    @Test("does not ask again after a refusal, or overwrite what it could not read")
    func refusal() {
        let keychain = FakeKeychain()
        keychain.items[PasswordVault.account] = Data("{}".utf8)
        keychain.refuses = true
        let vault = PasswordVault(backend: keychain)
        #expect(vault.password(for: UUID()) == nil)
        #expect(vault.password(for: UUID()) == nil)
        #expect(!vault.save("x", for: UUID()))
        #expect(keychain.reads == 1)
        #expect(keychain.items[PasswordVault.account] == Data("{}".utf8))
        keychain.refuses = false
        vault.retry()
        #expect(vault.save("x", for: UUID()))
    }

    @Test("moves a password saved on its own into the single item")
    func migration() {
        let keychain = FakeKeychain()
        let id = UUID()
        keychain.items[id.uuidString] = Data("old".utf8)
        let vault = PasswordVault(backend: keychain)
        #expect(vault.password(for: id) == "old")
        #expect(keychain.items[id.uuidString] == nil)
        #expect(PasswordVault(backend: keychain).password(for: id) == "old")
    }

    @Test("keeps script files")
    func scripts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ScriptStore(folder: folder)
        let first = try store.create()
        let second = try store.create()
        #expect(store.list().map(\.lastPathComponent) == ["Script 1.sql", "Script 2.sql"])
        try store.write("select 1", to: first)
        #expect(store.read(first) == "select 1")
        #expect(throws: (any Error).self) { try store.rename(first, to: "Script 2") }
        #expect(throws: (any Error).self) { try store.rename(first, to: "../x") }
        #expect(try store.rename(second, to: "report.sql").lastPathComponent == "report.sql")
    }
}
