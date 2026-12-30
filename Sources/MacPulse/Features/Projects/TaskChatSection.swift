import AppKit
import MacPulseCore
import SwiftUI

/// The AI chats of one task, in its window.
struct TaskChatSection: View {
    let model: ProjectsViewModel
    let project: UUID
    let task: UUID
    let archived: Bool
    /// Set while the task waits for review. Offered only while it has no commit.
    let commit: (() -> Void)?
    /// Saves the task and opens the chosen app for it, in a worktree or not.
    /// With options it runs in the background instead.
    let run: (ChatApp, Bool, BackgroundOptions?) -> Void

    @State private var choices: [ChatSession] = []
    @State private var choosingApp = false
    @State private var choosingChat = false
    /// Nil until first read, so that nothing is offered before it is known.
    @State private var commits: [TaskCommit]?
    @State private var worktreeState: TaskWorktreeState?
    @AppStorage("tasks.useWorktree") private var useWorktree = true
    @AppStorage("tasks.background") private var useBackground = true
    @AppStorage("tasks.model") private var lastModel = ""
    @AppStorage("tasks.effort") private var lastEffort = ""
    @AppStorage("tasks.permission") private var lastPermission = "auto"
    @State private var code = ""

    private var chats: [TaskChat] { model.links(of: project).chats(of: task) }
    private var worktree: TaskWorktree? { model.links(of: project).worktree(of: task) }
    private var assignment: TaskAssignment? { model.links(of: project).assignment(of: task) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Công việc AI").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            ForEach(chats, id: \.self) { row($0) }
            if let assignment, let app = assignment.chatApp, !archived {
                assignmentBox(assignment, app: app)
            }
            HStack(spacing: 8) {
                TaskActionButton(title: "Giao cho AI", icon: "sparkles", tint: TaskTint.assign) { choosingApp = true }
                    .popover(isPresented: $choosingApp, arrowEdge: .bottom) { appPicker }
                    .disabled(archived)
                TaskActionButton(title: "Gắn chat có sẵn", icon: "link", tint: TaskTint.link) { choosingChat = true }
                    .popover(isPresented: $choosingChat, arrowEdge: .bottom) { chatPicker }
            }
            if let worktree { worktreeBox(worktree) }
            commitSection
        }
        #if DEBUG
        .task {
            guard ProcessInfo.processInfo.environment["MACPULSE_TASK_EXECUTE"] == "1",
                  let assignment, let app = assignment.chatApp else { return }
            run(app, assignment.inWorktree, assignment.background)
        }
        #endif
        // Again when a chat is linked, so that it has its title.
        .task(id: chats) { choices = await model.taskChatChoices(of: project) }
        // Again right after a merge or a new worktree, not at the next round.
        .task(id: Refresh(task: task, worktree: worktree, busy: model.busyTasks.contains(task))) {
            while !Task.isCancelled {
                commits = await model.commits(ofTask: task, project: project)
                if let worktree { worktreeState = await model.worktreeState(worktree) }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// The chosen AI, what can still be set, and the button that runs it.
    private func assignmentBox(_ assignment: TaskAssignment, app: ChatApp) -> some View {
        let busy = model.busyTasks.contains(task)
        let background = app == .claude && !(assignment.opensInApp ?? !useBackground)
        let options = assignment.background ?? BackgroundOptions(
            model: lastModel.isEmpty ? nil : lastModel, effort: lastEffort.isEmpty ? nil : lastEffort,
            permission: lastPermission
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ChatAppIcon(app: app, size: 16)
                Text(app.title)
                Spacer(minLength: 8)
                Text("Chưa chạy").foregroundStyle(Theme.secondaryText)
                IconButton(title: "Bỏ giao việc", icon: "xmark") {
                    model.setAssignment(nil, task: task, project: project)
                }
                .disabled(busy)
            }
            .font(.system(size: 13))
            if worktree == nil {
                Toggle("Làm trong worktree riêng", isOn: Binding(
                    get: { assignment.inWorktree },
                    set: {
                        useWorktree = $0
                        change(assignment) { $0.inWorktree = useWorktree }
                    }
                ))
                .toggleStyle(.checkbox).font(.system(size: 12))
                .disabled(busy)
            }
            if app == .claude {
                Toggle("Chạy nền (không cần bấm gửi)", isOn: Binding(
                    get: { background },
                    set: { on in
                        useBackground = on
                        change(assignment) { $0.opensInApp = !on }
                    }
                ))
                .toggleStyle(.checkbox).font(.system(size: 12))
                .disabled(busy)
                if background { optionPickers(assignment, options).disabled(busy) }
            }
            if background, let problem = model.backgroundProblems[task] { problemBox(problem) }
            HStack(spacing: 8) {
                TaskActionButton(title: "Thực thi", icon: "play.fill", tint: Theme.selection, prominent: true) {
                    run(app, assignment.inWorktree, background ? options : nil)
                }
                .disabled(busy)
                if busy { ProgressView().controlSize(.small) }
                Text(background
                    ? "Claude Code làm ngay ở chế độ nền, có Remote Control. Bấm “Mở” để xem trong app Claude."
                    : "Mở \(app.appName) với nội dung điền sẵn, bạn tự bấm gửi.")
                    .font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .padding(.bottom, 4)
    }

    private func change(_ assignment: TaskAssignment, _ edit: (inout TaskAssignment) -> Void) {
        var new = assignment
        edit(&new)
        model.setAssignment(new, task: task, project: project)
    }

    private func optionPickers(_ assignment: TaskAssignment, _ options: BackgroundOptions) -> some View {
        func binding(_ value: String, _ set: @escaping (inout BackgroundOptions, String) -> Void) -> Binding<String> {
            Binding(get: { value }, set: { new in
                var changed = options
                set(&changed, new)
                lastModel = changed.model ?? ""
                lastEffort = changed.effort ?? ""
                lastPermission = changed.permission
                change(assignment) { $0.background = changed }
            })
        }
        return HStack(spacing: 12) {
            Picker("Model", selection: binding(options.model ?? "") { $0.model = $1.isEmpty ? nil : $1 }) {
                Text("Mặc định").tag("")
                ForEach(BackgroundOptions.models, id: \.self) { Text($0.capitalized).tag($0) }
            }
            Picker("Effort", selection: binding(options.effort ?? "") { $0.effort = $1.isEmpty ? nil : $1 }) {
                Text("Mặc định").tag("")
                ForEach(BackgroundOptions.efforts, id: \.self) { Text($0).tag($0) }
            }
            Picker("Quyền", selection: binding(options.permission) { $0.permission = $1 }) {
                ForEach(BackgroundOptions.permissions, id: \.self) { Text(Self.permissionTitle($0)).tag($0) }
            }
        }
        .pickerStyle(.menu)
        .controlSize(.small)
        .font(.system(size: 12))
    }

    private static func permissionTitle(_ mode: String) -> String {
        switch mode {
        case "auto": "Tự động"
        case "acceptEdits": "Tự sửa file, hỏi khi chạy lệnh"
        case "plan": "Chỉ lập kế hoạch"
        case "manual": "Luôn hỏi"
        default: "Bỏ qua mọi quyền"
        }
    }

    /// What stopped the background run, with the button that fixes it.
    @ViewBuilder
    private func problemBox(_ problem: BackgroundProblem) -> some View {
        let login = model.claudeLogin
        VStack(alignment: .leading, spacing: 8) {
            switch problem {
            case .noCLI:
                Text("Không thấy Claude Code đủ mới để chạy nền. Cài hoặc cập nhật rồi bấm Thực thi lại:")
                commandText("curl -fsSL https://claude.ai/install.sh | bash")
            case .signedOut(let cli):
                Text("Claude Code (dòng lệnh) chưa đăng nhập. Nó đăng nhập riêng với app Claude.")
                commandText(cli.commandLine(["auth", "login"]))
                HStack(spacing: 8) {
                    if login.isRunning {
                        ProgressView().controlSize(.small)
                        Text("Đăng nhập trong trình duyệt…")
                        if let url = login.url {
                            TaskActionButton(title: "Mở lại trang", icon: "safari", tint: TaskTint.test) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        TaskActionButton(title: "Hủy", icon: "xmark", tint: TaskTint.remove) { login.cancel() }
                    } else {
                        TaskActionButton(title: "Chạy đăng nhập", icon: "play.fill", tint: Theme.selection, prominent: true) {
                            model.signInClaude(cli, task: task)
                        }
                    }
                }
                if login.isRunning {
                    HStack(spacing: 8) {
                        TextField("Dán mã nếu trang đăng nhập đưa mã", text: $code)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { send(code: login) }
                        TaskActionButton(title: "Gửi mã", icon: "return", tint: TaskTint.test) { send(code: login) }
                    }
                }
                if let error = login.error { Text(error).foregroundStyle(Theme.red) }
            case .untrusted(let cli, let folder):
                Text("Claude Code chưa được phép làm việc ở \(folder). Mở terminal, chọn đồng ý tin cậy thư mục, "
                    + "thoát bằng /exit rồi bấm Thực thi lại.")
                commandText(cli.commandLine([]))
                TaskActionButton(title: "Chạy trong terminal", icon: "terminal", tint: Theme.selection, prominent: true) {
                    model.trustFolder(folder, cli: cli, task: task, project: project)
                }
            case .failed(let message):
                Text("Không chạy nền được:").foregroundStyle(Theme.red)
                commandText(message)
            }
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.yellow.opacity(0.35)) }
    }

    private func send(code login: ClaudeLogin) {
        login.submit(code: code)
        code = ""
    }

    private func commandText(_ command: String) -> some View {
        Text(command)
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The task's commits, or the way to make the first one.
    @ViewBuilder
    private var commitSection: some View {
        if let commits, !commits.isEmpty || commit != nil || !chats.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Commit").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, 8)
                if !commits.isEmpty {
                    commitList(commits)
                } else if let commit {
                    HStack(spacing: 8) {
                        TaskActionButton(
                            title: "Commit và push main", icon: "arrow.up", tint: Theme.selection, prominent: true,
                            action: commit
                        )
                        .disabled(model.busyTasks.contains(task))
                        if model.busyTasks.contains(task) { ProgressView().controlSize(.small) }
                        Text("Chưa có commit.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .frame(minHeight: 28)
                } else {
                    Text("Chưa có commit. Nút commit hiện ở đây khi công việc ở cột “Kiểm tra lại”.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
    }

    private struct Refresh: Equatable {
        let task: UUID
        let worktree: TaskWorktree?
        let busy: Bool
    }

    private func worktreeBox(_ worktree: TaskWorktree) -> some View {
        let busy = model.busyTasks.contains(task)
        let merged = worktreeState?.merged == true
        let unpushed = worktreeState?.unpushed == true
        return VStack(alignment: .leading, spacing: 6) {
            Text("Worktree").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 8)
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.secondaryText)
                Text(worktree.branch).lineLimit(1).textSelection(.enabled)
                Spacer(minLength: 8)
                statusBadge(of: worktree)
            }
            .font(.system(size: 13))
            .frame(minHeight: 26)
            if merged { mergedNotice(worktree, unpushed: unpushed) }
            HStack(spacing: 8) {
                TaskActionButton(title: "Mở để test", icon: "play.fill", tint: TaskTint.test) {
                    model.openWorktree(worktree, from: project)
                }
                .disabled(worktreeState == nil)
                // Once merged there is only the push left, when that failed.
                if !merged || unpushed {
                    TaskActionButton(
                        title: merged ? "Push \(worktree.base)" : "Merge vào \(worktree.base)",
                        icon: merged ? "arrow.up" : "arrow.triangle.merge", tint: TaskTint.merge
                    ) {
                        model.mergeWorktree(worktree, task: task, project: project)
                    }
                    .disabled(busy || worktreeState == nil)
                }
                TaskActionButton(
                    title: "Dọn worktree", icon: "trash", tint: TaskTint.remove, prominent: merged && !unpushed
                ) {
                    model.removeWorktree(worktree, task: task, project: project)
                }
                .disabled(busy)
                if busy { ProgressView().controlSize(.small) }
            }
        }
    }

    private func statusBadge(of worktree: TaskWorktree) -> some View {
        let (text, color): (String, Color) = if let state = worktreeState {
            if state.uncommitted > 0 {
                ("\(state.uncommitted) file chưa commit", Theme.yellow)
            } else if state.ahead > 0 {
                ("\(state.ahead) commit chưa merge", TaskTint.test)
            } else if state.merged {
                state.unpushed ? ("Đã merge, chưa push", Theme.yellow) : ("Đã merge", Theme.green)
            } else {
                ("Chưa có thay đổi", Theme.secondaryText)
            }
        } else {
            ("Không thấy thư mục", Theme.red)
        }
        return Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(color.opacity(0.16), in: Capsule())
            .fixedSize()
    }

    private func mergedNotice(_ worktree: TaskWorktree, unpushed: Bool) -> some View {
        let color = unpushed ? Theme.yellow : Theme.green
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: unpushed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(color)
            Text(unpushed
                ? "Đã merge vào \(worktree.base) trên máy nhưng remote chưa có. Push trước rồi dọn worktree."
                : "Đã merge vào \(worktree.base). Bạn nên dọn worktree: thư mục và nhánh này không còn cần nữa.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .padding(10)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.35)) }
    }

    private func commitList(_ commits: [TaskCommit]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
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

    private func row(_ chat: TaskChat) -> some View {
        let known = choices.first { $0.id == chat.id }
        let state = model.state(of: chat)
        return HStack(spacing: 8) {
            TaskChatMark(app: chat.chatApp, state: state)
            Text("\(chat.chatApp?.title ?? chat.app) · \(known.map(model.title) ?? "Chat")")
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(state.title).foregroundStyle(Theme.secondaryText)
            TaskActionButton(title: "Mở", icon: "arrow.up.forward.app", tint: TaskTint.test) {
                model.openTaskChat(chat, known: known, project: project)
            }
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
                    model.setAssignment(
                        TaskAssignment(app: app, inWorktree: assignment?.inWorktree ?? useWorktree),
                        task: task, project: project
                    )
                }
            }
            Text("Chưa mở app. Bấm “Thực thi” khi đã sẵn sàng.")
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
                    WorkMenuRow(title: "\(chat.app.title) · \(model.title(of: chat))", icon: "bubble.left") {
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

/// One color for each kind of thing the buttons of a task do.
private enum TaskTint {
    static let assign = Theme.chatBusy
    static let link = Color(red: 0.72, green: 0.58, blue: 1.0)
    static let test = Color(red: 0.35, green: 0.66, blue: 1.0)
    static let merge = Theme.green
    static let remove = Theme.red
}

private struct TaskActionButton: View {
    let title: String
    let icon: String
    let tint: Color
    /// Filled, for what should be done next.
    var prominent = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(prominent ? Color.white : tint)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(
                    tint.opacity(prominent ? (isHovered ? 1 : 0.8) : (isHovered && isEnabled ? 0.26 : 0.14)),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovered = $0 }
    }
}

/// The app a task was handed to, with the same signs the chat list uses beside it.
struct TaskChatMark: View {
    /// Nil for an app this version does not know.
    let app: ChatApp?
    let state: TaskChatState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The app's own icon says it is at work by moving. With no icon to move,
    /// or "reduce motion" on, a still star says it instead.
    private var iconMoves: Bool { state == .working && app != nil && !reduceMotion }

    var body: some View {
        HStack(spacing: 3) {
            if let app {
                if iconMoves {
                    BreathingChatIcon(app: app, size: 16)
                } else {
                    ChatAppIcon(app: app, size: 16)
                }
            } else {
                Image(systemName: "sparkle")
            }
            switch state {
            case .waiting: WaitingBadge(count: 1)
            case .working:
                if !iconMoves {
                    Image(systemName: "sparkle").foregroundStyle(Theme.chatBusy)
                }
            case .unread: Circle().fill(Theme.chatBusy).frame(width: 7, height: 7)
            case .idle: EmptyView()
            }
        }
        .font(.system(size: 11))
        .frame(minWidth: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app?.title ?? "AI"): \(state.title)")
    }
}
