import AppKit
import MacPulseCore
import MacPulseDatabase
import SwiftUI

/// The rows of a table. An NSTableView, which stays fast with many columns.
/// A double-click edits a cell of a table that has a primary key.
struct DataGrid: NSViewRepresentable {
    let state: DatabaseTableState
    let page: TablePage
    let generation: Int
    /// Changes when edits do, to redraw their colours.
    let revision: Int
    let onEdit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = CopyingTableView()
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.usesAlternatingRowBackgroundColors = true
        table.gridStyleMask = [.solidVerticalGridLineMask]
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = false
        table.allowsMultipleSelection = true
        table.rowHeight = 22
        // No gap between cells, so a tint covers the whole cell; the text is inset instead.
        table.intercellSpacing = NSSize(width: 0, height: table.intercellSpacing.height)
        table.style = .plain
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.beginEditing(_:))
        context.coordinator.table = table

        let menu = NSMenu()
        for (title, action, target) in [
            ("Copy giá trị", #selector(CopyingTableView.copyCell), table as AnyObject),
            ("Copy dòng", #selector(CopyingTableView.copy(_:)), table),
            ("Đặt NULL", #selector(Coordinator.setNull), context.coordinator),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = target
        }
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onEdit = onEdit
        guard let table = scroll.documentView as? CopyingTableView else { return }
        if coordinator.generation != generation {
            coordinator.generation = generation
            coordinator.revision = revision
            let columnsChanged = coordinator.page?.columns != page.columns
            coordinator.page = page
            table.values = page.rows
            if columnsChanged { rebuildColumns(table) }
            table.reloadData()
        } else if coordinator.revision != revision {
            coordinator.revision = revision
            table.reloadData(
                forRowIndexes: IndexSet(0..<table.numberOfRows),
                columnIndexes: IndexSet(0..<table.numberOfColumns)
            )
        }
    }

    private func rebuildColumns(_ table: NSTableView) {
        table.tableColumns.forEach(table.removeTableColumn)
        table.addTableColumn(column("#", title: "#", width: 46))
        for (index, info) in page.columns.enumerated() {
            let widest = page.rows.prefix(50).map { ($0[index] ?? "[NULL]").prefix(60).count }.max() ?? 0
            let title = info.isPrimaryKey ? "🔑 \(info.name)" : info.name
            let width = CGFloat(max(widest, title.count + 2)) * 7.2 + 16
            let added = column(String(index), title: title, width: min(max(width, 60), 380))
            added.headerToolTip = info.type
            table.addTableColumn(added)
        }
    }

    private func column(_ id: String, title: String, width: CGFloat) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
        column.title = title
        column.width = width
        column.minWidth = 30
        return column
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        let state: DatabaseTableState
        var page: TablePage?
        var generation = -1
        var revision = -1
        var onEdit: () -> Void = {}
        weak var table: NSTableView?
        /// The cell being typed in, and what it held before.
        private var editing: (row: Int, column: Int, text: String)?

        init(state: DatabaseTableState) {
            self.state = state
        }

        func numberOfRows(in tableView: NSTableView) -> Int { page?.rows.count ?? 0 }

        func tableViewSelectionDidChange(_ notification: Notification) {
            state.selectedRows = table.map { Array($0.selectedRowIndexes) } ?? []
        }

        /// The cell's value with any pending edit, and whether it has one.
        private func value(row: Int, column: Int) -> (String?, Bool) {
            guard let page else { return (nil, false) }
            if let key = state.key(ofRow: row),
               let edited = state.changes.value(page.columns[column].name, of: key) {
                return (edited, true)
            }
            return (page.rows[row][column], false)
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let page, row < page.rows.count else { return nil }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? GridCell
                ?? GridCell(identifier: column.identifier)
            let field = cell.field
            field.delegate = self
            field.isEditable = false
            let isDeleted = state.key(ofRow: row).map(state.changes.deletions.contains) ?? false
            var isEdited = false
            if let index = Int(column.identifier.rawValue) {
                let (value, edited) = value(row: row, column: index)
                isEdited = edited
                field.stringValue = value?.replacingOccurrences(of: "\n", with: "⏎") ?? "[NULL]"
                field.textColor = value == nil ? .tertiaryLabelColor : .labelColor
            } else {
                field.stringValue = String(row + 1)
                field.textColor = .secondaryLabelColor
            }
            let tint: NSColor? = isDeleted ? .systemRed : isEdited ? .systemGreen : nil
            cell.layer?.backgroundColor = tint?.withAlphaComponent(0.28).cgColor
            return cell
        }

        /// Whether a cell may be edited. A value that was cut short may not,
        /// or saving would cut it in the database too.
        private func canEdit(row: Int, column: Int) -> Bool {
            guard let page, row >= 0, row < page.rows.count, column >= 0, column < page.columns.count,
                  let key = state.key(ofRow: row), !state.changes.deletions.contains(key)
            else { return false }
            return (page.rows[row][column]?.unicodeScalars.count ?? 0) < PostgresBrowser.cellLimit
        }

        @objc func beginEditing(_ sender: NSTableView) {
            // The first column is the row number.
            beginEditing(sender, row: sender.clickedRow, column: sender.clickedColumn - 1)
        }

        private func beginEditing(_ sender: NSTableView, row: Int, column: Int) {
            guard canEdit(row: row, column: column),
                  let cell = sender.view(atColumn: column + 1, row: row, makeIfNecessary: false) as? GridCell
            else { return }
            let text = value(row: row, column: column).0 ?? ""
            editing = (row, column, text)
            cell.field.stringValue = text
            cell.field.textColor = .labelColor
            cell.field.isEditable = true
            sender.window?.makeFirstResponder(cell.field)
        }

        @objc func setNull() {
            guard let table else { return }
            let row = table.clickedRow, column = table.clickedColumn - 1
            guard canEdit(row: row, column: column) else { return }
            state.edit(row: row, column: column, to: nil)
            onEdit()
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, let editing else { return }
            self.editing = nil
            field.isEditable = false
            // An untouched NULL stays NULL rather than becoming empty text.
            if field.stringValue != editing.text {
                state.edit(row: editing.row, column: editing.column, to: field.stringValue)
                onEdit()
            } else {
                state.revision += 1
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.cancelOperation(_:)), let editing else { return false }
            textView.string = editing.text
            control.window?.makeFirstResponder(table)
            return true
        }
    }
}

/// A label that fills its cell, so the cell can be tinted.
private final class GridCell: NSView {
    let field = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        wantsLayer = true
        field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = false
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.maximumNumberOfLines = 1
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

private final class CopyingTableView: NSTableView {
    var values: [[String?]] = []

    @objc func copy(_ sender: Any?) {
        var rows = selectedRowIndexes
        if clickedRow >= 0, !rows.contains(clickedRow) { rows = [clickedRow] }
        put(rows.filter { $0 < values.count }
            .map { values[$0].map { $0 ?? "NULL" }.joined(separator: "\t") }
            .joined(separator: "\n"))
    }

    @objc func copyCell() {
        // The first column is the row number.
        let column = clickedColumn - 1
        guard clickedRow >= 0, clickedRow < values.count,
              column >= 0, column < values[clickedRow].count
        else { return }
        put(values[clickedRow][column] ?? "NULL")
    }

    private func put(_ text: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
