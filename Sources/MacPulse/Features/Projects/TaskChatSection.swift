import AppKit
import MacPulseCore
import SwiftUI

/// The AI chats of one task, in its window.
struct TaskChatSection: View {
    let model: ProjectsViewModel
    let project: UUID
    let task: UUID
    let archived: Bool
    /// Saves the task and hands it over, in a worktree or not.
    let assign: (ChatApp, Bool) -> Void

    @State private var choices: [ChatSession] = []
    @State private var choosingApp = false
    @State private var choosingChat = false
    @State private var commits: [TaskCommit] = []
    @State private var worktreeState: TaskWorktreeState?
    @AppStorage("tasks.useWorktree") private var useWorktree = true

    private var chats: [TaskChat] { model.links(of: project).chats(of: task) }
    private var worktree: TaskWorktree? { model.links(of: project).worktree(of: task) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Công việc AI").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            ForEach(chats, id: \.self) { row($0) }
            HStack(spacing: 14) {
                button("Giao cho AI", "sparkles") { choosingApp = true }
                    .popover(isPresented: $choosingApp, arrowEdge: .bottom) { appPicker }
                    .disabled(archived)
                button("Gắn chat có sẵn", "link") { choosingChat = true }
                    .popover(isPresented: $choosingChat, arrowEdge: .bottom) { chatPicker }
            }
            if let worktree { worktreeBox(worktree) }
            if !commits.isEmpty {
                commitList
            } else if !chats.isEmpty {
                Text("Chưa có commit. Khi commit ở Source Control, chọn công việc này ở ô Task.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.top, 6)
            }
        }
        // Again when a chat is linked, so that it has its title.
        .task(id: chats) { choices = await model.taskChatChoices(of: project) }
        .task(id: task) {
            while !Task.isCancelled {
                commits = await model.commits(ofTask: task, project: project)
                if let worktree { worktreeState = await model.worktreeState(worktree) }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func worktreeBox(_ worktree: TaskWorktree) -> some View {
        let busy = model.busyTasks.contains(task)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Worktree").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 8)
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.secondaryText)
                Text(worktree.branch).lineLimit(1).textSelection(.enabled)
                Spacer(minLength: 8)
                Text(summary(of: worktree)).foregroundStyle(Theme.secondaryText)
            }
            .font(.system(size: 13))
            .frame(minHeight: 26)
            HStack(spacing: 14) {
                button("Mở để test", "play") { model.openWorktree(worktree, from: project) }
                    .disabled(worktreeState == nil)
                button("Merge vào \(worktree.base)", "arrow.triangle.merge") {
                    model.mergeWorktree(worktree, task: task, project: project)
                }
                .disabled(busy || worktreeState == nil)
                button("Dọn worktree", "trash") {
                    model.removeWorktree(worktree, task: task, project: project)
                }
                .disabled(busy)
                if busy { ProgressView().controlSize(.small) }
            }
        }
    }

    private func summary(of worktree: TaskWorktree) -> String {
        guard let state = worktreeState else { return "Không thấy thư mục" }
        if state.uncommitted > 0 { return "\(state.uncommitted) file chưa commit" }
        return state.ahead > 0 ? "\(state.ahead) commit chưa merge" : "Không có gì chờ merge"
    }

    private var commitList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Commit").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 8)
            ForEach(commits) { item in
                HStack(spacing: 8) {
                    Text(item.commit.id.prefix(7)).font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                    Text(item.commit.subject).lineLimit(1).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Text([item.repository, item.commit.relativeDate].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(Theme.secondaryText)
                    IconButton(title: "Sao chép mã commit", icon: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.commit.id, forType: .string)
                    }
                }
                .font(.system(size: 13))
                .frame(minHeight: 26)
            }
        }
    }

    private func button(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .frame(minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ chat: TaskChat) -> some View {
        let known = choices.first { $0.id == chat.id }
        let state = model.state(of: chat)
        return HStack(spacing: 8) {
            TaskChatMark(state: state)
            Text("\(chat.chatApp?.title ?? chat.app) · \(known?.title ?? "Chat")")
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(state.title).foregroundStyle(Theme.secondaryText)
            Button("Mở") { model.openTaskChat(chat, known: known, project: project) }
            IconButton(title: "Gỡ chat khỏi công việc", icon: "xmark") {
                model.unlinkChat(chat, project: project)
            }
        }
        .font(.system(size: 13))
        .frame(minHeight: 28)
    }

    private var appPicker: some View {
        VStack(spacing: 2) {
            ForEach(ChatApp.allCases, id: \.self) { app in
                WorkMenuRow(title: app.title, icon: "bubble.left") {
                    choosingApp = false
                    assign(app, useWorktree)
                }
            }
            if worktree == nil {
                Toggle("Làm trong worktree riêng", isOn: $useWorktree)
                    .toggleStyle(.checkbox).font(.system(size: 12)).padding(.top, 6)
            }
            Text("Nội dung được điền sẵn, bạn tự bấm gửi.")
                .font(.system(size: 11)).foregroundStyle(Theme.tertiaryText).padding(6)
        }
        .padding(6)
        .frame(width: 220)
    }

    private var chatPicker: some View {
        let free = choices.filter { !chats.contains(TaskChat(app: $0.app, id: $0.id)) }.prefix(20)
        return ScrollView {
            VStack(spacing: 2) {
                if free.isEmpty {
                    Text("Không có chat nào").font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText).padding(8)
                }
                ForEach(Array(free)) { chat in
                    WorkMenuRow(title: "\(chat.app.title) · \(chat.title)", icon: "bubble.left") {
                        choosingChat = false
                        model.linkChat(chat, to: task, project: project)
                    }
                }
            }
            .padding(6)
        }
        .frame(width: 360)
        .frame(maxHeight: 320)
    }
}

/// The same signs the chat list uses, small enough for a card.
struct TaskChatMark: View {
    let state: TaskChatState

    var body: some View {
        Group {
            switch state {
            case .waiting: WaitingBadge(count: 1)
            case .working:
                Image(systemName: "sparkle").foregroundStyle(Theme.chatBusy)
                    .symbolEffect(.pulse)
            case .unread: Circle().fill(Theme.chatBusy).frame(width: 7, height: 7)
            case .idle: Image(systemName: "sparkle").foregroundStyle(Theme.secondaryText)
            }
        }
        .font(.system(size: 11))
        .frame(minWidth: 14)
        .accessibilityLabel("AI: \(state.title)")
    }
}
