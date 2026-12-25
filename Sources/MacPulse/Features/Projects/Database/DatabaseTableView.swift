import AppKit
import MacPulseCore
import MacPulseDatabase
import SwiftUI

/// A table in an editor tab: its rows, its structure and its relations.
struct DatabaseTableView: View {
    let model: DatabaseModel
    let ref: TableRef
    /// An edit keeps the tab, as typing keeps a file's.
    let onEdit: () -> Void
    let onRunStatement: (String) -> Void

    var body: some View {
        let state = model.tableState(ref)

        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(DatabaseTableState.Section.allCases, id: \.self) { section in
                    sectionTab(section, state: state)
                }
                Spacer(minLength: 8)
                Text("\(ref.database) › \(ref.schema) › \(ref.table)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                IconButton(title: "Làm mới", icon: "arrow.clockwise", side: 22) {
                    if state.section == .data { rerun(state) } else { model.loadStructure(ref) }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)

            Divider()

            switch state.section {
            case .data: data(state)
            case .properties: structure(state) { TablePropertiesView(structure: $0) }
            case .diagram: structure(state) { TableDiagramView(model: model, ref: ref, structure: $0) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Reads what the shown section lacks, also after a reconnect.
        .task(id: [state.section.rawValue, "\(state.page == nil)", "\(state.structure == nil)"]) {
            if state.section == .data {
                if state.page == nil, state.rowsError == nil, !state.isLoadingRows { model.loadRows(ref) }
            } else if state.structure == nil {
                model.loadStructure(ref)
            }
        }
    }

    private func sectionTab(_ section: DatabaseTableState.Section, state: DatabaseTableState) -> some View {
        let isSelected = state.section == section
        return Button {
            state.section = section
        } label: {
            Label(section.title, systemImage: section.icon)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(isSelected ? Theme.selection : .clear).frame(height: 2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Runs what the field holds: a condition on the table, or the statement
    /// whose result is shown. An empty field brings the table back.
    private func rerun(_ state: DatabaseTableState) {
        guard model.confirmDiscard(ref) else { return }
        if state.query != nil, SQLScript.isStatement(state.filter) {
            onRunStatement(state.filter)
        } else {
            model.loadRows(ref)
        }
    }

    private func data(_ state: DatabaseTableState) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(state.query == nil ? "WHERE" : "SQL")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(state.query == nil ? Theme.green : Theme.yellow)
                TextField(
                    "Điều kiện lọc, ví dụ: id > 10 AND \"userId\" IS NOT NULL — Enter để chạy",
                    text: Binding(get: { state.filter }, set: { state.filter = $0 })
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled()
                .onSubmit { rerun(state) }
                if !state.filter.isEmpty {
                    IconButton(title: "Xóa câu lệnh, xem lại bảng", icon: "xmark", iconSize: 9, side: 18) {
                        guard model.confirmDiscard(ref) else { return }
                        state.filter = ""
                        model.loadRows(ref)
                    }
                }
                IconButton(title: "Chạy", icon: "play.fill", iconSize: 10, side: 22) { rerun(state) }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Theme.cardBackground)

            Divider()

            if let message = state.rowsError {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }

            if let page = state.page {
                DataGrid(state: state, page: page, generation: state.generation, revision: state.revision) {
                    onEdit()
                }
                Divider()
                footer(state, page)
            } else {
                Group {
                    if state.isLoadingRows { ProgressView().controlSize(.small) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func footer(_ state: DatabaseTableState, _ page: TablePage) -> some View {
        let canDelete = !state.selectedRows.isEmpty && !state.keyIndexes.isEmpty && !state.isSaving
        let canChange = state.hasChanges && !state.isSaving

        return HStack(spacing: 10) {
            DetailActionButton(title: "Lưu", icon: "checkmark", tint: Theme.green,
                               isEnabled: canChange, shortcut: "⌘S") {
                commitEditing()
                model.saveChanges(ref)
            }
            DetailActionButton(title: "Hủy", icon: "arrow.uturn.backward", tint: Theme.yellow,
                               isEnabled: canChange) {
                commitEditing()
                state.discardChanges()
            }
            DetailActionButton(title: "Xóa dòng", icon: "trash", tint: Theme.red, isEnabled: canDelete) {
                commitEditing()
                state.deleteSelected()
                onEdit()
            }
            Spacer()
            if state.query == nil, state.keyIndexes.isEmpty, !page.columns.isEmpty {
                Text("Bảng không có khóa chính nên chỉ xem được.").foregroundStyle(Theme.tertiaryText)
            }
            if state.hasChanges {
                Text("\(state.changes.rowCount) dòng chưa lưu").foregroundStyle(Theme.yellow)
            }
            if state.isLoadingRows || state.isSaving {
                ProgressView().controlSize(.mini)
            } else if page.hasMore, state.query == nil {
                Button("Tải thêm") { model.loadRows(ref, more: true) }
                    .buttonStyle(.link)
            }
            if !state.selectedRows.isEmpty {
                Text("đã chọn \(state.selectedRows.count) ·")
            }
            Text(page.hasMore ? "\(page.rows.count) dòng đầu" : "\(page.rows.count) dòng")
        }
        .font(.system(size: 11))
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 10)
        .frame(height: 34)
    }

    /// A button does not take focus, so the cell being typed in is ended first.
    private func commitEditing() {
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    @ViewBuilder
    private func structure(
        _ state: DatabaseTableState, @ViewBuilder content: (TableStructure) -> some View
    ) -> some View {
        switch state.structure {
        case .loaded(let structure):
            content(structure)
        case .failed(let message):
            ProjectsEmptyState(
                icon: "exclamationmark.triangle", title: "Không đọc được bảng", message: message,
                actionTitle: "Thử lại", action: { model.loadStructure(ref) }
            )
        case .loading, nil:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
