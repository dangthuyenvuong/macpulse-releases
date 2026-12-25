import Foundation
import MacPulseCore
import MacPulseDatabase
import Observation

/// What one table tab has read, kept while its tab is open.
@MainActor
@Observable
final class DatabaseTableState {
    enum Section: String, CaseIterable {
        case properties, data, diagram

        var title: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .properties: "list.bullet.rectangle"
            case .data: "tablecells"
            case .diagram: "point.3.connected.trianglepath.dotted"
            }
        }
    }

    var section = Section.data
    /// The text in the WHERE field, and what the shown rows were read with.
    var filter = ""
    var appliedFilter = ""
    var page: TablePage?
    /// Changes with each new page, so the grid knows to reload.
    var generation = 0
    var isLoadingRows = false
    /// Set while the rows are a script's result rather than the table.
    var query: String?
    var changes = TableChanges()
    /// Changes with each edit, so the grid redraws.
    var revision = 0
    var selectedRows: [Int] = []
    var isSaving = false
    var rowsError: String?
    var structure: DatabaseModel.Load<TableStructure>?
    @ObservationIgnored var rowsTask: Task<Void, Never>?
    @ObservationIgnored var structureTask: Task<Void, Never>?

    func cancelRows() {
        rowsTask?.cancel()
        isLoadingRows = false
    }

    func cancel() {
        cancelRows()
        structureTask?.cancel()
    }

    var hasChanges: Bool { !changes.isEmpty }

    /// Where the primary key sits in a row; empty when rows cannot be named.
    var keyIndexes: [Int] {
        guard query == nil, let page else { return [] }
        return page.columns.indices.filter { page.columns[$0].isPrimaryKey }
    }

    func key(ofRow row: Int) -> TableChanges.Key? {
        guard let page, row < page.rows.count, !keyIndexes.isEmpty else { return nil }
        let values = keyIndexes.compactMap { page.rows[row][$0] }
        return values.count == keyIndexes.count ? values : nil
    }

    func edit(row: Int, column: Int, to value: String?) {
        guard let page, let key = key(ofRow: row) else { return }
        changes.set(value, column: page.columns[column].name, of: key, original: page.rows[row][column])
        revision += 1
    }

    func deleteSelected() {
        selectedRows.compactMap(key(ofRow:)).forEach { changes.delete($0) }
        revision += 1
    }

    func discardChanges() {
        changes = TableChanges()
        revision += 1
    }

    /// Shows the rows a statement returned in place of the table's.
    func show(_ result: StatementResult) {
        cancelRows()
        rowsError = nil
        query = result.statement
        filter = result.statement
        page = TablePage(
            columns: result.columns.map { .init(name: $0) }, rows: result.rows, hasMore: result.isTruncated
        )
        selectedRows = []
        generation += 1
        section = .data
    }

    /// Forgets what was read, as after the connection changes.
    func reset() {
        cancel()
        if query != nil {
            query = nil
            filter = ""
        }
        selectedRows = []
        page = nil
        rowsError = nil
        structure = nil
    }
}
