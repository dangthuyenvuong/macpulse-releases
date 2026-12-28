import AppKit
import MacPulseCore

/// Where the chat of a task stands.
enum TaskChatState {
    // In the order a card picks which of its chats to tell of.
    case waiting, working, unread, idle

    var title: String {
        switch self {
        case .waiting: "Chờ trả lời"
        case .working: "Đang làm"
        case .unread: "Chưa xem"
        case .idle: "Đã nghỉ"
        }
    }
}

/// A commit that names a task.
struct TaskCommit: Identifiable, Equatable, Sendable {
    /// Named only when the project has several.
    let repository: String?
    let commit: GitCommit

    var id: String { (repository ?? "") + commit.id }
}

extension ProjectsViewModel {
    /// The folder a task's chats are started in and listed under.
    private func taskChatFolder(_ app: ChatApp, of project: DevProject) -> String? {
        project.chatProject(for: app) ?? (try? project.loadFolders().first?.path)
    }

    func links(of project: UUID) -> TaskLinks {
        if let known = taskLinks[project] { return known }
        let loaded = try? TaskLinks.load(TaskLinks.file(projectsFile: store.fileURL, project: project))
        return loaded ?? TaskLinks()
    }

    private func changeLinks(of project: UUID, _ change: (inout TaskLinks) -> Void) {
        let file = TaskLinks.file(projectsFile: store.fileURL, project: project)
        do {
            var links = try TaskLinks.load(file)
            change(&links)
            if links != taskLinks[project] { try links.save(file) }
            taskLinks[project] = links
        } catch {
            errorMessage = "Không lưu được liên kết chat: \(error.localizedDescription)"
        }
    }

    /// Opens a new chat with the task filled in. It is linked once the user sends
    /// it. A task that has a worktree keeps working there.
    func assign(_ card: WorkCard, board: UUID, project id: UUID, to app: ChatApp, inWorktree: Bool) {
        guard let project = list.known.first(where: { $0.id == id }),
              let storage = boardStore(of: id),
              let folder = taskChatFolder(app, of: project) else { return }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil else {
            errorMessage = "Chưa cài app \(app.appName)."
            return
        }
        if project.chatProject(for: app) == nil { setChatProject(folder, app: app, for: id) }
        let existing = links(of: id).worktree(of: card.id)
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        guard existing == nil, inWorktree else {
            openChat(card, board: board, project: id, app: app, folder: folder, storage: storage, worktree: existing)
            return
        }
        guard busyTasks.insert(card.id).inserted else { return }
        let title = card.title, task = card.id
        Task {
            defer { busyTasks.remove(task) }
            do {
                let worktree = try await Task.detached {
                    guard let repository = GitRepository.find(from: folder) else {
                        throw GitError("\(folder) không phải repository git.")
                    }
                    return try repository.addTaskWorktree(title: title, task: task)
                }.value
                changeLinks(of: id) { $0.setWorktree(worktree, of: task) }
                openChat(card, board: board, project: id, app: app, folder: folder, storage: storage, worktree: worktree)
            } catch {
                report("Không tạo được worktree", error.localizedDescription)
            }
        }
    }

    private func openChat(
        _ card: WorkCard, board: UUID, project id: UUID, app: ChatApp, folder: String,
        storage: WorkBoardStore, worktree: TaskWorktree?
    ) {
        // `.macpulse/boards`, so the rules are beside it.
        let prompt = TaskPrompt.text(
            for: card,
            taskFile: storage.boardFolder(board).appendingPathComponent("tasks/\(card.id.uuidString).json").path,
            rules: storage.folder.deletingLastPathComponent().appendingPathComponent("AGENTS.md").path,
            worktree: worktree
        )
        guard let url = app.newChatURL(folder: worktree?.path ?? folder, prompt: prompt) else { return }
        changeLinks(of: id) { $0.expect(card.id) }
        if NSWorkspace.shared.open(url), docksChat { ClaudeDock.shared.placeWhenReady() }
    }

    /// Links the chats whose first message names a task that was handed over.
    func adoptTaskChats(_ found: [String: UUID], app: ChatApp) {
        guard !found.isEmpty else { return }
        for project in list.projects {
            var links = links(of: project.id)
            var started: [UUID] = []
            for (session, task) in found where links.adopt(TaskChat(app: app, id: session), to: task) {
                started.append(task)
            }
            if links != taskLinks[project.id] { taskLinks[project.id] = links }
            guard !started.isEmpty else { continue }
            do {
                try links.save(TaskLinks.file(projectsFile: store.fileURL, project: project.id))
            } catch {
                errorMessage = "Không lưu được liên kết chat: \(error.localizedDescription)"
            }
            startTasks(started, in: project.id)
        }
    }

    private func startTasks(_ tasks: [UUID], in project: UUID) {
        guard let saved = try? boardStore(of: project)?.load() else { return }
        _ = updateBoards(of: project, fallback: saved) { data in
            for i in data.boards.indices {
                for task in tasks { data.boards[i].start(task) }
            }
        }
    }

    /// The work of these tasks was committed: their cards are finished and their
    /// chats marked done. A chat that goes on opens again by itself.
    func finishTasks(_ tasks: [UUID], in project: UUID) {
        if let saved = try? boardStore(of: project)?.load() {
            _ = updateBoards(of: project, fallback: saved) { data in
                for i in data.boards.indices {
                    for task in tasks { data.boards[i].finish(task) }
                }
            }
        }
        let links = links(of: project)
        markChatsDone(tasks.flatMap { links.chats(of: $0) })
    }

    func state(of chat: TaskChat) -> TaskChatState {
        guard let app = chat.chatApp else { return .idle }
        if isWaiting(chat.id, app: app) { return .waiting }
        if chatActivity[app]?.contains(where: { $0.id == chat.id && $0.isBusy }) == true { return .working }
        return isUnread(chat.id, app: app) ? .unread : .idle
    }

    /// What a card shows of its chats; nil when it has none.
    func chatState(ofTask task: UUID, in project: UUID) -> TaskChatState? {
        let states = (taskLinks[project]?.chats(of: task) ?? []).map(state)
        return [.waiting, .working, .unread, .idle].first(where: states.contains)
    }

    /// The chats of a project's folders, for their titles and to link one by hand.
    func taskChatChoices(of id: UUID) async -> [ChatSession] {
        guard let project = list.known.first(where: { $0.id == id }) else { return [] }
        var found: [ChatSession] = []
        for app in ChatApp.allCases {
            if let folder = taskChatFolder(app, of: project) {
                found += await catalog(app).sessions(of: folder, pins: chatPins)
            }
        }
        return found.filter { !$0.isArchived }.sorted { $0.lastActivity > $1.lastActivity }
    }

    func linkChat(_ chat: ChatSession, to task: UUID, project: UUID) {
        changeLinks(of: project) { $0.link(TaskChat(app: chat.app, id: chat.id), to: task) }
    }

    func unlinkChat(_ chat: TaskChat, project: UUID) {
        changeLinks(of: project) { $0.unlink(chat) }
    }

    /// Nil when the boards cannot be read.
    func commitTargets(of project: UUID) async -> (open: [WorkCard], finished: [WorkCard])? {
        guard let storage = boardStore(of: project) else { return nil }
        return await Task.detached {
            (try? storage.load()).map {
                ($0.boards.flatMap(\.commitTargets), $0.boards.flatMap(\.finishedCards))
            }
        }.value
    }

    /// The commits of a task, from every repository of the project.
    func commits(ofTask task: UUID, project id: UUID) async -> [TaskCommit] {
        guard let project = list.known.first(where: { $0.id == id }),
              let folders = try? project.loadFolders().map(\.path) else { return [] }
        return await Task.detached {
            var roots: [String] = []
            for folder in folders {
                if let root = GitRepository.find(from: folder)?.root, !roots.contains(root) { roots.append(root) }
            }
            return roots.flatMap { root in
                let name = roots.count > 1 ? URL(fileURLWithPath: root).lastPathComponent : nil
                return GitRepository(root: root).commits(task: task).map { TaskCommit(repository: name, commit: $0) }
            }
        }.value
    }

    // MARK: - Worktrees

    func worktreeState(_ worktree: TaskWorktree) async -> TaskWorktreeState? {
        await Task.detached { GitRepository(root: worktree.path).state(of: worktree) }.value
    }

    /// Shows the worktree as a project tab, with its own files, git and terminals.
    func openWorktree(_ worktree: TaskWorktree, from project: UUID) {
        WorkCardWindow.close(ifFor: project)
        add(URL(fileURLWithPath: worktree.path, isDirectory: true))
        NSApp.windows.first { $0.canBecomeMain && $0.isVisible }?.makeKeyAndOrderFront(nil)
    }

    /// The main checkout of the repository a worktree belongs to.
    private nonisolated static func repository(of worktree: TaskWorktree) throws -> GitRepository {
        let marker = "/.claude/worktrees/"
        guard let range = worktree.path.range(of: marker, options: .backwards) else {
            throw GitError("Đường dẫn worktree không hợp lệ: \(worktree.path)")
        }
        return GitRepository(root: String(worktree.path[..<range.lowerBound]))
    }

    /// Merges a task's branch into the base and pushes, after asking.
    func mergeWorktree(_ worktree: TaskWorktree, task: UUID, project id: UUID) {
        guard confirmTask(
            "Merge “\(worktree.branch)” vào “\(worktree.base)”?",
            "MacPulse kéo \(worktree.base) mới nhất về, merge rồi push lên remote, kể cả các commit trên \(worktree.base) chưa push. Có xung đột thì dừng và không đổi gì.",
            action: "Merge và push"
        ), busyTasks.insert(task).inserted else { return }
        Task {
            defer { busyTasks.remove(task) }
            do {
                let result = try await Task.detached {
                    try Self.repository(of: worktree).merge(worktree)
                }.value
                switch result {
                case .merged(_, let pushError):
                    finishTasks([task], in: id)
                    if let pushError {
                        report("Đã merge trên máy nhưng chưa push được", pushError)
                    }
                case .conflicts(let branch, let files):
                    let list = files.prefix(15).joined(separator: "\n")
                        + (files.count > 15 ? "\n… và \(files.count - 15) file nữa" : "")
                    let fix = branch == worktree.branch
                        ? "Mở chat của task và nhờ AI merge \(worktree.base) vào \(worktree.branch), sửa xung đột, commit. Kiểm tra lại rồi bấm Merge."
                        : "\(worktree.base) trên máy và trên remote xung đột nhau. Sửa ở thư mục gốc trước."
                    report("Xung đột khi merge \(branch), đã dừng lại", list + "\n\n" + fix)
                }
            } catch {
                report("Chưa merge được", error.localizedDescription)
            }
        }
    }

    func removeWorktree(_ worktree: TaskWorktree, task: UUID, project id: UUID) {
        guard confirmTask(
            "Dọn worktree của công việc này?",
            "Xóa thư mục \(worktree.path) cùng các file git bỏ qua trong đó (như bản build, .env), và nhánh \(worktree.branch). Terminal đang mở ở worktree sẽ bị đóng.",
            action: "Dọn worktree"
        ), busyTasks.insert(task).inserted else { return }
        Task {
            defer { busyTasks.remove(task) }
            do {
                try await Task.detached { try Self.repository(of: worktree).remove(worktree) }.value
                if let tab = list.known.first(where: { $0.path == worktree.path }) {
                    if isOpen(tab.id) { remove(tab.id) }
                    forget(tab.id)
                }
                changeLinks(of: id) { $0.setWorktree(nil, of: task) }
            } catch {
                report("Chưa dọn được worktree", error.localizedDescription)
            }
        }
    }

    private func confirmTask(_ title: String, _ message: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Hủy")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// An alert, because the task's window may be in front of the main one.
    private func report(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    /// `known` is the chat's listing, when it has one yet.
    func openTaskChat(_ chat: TaskChat, known: ChatSession?, project id: UUID) {
        guard let app = chat.chatApp else { return }
        if let known, let project = list.known.first(where: { $0.id == id }) {
            showInApp(known, in: project)
        } else if let url = app.chatURL(id: chat.id), NSWorkspace.shared.open(url), docksChat {
            ClaudeDock.shared.placeWhenReady()
        }
    }
}
