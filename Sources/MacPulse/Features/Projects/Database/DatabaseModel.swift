import AppKit
import MacPulseCore
import MacPulseDatabase
import Observation

/// The saved connections of all projects and what has been read from them.
@MainActor
@Observable
final class DatabaseModel {
    enum Load<Value: Sendable>: Sendable {
        case loading
        case loaded(Value)
        case failed(String)
    }

    struct SchemaKey: Hashable {
        let connection: UUID
        let database: String
    }

    private(set) var connections: [DatabaseConnection] = []
    private(set) var errorMessage: String?
    private(set) var databases: [UUID: Load<[String]>] = [:]
    private(set) var schemas: [SchemaKey: Load<[DatabaseSchema]>] = [:]
    /// What each table tab shows, by its path. Not observed: the state itself is.
    @ObservationIgnored private var tables: [TableRef: DatabaseTableState] = [:]
    /// Open rows of the tree.
    var expanded: Set<String> = []
    /// Where tables were dragged to, by diagram (a table's path) and table.
    var diagrams: [String: [String: CGPoint]] = [:]

    /// Reads what the open rows of the tree show and have not yet, as after a launch.
    func loadExpanded(_ connection: DatabaseConnection) {
        let key = connection.id.uuidString
        guard expanded.contains(key) else { return }
        func schemasIfNeeded(_ database: String) {
            if schemas[SchemaKey(connection: connection.id, database: database)] == nil {
                loadSchemas(connection, database: database)
            }
        }
        guard connection.showAllDatabases else { return schemasIfNeeded(connection.database) }
        if databases[connection.id] == nil { loadDatabases(connection) }
        for open in expanded where open.hasPrefix(key + "/") {
            let parts = open.split(separator: "/")
            if parts.count == 2 { schemasIfNeeded(String(parts[1])) }
        }
    }

    /// Passwords typed this session; saved ones come from the vault.
    @ObservationIgnored private var passwords: [UUID: String] = [:]
    @ObservationIgnored private let vault = DatabaseKeychain.vault()
    @ObservationIgnored private let store: DatabaseStore
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    init(store: DatabaseStore) {
        self.store = store
        do {
            connections = try store.load()
        } catch {
            canSave = false
            errorMessage = "Không đọc được \(store.fileURL.path), nên sẽ không ghi đè."
        }
    }

    func connection(_ id: UUID) -> DatabaseConnection? {
        connections.first { $0.id == id }
    }

    func tableState(_ ref: TableRef) -> DatabaseTableState {
        if let state = tables[ref] { return state }
        let state = DatabaseTableState()
        tables[ref] = state
        return state
    }

    func forget(_ ref: TableRef) {
        tables.removeValue(forKey: ref)?.cancel()
    }

    /// Reads a page of rows with the state's filter, replacing or adding to them.
    func loadRows(_ ref: TableRef, more: Bool = false) {
        guard let connection = connection(ref.connectionID) else { return }
        let state = tableState(ref)
        let password = password(for: connection)
        // Reading the table again leaves a script's result behind.
        if !more, state.query != nil {
            state.query = nil
            if SQLScript.isStatement(state.filter) { state.filter = "" }
        }
        let filter = more ? state.appliedFilter : state.filter
        let offset = more ? state.page?.rows.count ?? 0 : 0
        state.cancelRows()
        state.isLoadingRows = true
        state.rowsError = nil
        state.rowsTask = Task {
            do {
                var page = try await PostgresBrowser.rows(
                    connection, password: password, database: ref.database,
                    schema: ref.schema, table: ref.table, filter: filter, offset: offset
                )
                guard !Task.isCancelled else { return }
                if more, let shown = state.page { page.rows = shown.rows + page.rows }
                state.page = page
                state.appliedFilter = filter
                state.generation += 1
                if !more { state.selectedRows = [] }
            } catch {
                guard !Task.isCancelled else { return }
                state.rowsError = error.localizedDescription
            }
            state.isLoadingRows = false
        }
    }

    /// Writes the pending edits and deletions, showing why when it cannot.
    func saveChanges(_ ref: TableRef) {
        guard let connection = connection(ref.connectionID) else { return }
        let state = tableState(ref)
        guard state.hasChanges, !state.isSaving, let page = state.page else { return }
        let statements = state.changes.statements(
            schema: ref.schema, table: ref.table,
            keyColumns: page.columns.filter(\.isPrimaryKey).map(\.name)
        )
        retryKeychain()
        let password = password(for: connection)
        state.isSaving = true
        Task {
            do {
                try await PostgresBrowser.save(
                    connection, password: password, database: ref.database, statements: statements
                )
                state.discardChanges()
                state.isSaving = false
                loadRows(ref)
            } catch {
                state.isSaving = false
                Self.report("Không lưu được vào “\(ref.table)”", error.localizedDescription)
            }
        }
    }

    static func report(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = String(message.prefix(1500))
        alert.runModal()
    }

    /// Asks before pending edits are thrown away. True when there are none left.
    func confirmDiscard(_ ref: TableRef) -> Bool {
        let state = tableState(ref)
        guard state.hasChanges else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Bỏ thay đổi chưa lưu của “\(ref.table)”?"
        alert.informativeText = "\(state.changes.rowCount) dòng đã sửa hoặc đánh dấu xóa chưa được lưu vào database."
        alert.addButton(withTitle: "Bỏ thay đổi").hasDestructiveAction = true
        alert.addButton(withTitle: "Hủy").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        state.discardChanges()
        return true
    }

    func loadStructure(_ ref: TableRef) {
        guard let connection = connection(ref.connectionID) else { return }
        let state = tableState(ref)
        let password = password(for: connection)
        state.structureTask?.cancel()
        state.structure = .loading
        state.structureTask = Task {
            let result: Load<TableStructure>
            do {
                result = .loaded(try await PostgresBrowser.structure(
                    connection, password: password, database: ref.database,
                    schema: ref.schema, table: ref.table
                ))
            } catch {
                result = .failed(error.localizedDescription)
            }
            if !Task.isCancelled { state.structure = result }
        }
    }

    func connections(of project: UUID) -> [DatabaseConnection] {
        connections.filter { $0.projectID == project }
    }

    func password(for connection: DatabaseConnection) -> String? {
        passwords[connection.id]
            ?? (connection.savePassword && connection.authentication == .password
                ? vault.password(for: connection.id) : nil)
    }

    /// Adds or replaces a connection, then forgets what was read with the old settings.
    func save(_ connection: DatabaseConnection, password: String) {
        let usesPassword = connection.authentication == .password
        passwords[connection.id] = usesPassword ? password : nil
        var keychainFailed = false
        if usesPassword, connection.savePassword {
            keychainFailed = !vault.save(password, for: connection.id)
        } else if connections.contains(where: { $0.id == connection.id }) {
            vault.remove(connection.id)
        }
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index] = connection
        } else {
            connections.append(connection)
        }
        persist()
        if keychainFailed { errorMessage = "Không lưu được mật khẩu vào Keychain." }
        disconnect(connection.id)
    }

    func remove(_ id: UUID) {
        disconnect(id)
        passwords[id] = nil
        if connection(id)?.savePassword == true { vault.remove(id) }
        connections.removeAll { $0.id == id }
        persist()
    }

    /// Lets the keychain be asked again, after the user chose to retry.
    func retryKeychain() {
        vault.retry()
    }

    /// Reads again what a script may have changed.
    func reload(connection id: UUID, database: String) {
        for (ref, state) in tables where ref.connectionID == id && ref.database == database {
            state.reset()
        }
        if let connection = connection(id), schemas[SchemaKey(connection: id, database: database)] != nil {
            loadSchemas(connection, database: database)
        }
    }

    func removeAll(of project: UUID) {
        connections(of: project).forEach { remove($0.id) }
    }

    func disconnect(_ id: UUID) {
        for (key, task) in tasks where key.hasPrefix(id.uuidString) {
            task.cancel()
            tasks[key] = nil
        }
        // The connection may point elsewhere now, so edits go too.
        for (ref, state) in tables where ref.connectionID == id {
            state.reset()
            state.discardChanges()
        }
        databases[id] = nil
        schemas = schemas.filter { $0.key.connection != id }
        expanded = expanded.filter { !$0.hasPrefix(id.uuidString) }
    }

    func loadDatabases(_ connection: DatabaseConnection) {
        let id = connection.id
        databases[id] = .loading
        let password = password(for: connection)
        run(id.uuidString) {
            try await PostgresBrowser.databases(connection, password: password)
        } done: { [weak self] in
            self?.databases[id] = $0
        }
    }

    func loadSchemas(_ connection: DatabaseConnection, database: String) {
        let key = SchemaKey(connection: connection.id, database: database)
        schemas[key] = .loading
        let password = password(for: connection)
        run("\(connection.id.uuidString)/\(database)") {
            try await PostgresBrowser.schemas(connection, password: password, database: database)
        } done: { [weak self] in
            self?.schemas[key] = $0
        }
    }

    /// Runs a read off the main actor; a newer one for the same row replaces it.
    private func run<Value: Sendable>(
        _ key: String,
        _ work: @escaping @Sendable () async throws -> Value,
        done: @escaping @MainActor (Load<Value>) -> Void
    ) {
        tasks[key]?.cancel()
        tasks[key] = Task {
            let result: Load<Value>
            do {
                result = .loaded(try await work())
            } catch {
                result = .failed(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            done(result)
        }
    }

    private func persist() {
        guard canSave else { return }
        do {
            try store.save(connections)
            errorMessage = nil
        } catch {
            errorMessage = "Không lưu được kết nối: \(error.localizedDescription)"
        }
    }
}
