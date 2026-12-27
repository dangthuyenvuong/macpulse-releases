import MacPulseCore
import SwiftUI

/// Links a board of space-erp to a project with the code the web shows.
struct BoardLinkForm: View {
    let link: (_ code: String, _ server: URL) async throws -> Void
    let close: () -> Void

    @State private var code = ""
    /// The server last linked to; production until another one is.
    @State private var server = (AppStateController.shared.state.syncServer ?? BoardLink.defaultServer).absoluteString
    @State private var failure: String?
    @State private var working = false
    @FocusState private var typesCode: Bool

    private var url: URL? {
        URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            BoardLink.allows($0) ? $0 : nil
        }
    }

    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Liên kết với space-erp").font(.headline)
            Text("Mở bảng trên space-erp, chọn “Liên kết MacPulse” rồi dán mã vào đây. Một bảng mới sẽ được thêm vào dự án.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Mã liên kết", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14, design: .monospaced))
                .focused($typesCode)
            HStack {
                Text("Máy chủ").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Dùng mặc định") { server = BoardLink.defaultServer.absoluteString }
                    .controlSize(.small)
                    .disabled(server == BoardLink.defaultServer.absoluteString)
            }
            TextField("https://…", text: $server)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Địa chỉ máy chủ")
            if url == nil {
                Text("Dùng địa chỉ https, hoặc http://localhost cho máy chủ trên máy này.")
                    .font(.system(size: 11)).foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Khóa của bảng được lưu trong .macpulse. Ai đọc được thư mục dự án (kể cả qua git) sẽ xem, sửa, xóa được công việc của bảng.")
                .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Text(failure).font(.system(size: 12)).foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Hủy", action: close).keyboardShortcut(.cancelAction)
                Button("Liên kết") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || trimmedCode.isEmpty || url == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { typesCode = true }
    }

    private func submit() {
        guard let url else { return }
        working = true
        failure = nil
        Task {
            do {
                try await link(trimmedCode, url)
                AppStateController.shared.state.syncServer = url == BoardLink.defaultServer ? nil : url
                close()
            } catch SyncError.notFound {
                failure = "Mã không đúng, đã dùng hoặc đã hết hạn."
            } catch {
                failure = error.localizedDescription
            }
            working = false
        }
    }
}
