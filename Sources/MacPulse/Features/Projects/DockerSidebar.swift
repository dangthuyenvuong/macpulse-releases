import AppKit
import MacPulseCore
import SwiftUI

private struct ComposeGroup: Identifiable, Sendable {
    let file: String
    var names: [String] = []
    var services: [ComposeService] = []
    var error: String?
    var id: String { file }

    /// The declared services once; only their containers are read again and again.
    static func read(_ file: String, names: [String]?) -> ComposeGroup {
        var group = ComposeGroup(file: file)
        do {
            group.names = try names ?? DockerCompose.serviceNames(of: file)
            group.services = DockerCompose.merge(names: group.names, containers: [])
            group.services = DockerCompose.merge(names: group.names, containers: try DockerCompose.containers(of: file))
        } catch {
            group.error = error.localizedDescription
        }
        return group
    }
}

private enum ServiceAction: Sendable {
    case start, startAll, stop, restart

    var failure: String {
        switch self {
        case .start, .startAll: "chạy"
        case .stop: "dừng"
        case .restart: "khởi động lại"
        }
    }

    func run(_ service: String, of file: String) throws {
        switch self {
        case .start: try DockerCompose.start(service, of: file)
        case .startAll: try DockerCompose.startAll(of: file)
        case .stop: try DockerCompose.stop(service, of: file)
        case .restart: try DockerCompose.restart(service, of: file)
        }
    }
}

/// The services of the Compose files picked for the project. Starting and stopping run in the
/// background; a click on a service follows its log, which like a shell opens a terminal.
struct DockerSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject
    let reload: Int

    @State private var groups: [ComposeGroup]?
    /// Services being changed, and what went wrong with one.
    @State private var busy: Set<String> = []
    @State private var failure: String?

    private var files: [String] { project.composeFiles ?? [] }

    var body: some View {
        Group {
            if files.isEmpty {
                ProjectsEmptyState(
                    icon: "shippingbox",
                    title: "Chưa chọn file Compose",
                    message: "Chọn file compose trong thư mục dự án để xem các service.",
                    actionTitle: "Chọn file…",
                    action: { model.addComposeFiles(to: project) }
                )
            } else if let groups {
                list(groups)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: "\(reload) \(files.joined(separator: "\n"))") { await watch() }
    }

    private func list(_ groups: [ComposeGroup]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let failure { message(failure) }
                ForEach(groups.filter { files.contains($0.file) }) { group in
                    // Its own stack: files often declare services of the same name.
                    VStack(alignment: .leading, spacing: 0) {
                        header(group)
                        if let error = group.error { message(error) }
                        ForEach(group.services) { row($0, of: group.file) }
                    }
                }
                addButton
            }
            .padding(.bottom, 24)
        }
    }

    private func header(_ group: ComposeGroup) -> some View {
        let file = group.file
        return HStack(spacing: 6) {
            Text(title(of: file))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if busy.contains(file + "\n") {
                ProgressView().controlSize(.small).frame(width: 22, height: 22)
            } else {
                IconButton(title: "Chạy tất cả", icon: "play.fill", iconSize: 10, tint: Theme.green, side: 22) {
                    change("", of: file, .startAll)
                }
                .disabled(group.services.allSatisfy(\.isRunning))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Bỏ khỏi danh sách") { model.removeComposeFile(file, from: project) }
        }
    }

    private var addButton: some View {
        Button {
            model.addComposeFiles(to: project)
        } label: {
            Label("Thêm file compose…", systemImage: "plus")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.top, 10)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Theme.red)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }

    private func row(_ service: ComposeService, of file: String) -> some View {
        let key = file + "\n" + service.name
        let isBusy = busy.contains(key) || busy.contains(file + "\n")
        let detail = (service.ports.map { ":\($0)" }
            + [service.status.isEmpty ? "Chưa chạy" : service.status]).joined(separator: " · ")
        let mark = mark(service.condition)
        return HStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: mark.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mark.color)
                    .frame(width: 13)
                    .accessibilityLabel(mark.label)
                VStack(alignment: .leading, spacing: 1) {
                    Text(service.name).font(.system(size: 12.5)).lineLimit(1)
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if service.state != nil { open(DockerCompose.logs, service.name, of: file) }
            }
            .tooltip(service.state == nil ? "Chưa có log" : "Xem log")

            if isBusy {
                ProgressView().controlSize(.small).frame(width: 22, height: 22)
            } else if service.isRunning {
                IconButton(title: "Dừng", icon: "stop.fill", iconSize: 10, tint: Theme.red, side: 22) {
                    change(service.name, of: file, .stop)
                }
            } else {
                IconButton(title: "Chạy", icon: "play.fill", iconSize: 10, tint: Theme.green, side: 22) {
                    change(service.name, of: file, .start)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .contextMenu { menu(service, of: file, isBusy: isBusy) }
    }

    @ViewBuilder
    private func menu(_ service: ComposeService, of file: String, isBusy: Bool) -> some View {
        Group {
            if service.isRunning {
                Button("Dừng") { change(service.name, of: file, .stop) }
                Button("Khởi động lại") { change(service.name, of: file, .restart) }
            } else {
                Button("Chạy") { change(service.name, of: file, .start) }
            }
        }
        .disabled(isBusy)
        Divider()
        Button("Xem log") { open(DockerCompose.logs, service.name, of: file) }
            .disabled(service.state == nil)
        Button("Mở shell") { open(DockerCompose.shell, service.name, of: file) }
            .disabled(service.state != "running")
        Divider()
        Button("Sao chép tên") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(service.name, forType: .string)
        }
    }

    private func mark(_ condition: ComposeService.Condition) -> (icon: String, color: Color, label: String) {
        switch condition {
        case .running: ("checkmark.circle.fill", Theme.green, "Đang chạy")
        case .starting: ("arrow.triangle.2.circlepath.circle.fill", Theme.yellow, "Đang khởi động")
        case .paused: ("pause.circle.fill", Theme.yellow, "Tạm dừng")
        case .failed: ("exclamationmark.circle.fill", Theme.red, "Lỗi")
        case .stopped: ("stop.circle.fill", Theme.secondaryText, "Đã dừng")
        case .notCreated: ("circle.dashed", Theme.tertiaryText, "Chưa chạy")
        }
    }

    /// The file's path from the root that holds it.
    private func title(of file: String) -> String {
        let root = model.folders(of: project).map(\.path).first { file.hasPrefix($0 + "/") }
        guard let root else { return file }
        return URL(fileURLWithPath: root).lastPathComponent + file.dropFirst(root.count)
    }

    private func open(
        _ command: (String, String, String) -> RunCommand, _ service: String, of file: String
    ) {
        guard let docker = DockerCompose.executable() else { return }
        failure = nil
        model.openDocker(command(service, file, docker), in: project)
    }

    private func change(_ service: String, of file: String, _ action: ServiceAction) {
        let key = file + "\n" + service
        guard busy.insert(key).inserted else { return }
        failure = nil
        Task {
            do {
                // Off the cooperative threads: a first start can wait minutes for its image.
                try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                    DispatchQueue.global(qos: .userInitiated).async {
                        done.resume(with: Result { try action.run(service, of: file) })
                    }
                }
            } catch {
                let target = service.isEmpty ? title(of: file) : service
                failure = "Không \(action.failure) được \(target): \(error.localizedDescription)"
            }
            await refresh(keepingNames: true)
            busy.remove(key)
        }
    }

    /// Reads the files once, then the containers every few seconds while the view is shown.
    private func watch() async {
        await refresh(keepingNames: false)
        while !Task.isCancelled, !files.isEmpty {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await refresh(keepingNames: true)
        }
    }

    private func refresh(keepingNames: Bool) async {
        let files = files
        // A file that could not be read is tried again.
        let known = keepingNames
            ? Dictionary((groups ?? []).filter { !$0.names.isEmpty }.map { ($0.file, $0.names) }) { first, _ in first }
            : [:]
        let read = await Task.detached(priority: .utility) {
            files.map { ComposeGroup.read($0, names: known[$0]) }
        }.value
        if !Task.isCancelled { groups = read }
    }
}
