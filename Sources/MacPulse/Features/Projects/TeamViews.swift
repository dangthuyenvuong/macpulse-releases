import MacPulseCore
import SwiftUI

private struct MemberAvatar: View {
    let member: ProjectMember
    var side: CGFloat = 28

    var body: some View {
        AsyncImage(url: member.avatarURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(member.displayName.prefix(1).uppercased())
                .font(.system(size: side * 0.45, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.segmentInactive)
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// The project's members under the boards; a click opens the list.
struct TeamSidebarRow: View {
    let model: ProjectsViewModel
    @State private var shown: Shown?

    /// The project the sheet was opened for.
    private struct Shown: Identifiable {
        let id: UUID
    }

    var body: some View {
        if let project = model.selectedProject, model.workBoards != nil {
            let members = model.team.teams[project.id]?.active ?? []
            Button {
                shown = Shown(id: project.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.2").foregroundStyle(Theme.secondaryText)
                    Text("Thành viên")
                    Spacer(minLength: 4)
                    HStack(spacing: -5) {
                        ForEach(members.prefix(3)) { MemberAvatar(member: $0, side: 18) }
                    }
                    Text("\(members.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
            .sheet(item: $shown) { shown in
                TeamSheet(model: model, project: shown.id) { self.shown = nil }
            }
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.environment["MACPULSE_BOARD_SCREEN"] == "members" {
                    shown = Shown(id: project.id)
                }
            }
            #endif
        }
    }
}

private struct TeamSheet: View {
    let model: ProjectsViewModel
    let project: UUID
    let close: () -> Void

    @State private var name = ""
    /// What the field was last given: only a name typed over it is saved, so an
    /// untouched field never undoes a change that arrived from elsewhere.
    @State private var shownName = ""
    @State private var login = ""
    @State private var adding = false
    @State private var removing: ProjectMember?
    @FocusState private var editingName: Bool

    private var team: TeamModel { model.team }
    private var current: ProjectTeam { team.teams[project] ?? ProjectTeam() }
    private var storedName: String { current.project?.name ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dự án và thành viên").font(.headline)
            TextField("Tên dự án", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($editingName)
                .onSubmit(saveName)
            if let repository = current.project?.repository, !repository.isEmpty {
                Text(repository)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .textSelection(.enabled)
            }
            list
            HStack {
                TextField("Tên đăng nhập GitHub", text: $login)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Thêm", action: add)
                    .disabled(adding || login.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let problem = team.problems[project] {
                Text(problem).font(.system(size: 11)).foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if team.account == nil, let problem = team.accountProblem {
                HStack(alignment: .firstTextBaseline) {
                    Text("Chưa lấy được tài khoản GitHub của bạn. \(problem)")
                        .font(.system(size: 11)).foregroundStyle(Theme.yellow)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Thử lại") { Task { await team.load(project, retry: true) } }
                        .controlSize(.small)
                }
            }
            HStack {
                Text("Lưu trong .macpulse/config, đồng bộ qua Space-ERP.")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                Spacer()
                Button("Đóng", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 460)
        .tooltipHost()
        .task {
            await team.load(project)
            model.boardSync.pokeTeam(project: project)
        }
        // The field takes the focus as the sheet opens, before the name is read.
        .onChange(of: storedName, initial: true) { _, value in
            if name == shownName { name = value }
            shownName = value
        }
        .onChange(of: editingName) { _, editing in
            if !editing { saveName() }
        }
        .onDisappear(perform: saveName)
        .alert(
            "Xóa \(removing?.displayName ?? "") khỏi dự án?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { member in
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) { team.remove(member.login, from: project) }
        } message: { _ in
            Text("Người này cũng bị xóa trên các máy đang đồng bộ dự án.")
        }
    }

    @ViewBuilder private var list: some View {
        if current.active.isEmpty {
            ProjectsEmptyState(
                icon: "person.2", title: "Chưa có thành viên",
                message: "Thêm thành viên bằng tên đăng nhập GitHub."
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(current.active) { member in
                        MemberRow(
                            member: member, isMe: member.id == team.account?.id,
                            setRole: { team.setRole($0, of: member.login, in: project) },
                            remove: { removing = member }
                        )
                    }
                }
            }
        }
    }

    private func saveName() {
        guard name != shownName else { return }
        team.rename(name, in: project)
    }

    private func add() {
        let value = login
        guard !adding, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        adding = true
        Task {
            if await team.add(value, to: project) { login = "" }
            adding = false
        }
    }
}

private struct MemberRow: View {
    let member: ProjectMember
    let isMe: Bool
    let setRole: (String) -> Void
    let remove: () -> Void

    @State private var role = ""
    @State private var shownRole = ""
    @FocusState private var editingRole: Bool

    var body: some View {
        HStack(spacing: 10) {
            MemberAvatar(member: member)
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "\(member.displayName) (bạn)" : member.displayName).lineLimit(1)
                Text("@\(member.login)")
                    .font(.system(size: 11)).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            TextField("Vai trò", text: $role)
                .textFieldStyle(.roundedBorder)
                .frame(width: 140)
                .focused($editingRole)
                .onSubmit(save)
            IconButton(title: "Xóa khỏi dự án", icon: "person.badge.minus", action: remove)
        }
        .padding(8)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
        .onChange(of: member.role, initial: true) { _, value in
            if role == shownRole { role = value }
            shownRole = value
        }
        .onChange(of: editingRole) { _, editing in
            if !editing { save() }
        }
        // Closing the sheet leaves no time to move the focus away first.
        .onDisappear(perform: save)
    }

    private func save() {
        if role != shownRole { setRole(role) }
    }
}
