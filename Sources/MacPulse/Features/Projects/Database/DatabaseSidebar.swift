import MacPulseCore
import MacPulseDatabase
import SwiftUI

/// The connections of a project, each opening into its schemas and tables.
struct DatabaseSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject
    @State private var removeTarget: DatabaseConnection?

    private var databases: DatabaseModel { model.databases }

    var body: some View {
        let connections = databases.connections(of: project.id)

        VStack(spacing: 0) {
            if let message = databases.errorMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.yellow)
                    .padding(10)
            }
            if connections.isEmpty {
                ProjectsEmptyState(
                    icon: "cylinder.split.1x2",
                    title: "Chưa có kết nối",
                    message: "Kết nối tới database của dự án để xem schema và bảng.",
                    actionTitle: "Tạo kết nối",
                    action: { model.newDatabaseConnection(in: project) }
                )
            } else {
                GeometryReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(connections) { connectionRows($0) }
                        }
                        .padding(.bottom, 24)
                        // Fill the column, so a right click below the rows lands here.
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
                        .contentShape(Rectangle())
                        .contextMenu { newConnectionButton }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .contextMenu { newConnectionButton }
        .task(id: project.id) { connections.forEach(databases.loadExpanded) }
        #if DEBUG
        .onAppear {
            guard ProcessInfo.processInfo.environment["MACPULSE_DATABASE_EXPAND"] != nil,
                  let first = connections.first
            else { return }
            refresh(first)
            databases.expanded.insert("\(first.id.uuidString)/\(first.database)/public")
        }
        #endif
        .alert(
            "Xóa kết nối?",
            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
            presenting: removeTarget
        ) { connection in
            Button("Xóa", role: .destructive) { model.removeConnection(connection.id) }
            Button("Hủy", role: .cancel) {}
        } message: { connection in
            Text("“\(connection.displayName)” và mật khẩu đã lưu sẽ bị xóa. Database trên server không đổi.")
        }
    }

    private var newConnectionButton: some View {
        Button("Tạo kết nối…") { model.newDatabaseConnection(in: project) }
    }

    @ViewBuilder
    private func connectionRows(_ connection: DatabaseConnection) -> some View {
        let key = connection.id.uuidString
        row(key, connection.displayName, icon: "cylinder.split.1x2", depth: 0, expandable: true) {
            load(connection)
        }
        .contextMenu {
            Button("Làm mới") { refresh(connection) }
            Button("Sửa kết nối…") { edit(connection) }
            Button("Ngắt kết nối") { databases.disconnect(connection.id) }
            Divider()
            Button("Xóa kết nối", role: .destructive) { removeTarget = connection }
        }

        if databases.expanded.contains(key) {
            if connection.showAllDatabases {
                state(databases.databases[connection.id], depth: 1, connection: connection) { names in
                    ForEach(names, id: \.self) { name in
                        row("\(key)/\(name)", name, icon: "cylinder", depth: 1, expandable: true) {
                            databases.loadSchemas(connection, database: name)
                        }
                        if databases.expanded.contains("\(key)/\(name)") {
                            schemaRows(connection, database: name, depth: 2)
                        }
                    }
                }
            } else {
                schemaRows(connection, database: connection.database, depth: 1)
            }
        }
    }

    private func schemaRows(_ connection: DatabaseConnection, database: String, depth: Int) -> some View {
        let schemaKey = DatabaseModel.SchemaKey(connection: connection.id, database: database)
        return state(databases.schemas[schemaKey], depth: depth, connection: connection) { schemas in
            ForEach(schemas, id: \.name) { schema in
                let key = "\(connection.id.uuidString)/\(database)/\(schema.name)"
                row(key, schema.name, icon: "square.stack.3d.up", depth: depth, expandable: true)
                if databases.expanded.contains(key) {
                    if schema.tables.isEmpty {
                        note("Không có bảng.", depth: depth + 1)
                    }
                    ForEach(schema.tables, id: \.name) { table in
                        let ref = TableRef(
                            connectionID: connection.id, database: database,
                            schema: schema.name, table: table.name
                        )
                        row(
                            "\(key)/\(table.name)", table.name, icon: table.isView ? "eye" : "tablecells",
                            depth: depth + 1, expandable: false, isSelected: model.selectedFile == ref.path
                        ) {
                            model.openTable(ref, pinned: (NSApp.currentEvent?.clickCount ?? 1) > 1)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func state<Value: Sendable>(
        _ load: DatabaseModel.Load<Value>?, depth: Int, connection: DatabaseConnection,
        @ViewBuilder content: (Value) -> some View
    ) -> some View {
        switch load {
        case .loaded(let value):
            content(value)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message).foregroundStyle(Theme.red).textSelection(.enabled)
                HStack(spacing: 10) {
                    Button("Thử lại") { refresh(connection) }
                    Button("Sửa kết nối") { edit(connection) }
                }
                .buttonStyle(.link)
            }
            .font(.system(size: 11))
            .padding(.leading, indent(depth) + 16)
            .padding(.trailing, 10)
            .padding(.vertical, 4)
        case .loading:
            note("Đang kết nối…", depth: depth)
        case nil:
            EmptyView()
        }
    }

    private func edit(_ connection: DatabaseConnection) {
        DatabaseConnectionWindow.show(projectID: project.id, editing: connection, model: databases)
    }

    private func load(_ connection: DatabaseConnection) {
        if connection.showAllDatabases {
            databases.loadDatabases(connection)
        } else {
            databases.loadSchemas(connection, database: connection.database)
        }
    }

    private func refresh(_ connection: DatabaseConnection) {
        databases.disconnect(connection.id)
        databases.retryKeychain()
        databases.expanded.insert(connection.id.uuidString)
        load(connection)
    }

    private func indent(_ depth: Int) -> CGFloat { 8 + CGFloat(depth) * 14 }

    private func note(_ text: String, depth: Int) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Theme.tertiaryText)
            .padding(.leading, indent(depth) + 16)
            .frame(height: 22)
    }

    /// `onOpen` runs each time the row is opened, or clicked when it cannot open.
    private func row(
        _ key: String, _ title: String, icon: String, depth: Int, expandable: Bool,
        isSelected: Bool = false, onOpen: (() -> Void)? = nil
    ) -> some View {
        let isOpen = databases.expanded.contains(key)
        return Button {
            guard expandable else {
                onOpen?()
                return
            }
            if isOpen {
                databases.expanded.remove(key)
            } else {
                databases.expanded.insert(key)
                onOpen?()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(expandable ? 1 : 0)
                    .frame(width: 10)
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 15)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            .padding(.leading, indent(depth))
            .padding(.trailing, 8)
            .frame(height: 24)
            .background(isSelected ? Theme.cardBackgroundStrong : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
