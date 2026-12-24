import AppKit
import MacPulseCore
import SwiftUI

/// The separate window for pinning a site. An AppKit window, so it is never
/// reopened by itself at the next launch.
@MainActor
enum AddWebsiteWindow {
    private static var window: NSWindow?

    static func show(onCreate: @escaping (Website) -> Void) {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let form = AddWebsiteForm(
            onCreate: { website in
                window?.close()
                onCreate(website)
            },
            onCancel: { window?.close() }
        )
        let created = NSWindow(contentViewController: NSHostingController(rootView: form))
        created.title = "Thêm Website"
        created.styleMask = [.titled, .closable]
        created.isReleasedWhenClosed = false
        created.center()
        window = created
        created.makeKeyAndOrderFront(nil)
    }
}

private struct AddWebsiteForm: View {
    let onCreate: (Website) -> Void
    let onCancel: () -> Void

    @State private var address = ""
    @State private var name = ""
    @State private var nameIsEdited = false
    @State private var browserSignIn = false
    @State private var scanned: SiteScanner.Result?
    @State private var isScanning = false
    @State private var message: String?
    @FocusState private var addressIsFocused: Bool

    private var url: URL? { WebsiteMetadata.url(from: address) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Địa chỉ website") {
                TextField("ví dụ: github.com", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .focused($addressIsFocused)
                    .onSubmit(create)
            }

            HStack(spacing: 12) {
                WebsiteIcon(name: name, data: icon, size: 44)

                field("Tên") {
                    TextField("Tên hiển thị", text: Binding(
                        get: { name },
                        set: {
                            name = $0
                            nameIsEdited = !$0.isEmpty
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(create)
                }
            }

            Toggle(isOn: $browserSignIn) {
                Text("Đăng nhập Google qua trình duyệt")
                Text("Chỉ cho website của bạn đã hỗ trợ (docs/app-sign-in.md).")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
            }
            .toggleStyle(.checkbox)

            HStack(spacing: 6) {
                if isScanning {
                    ProgressView().controlSize(.small)
                    Text("Đang quét trang…")
                } else if let message {
                    Text(message)
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.secondaryText)
            .frame(height: 18)

            HStack {
                Spacer()
                Button("Hủy", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Tạo", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(url == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .preferredColorScheme(.dark)
        .onAppear { addressIsFocused = true }
        .task(id: url) { await scan() }
    }

    /// The scanned icon, unless the address has since changed.
    private var icon: Data? {
        scanned?.url == url ? scanned?.icon : nil
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            content()
        }
    }

    private func scan() async {
        isScanning = false
        message = nil
        if !nameIsEdited { name = "" }
        guard let url else { return }
        // Waits for typing to pause; a newer address cancels this task.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        isScanning = true
        do {
            let result = try await SiteScanner.scan(url)
            guard !Task.isCancelled else { return }
            scanned = result
            if !nameIsEdited { name = result.name }
            if result.icon == nil { message = "Trang không có icon, sẽ dùng chữ cái đầu." }
        } catch {
            guard !Task.isCancelled else { return }
            message = "Không quét được trang. Bạn vẫn có thể đặt tên và tạo."
            if !nameIsEdited { name = url.host ?? "" }
        }
        isScanning = false
    }

    private func create() {
        let title = name.trimmingCharacters(in: .whitespaces)
        guard let url, !title.isEmpty else { return }
        onCreate(Website(
            name: title, url: url, icon: icon, browserSignIn: browserSignIn ? true : nil
        ))
    }
}

struct WebsiteIcon: View {
    let name: String
    let data: Data?
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)

        if let data, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .padding(size * 0.08)
                .frame(width: size, height: size)
                // Dark icons stay visible on the dark rail.
                .background(Color.white.opacity(0.92), in: shape)
        } else {
            Text(name.first.map { String($0).uppercased() } ?? "?")
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Theme.iconBlue, in: shape)
        }
    }
}
