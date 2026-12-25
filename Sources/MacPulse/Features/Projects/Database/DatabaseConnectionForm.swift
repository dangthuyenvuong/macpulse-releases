import MacPulseCore
import MacPulseDatabase
import SwiftUI

private struct DatabaseKind: Identifiable {
    let name: String
    /// A short mark of our own, not the vendor's logo.
    let mark: String
    let color: Color
    var isSupported = false
    var id: String { name }

    static let all: [DatabaseKind] = [
        .init(name: "PostgreSQL", mark: "Pg", color: .blue, isSupported: true),
        .init(name: "SQLite", mark: "SL", color: .cyan),
        .init(name: "IBM Db2", mark: "Db2", color: .indigo),
        .init(name: "MariaDB", mark: "Ma", color: .brown),
        .init(name: "MySQL", mark: "My", color: .orange),
        .init(name: "Oracle Database", mark: "Or", color: .red),
        .init(name: "SQL Server", mark: "MS", color: .pink),
        .init(name: "Altibase", mark: "Al", color: .gray),
        .init(name: "Amazon Athena", mark: "At", color: .blue),
        .init(name: "Amazon Redshift", mark: "Rs", color: .blue),
        .init(name: "Apache Arrow", mark: "Ar", color: .purple),
        .init(name: "Apache Calcite", mark: "Ca", color: .blue),
        .init(name: "Apache Derby", mark: "De", color: .gray),
        .init(name: "Apache Doris", mark: "Do", color: .green),
        .init(name: "Apache Drill", mark: "Dr", color: .teal),
    ]
}

/// Choosing a database type, then filling in the PostgreSQL connection.
struct DatabaseConnectionForm: View {
    let editing: DatabaseConnection?
    let projectID: UUID
    let model: DatabaseModel
    let onClose: () -> Void

    @State private var isChoosingKind: Bool
    @State private var draft: DatabaseConnection
    @State private var port: String
    @State private var password = ""
    @State private var savedPassword = ""
    /// The address as being typed; otherwise it follows the fields.
    @State private var typedURL: String?
    @FocusState private var urlIsFocused: Bool
    @State private var test: DatabaseModel.Load<String>?
    @State private var testTask: Task<Void, Never>?

    init(editing: DatabaseConnection?, projectID: UUID, model: DatabaseModel, onClose: @escaping () -> Void) {
        self.editing = editing
        self.projectID = projectID
        self.model = model
        self.onClose = onClose
        let draft = editing ?? DatabaseConnection(projectID: projectID)
        _draft = State(initialValue: draft)
        _port = State(initialValue: String(draft.port))
        var choosing = editing == nil
        #if DEBUG
        let hook = ProcessInfo.processInfo.environment["MACPULSE_DATABASE_SHEET"]
        if hook == "postgres" { choosing = false }
        #endif
        _isChoosingKind = State(initialValue: choosing)
    }

    var body: some View {
        Group {
            if isChoosingKind { kinds } else { form }
        }
        .frame(width: 560)
        .background(Theme.windowBackground)
        .preferredColorScheme(.dark)
        .onDisappear { testTask?.cancel() }
    }

    private var kinds: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Chọn loại database").font(.system(size: 15, weight: .bold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                ForEach(DatabaseKind.all) { kind in
                    Button {
                        isChoosingKind = false
                    } label: {
                        VStack(spacing: 6) {
                            Text(kind.mark)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(kind.color.gradient, in: RoundedRectangle(cornerRadius: 11))
                            Text(kind.name)
                                .font(.system(size: 11))
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                            Text("Sắp có")
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.tertiaryText)
                                .opacity(kind.isSupported ? 0 : 1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!kind.isSupported)
                    .opacity(kind.isSupported ? 1 : 0.4)
                }
            }
            HStack {
                Spacer()
                Button("Hủy") { onClose() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(editing == nil ? "Kết nối PostgreSQL" : "Sửa kết nối PostgreSQL")
                .font(.system(size: 15, weight: .bold))
            field("Tên") { TextField("Không bắt buộc", text: $draft.name) }

            section("Server")
            field("URL") {
                TextField("postgresql://user:password@host:5432/database", text: Binding(
                    get: { typedURL ?? PostgresURL.string(edited(draft)) },
                    set: { typedURL = $0; apply($0) }
                ))
                .focused($urlIsFocused)
            }
            field("Host") {
                TextField("", text: $draft.host)
                Text("Port")
                TextField("", text: $port).frame(width: 70)
            }
            field("Database") {
                TextField("", text: $draft.database)
                Toggle("Hiện tất cả database", isOn: $draft.showAllDatabases)
            }
            field("SSL") {
                Picker("", selection: $draft.sslMode) {
                    Text("Tắt").tag(DatabaseConnection.SSLMode.disable)
                    Text("Dùng nếu server có").tag(DatabaseConnection.SSLMode.prefer)
                    Text("Bắt buộc").tag(DatabaseConnection.SSLMode.require)
                    Text("Bắt buộc, kiểm tra chứng chỉ").tag(DatabaseConnection.SSLMode.verifyFull)
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
            }

            section("Xác thực")
            field("Kiểu") {
                Picker("", selection: $draft.authentication) {
                    Text("Username/password").tag(DatabaseConnection.Authentication.password)
                    Text("Không cần mật khẩu").tag(DatabaseConnection.Authentication.none)
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
            }
            field("Username") { TextField("", text: $draft.username) }
            if draft.authentication == .password {
                field("Password") {
                    SecureField("", text: $password)
                    Toggle("Lưu mật khẩu", isOn: $draft.savePassword)
                }
            }

            testResult
                .font(.system(size: 11.5))
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)

            HStack {
                if editing == nil {
                    Button("Quay lại") { isChoosingKind = true }
                }
                Button("Kiểm tra kết nối", action: runTest).disabled(filled == nil)
                Spacer()
                Button("Hủy") { onClose() }.keyboardShortcut(.cancelAction)
                Button("Lưu", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(filled == nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .onAppear {
            if let editing = editing { password = model.password(for: editing) ?? "" }
        }
        // A result no longer describes settings that have changed.
        .onChange(of: draft) { resetTest() }
        .onChange(of: port) { resetTest() }
        .onChange(of: password) { resetTest() }
        .onChange(of: urlIsFocused) { _, focused in
            if !focused { typedURL = nil }
        }
    }

    @ViewBuilder
    private var testResult: some View {
        switch test {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Đang kết nối…")
            }
        case .loaded(let version):
            Label("Kết nối thành công, PostgreSQL \(version)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.green)
        case .failed(let message):
            Text(message).foregroundStyle(Theme.red).textSelection(.enabled)
        case nil:
            if let typedURL, !typedURL.isEmpty, PostgresURL(typedURL) == nil {
                Text("URL chưa đúng dạng postgresql://user:password@host:port/database")
                    .foregroundStyle(Theme.yellow)
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .bold)).padding(.top, 4)
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 90, alignment: .leading)
            content()
        }
        .font(.system(size: 12))
    }

    private var hostURL: String {
        PostgresURL.jdbc(host: draft.host, port: Int(port) ?? 5432, database: draft.database)
    }

    private func edited(_ connection: DatabaseConnection) -> DatabaseConnection {
        var result = connection
        result.port = Int(port) ?? connection.port
        return result
    }

    /// Fills the fields from a well-formed address.
    private func apply(_ text: String) {
        guard let parsed = PostgresURL(text) else { return }
        draft.host = parsed.host
        port = String(parsed.port)
        draft.database = parsed.database
        draft.username = parsed.username ?? draft.username
        draft.sslMode = parsed.sslMode ?? .prefer
        if let secret = parsed.password {
            password = secret
            draft.authentication = .password
        } else if let editing, password == savedPassword,
                  editing.host != parsed.host || editing.port != parsed.port
                    || editing.username != draft.username {
            // A pasted address of another server must not receive this password.
            password = ""
        }
    }

    /// The connection as filled in, or nil while something is missing.
    private var filled: (connection: DatabaseConnection, password: String)? {
        var result = draft
        result.name = draft.name.trimmingCharacters(in: .whitespaces)
        result.host = draft.host.trimmingCharacters(in: .whitespaces)
        result.database = draft.database.trimmingCharacters(in: .whitespaces)
        result.username = draft.username.trimmingCharacters(in: .whitespaces)
        guard let number = Int(port), (1...65535).contains(number),
              !result.host.isEmpty, !result.database.isEmpty, !result.username.isEmpty
        else { return nil }
        result.port = number
        return (result, password)
    }

    private func resetTest() {
        testTask?.cancel()
        test = nil
    }

    private func runTest() {
        guard let (connection, password) = filled else { return }
        resetTest()
        test = .loading
        testTask = Task {
            let result: DatabaseModel.Load<String>
            do {
                result = .loaded(try await PostgresBrowser.test(connection, password: password))
            } catch {
                result = .failed(error.localizedDescription)
            }
            if !Task.isCancelled { test = result }
        }
    }

    private func save() {
        guard let (connection, password) = filled else { return }
        model.save(connection, password: password)
        onClose()
    }
}
