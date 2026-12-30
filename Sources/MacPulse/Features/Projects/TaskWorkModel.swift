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

/// Where the chats of one app stand on a task.
struct TaskChatSign: Identifiable {
    let app: ChatApp
    let state: TaskChatState

    var id: ChatApp { app }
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
    func taskChatFolder(_ app: ChatApp, of project: DevProject) -> String? {
        project.chatProject(for: app) ?? (try? project.loadFolders().first?.path)
    }

    func links(of project: UUID) -> TaskLinks {
        if let known = taskLinks[project] { return known }
        let loaded = try? TaskLinks.load(TaskLinks.file(projectsFile: store.fileURL, project: project))
        return loaded ?? TaskLinks()
    }

    func changeLinks(of project: UUID, _ change: (inout TaskLinks) -> Void) {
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

    /// Reads the links not read yet, so that chats can tell of their tasks.
    func loadTaskLinks() {
        for project in list.known where taskLinks[project.id] == nil {
            let file = TaskLinks.file(projectsFile: store.fileURL, project: project.id)
            taskLinks[project.id] = try? TaskLinks.load(file)
        }
    }

    /// The task a chat is linked to, in whichever project that is.
    func linkedTask(of chat: ChatSession) -> (project: UUID, task: UUID)? {
        let link = TaskChat(app: chat.app, id: chat.id)
        for project in list.known {
            if let task = taskLinks[project.id]?.task(of: link) { return (project.id, task) }
        }
        return nil
    }

    /// Opens a task's window over whatever is on screen.
    func openTask(_ task: UUID, project id: UUID) {
        guard let storage = boardStore(of: id) else {
            return report("Không mở được task", "Không đọc được thư mục của dự án.")
        }
        // Boards already held may be behind the files.
        boardsChanged(of: id)
        Task {
            let saved = await Task.detached { Result { try storage.load() } }.value
            guard case .success(let found) = saved else {
                return report("Không mở được task", "Không đọc được bảng công việc.")
            }
            let boards = loadedBoards(of: id) ?? found
            guard let boards, let board = boards.boards.first(where: { $0.cards.contains { $0.id == task } }),
                  let card = board.cards.first(where: { $0.id == task }) else {
                // Deleted elsewhere, or on another branch: the user says which.
                if !links(of: id).chats(of: task).isEmpty, confirmTask(
                    "Task này không còn trên bảng công việc",
                    "Gỡ liên kết thì chat trở lại như chưa có task. Nếu task chỉ đang ở nhánh git khác, hãy bấm Hủy.",
                    action: "Gỡ liên kết"
                ) { changeLinks(of: id) { $0.forget(task) } }
                return
            }
            WorkCardWindow.show(card, board: board.id, project: id, boards: boards, store: storage, model: self)
        }
    }

    /// The project whose board takes a task for a chat listed under `folder`:
    /// the open one if the folder is its own, else the first it belongs to.
    func taskProject(forChatsIn folder: String, app: ChatApp) -> DevProject? {
        let candidates = [selectedProject].compactMap { $0 } + list.projects
        return (candidates.first { $0.chatProject(for: app) == folder }
            ?? candidates.first { folders(of: $0).contains { $0.path == folder } })
            .flatMap { boardStore(of: $0.id) == nil ? nil : $0 }
    }

    /// Makes a task of a chat that has none, once the user agrees: on the board
    /// last picked, with the chat's first message as its description, linked to
    /// the chat and opened.
    func createTask(from chat: ChatSession, in project: DevProject) {
        // A second click while the chat is read must not make a second card.
        guard linkedTask(of: chat) == nil, makingTaskOfChats.insert(chat.id).inserted else { return }
        Task {
            defer { makingTaskOfChats.remove(chat.id) }
            let message = await catalog(chat.app).firstMessage(of: chat.id)
            guard let title = askTaskTitle(for: chat, notes: message ?? "") else { return }
            addTask(of: chat, title: title, notes: message ?? "", in: project)
        }
    }

    /// Nil when the user cancels, and then nothing has been made.
    private func askTaskTitle(for chat: ChatSession, notes: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Tạo task từ chat này?"
        let preview = notes.count > 300 ? String(notes.prefix(300)) + "…" : notes
        alert.informativeText = preview.isEmpty
            ? "Không đọc được tin nhắn đầu tiên, task sẽ chưa có nội dung."
            : "Nội dung task (tin nhắn đầu tiên):\n\n\(preview)"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Tên task"
        field.stringValue = title(of: chat)
        alert.accessoryView = field
        alert.addButton(withTitle: "Tạo task")
        alert.addButton(withTitle: "Hủy").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? title(of: chat) : typed
    }

    private func addTask(of chat: ChatSession, title: String, notes: String, in project: DevProject) {
        guard linkedTask(of: chat) == nil else { return }
        guard let storage = boardStore(of: project.id), let saved = try? storage.load() ?? WorkBoards() else {
            return report("Không tạo được task", "Không đọc được bảng công việc của dự án.")
        }
        // Links that cannot be read would leave a card with no chat.
        let file = TaskLinks.file(projectsFile: store.fileURL, project: project.id)
        guard (try? TaskLinks.load(file)) != nil else {
            return report("Không tạo được task", "Không đọc được liên kết chat của dự án.")
        }
        var created: WorkCard?
        let boards = updateBoards(of: project.id, fallback: saved) { data in
            guard let id = data.selected?.id,
                  let index = data.boards.firstIndex(where: { $0.id == id }) else { return }
            created = data.boards[index].addTaskInHand(title: title, notes: notes)
        }
        guard boards != nil, let created else { return }
        linkChat(chat, to: created.id, project: project.id)
        openTask(created.id, project: project.id)
    }

    /// Notes which AI a task is to go to. Nothing is opened until it is run.
    func setAssignment(_ assignment: TaskAssignment?, task: UUID, project: UUID) {
        changeLinks(of: project) { $0.setAssignment(assignment, of: task) }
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

    func taskPrompt(_ card: WorkCard, board: UUID, storage: WorkBoardStore, worktree: TaskWorktree?) -> String {
        // `.macpulse/boards`, so the rules are beside it.
        TaskPrompt.text(
            for: card,
            taskFile: storage.boardFolder(board).appendingPathComponent("tasks/\(card.id.uuidString).json").path,
            rules: storage.folder.deletingLastPathComponent().appendingPathComponent("AGENTS.md").path,
            worktree: worktree
        )
    }

    private func openChat(
        _ card: WorkCard, board: UUID, project id: UUID, app: ChatApp, folder: String,
        storage: WorkBoardStore, worktree: TaskWorktree?
    ) {
        // `.macpulse/boards`, so the rules are beside it.
        let prompt = taskPrompt(card, board: board, storage: storage, worktree: worktree)
        guard let url = app.newChatURL(folder: worktree?.path ?? folder, prompt: prompt) else { return }
        changeLinks(of: id) { $0.expect(card.id) }
        // Kept when the app did not open, so that it can be run again.
        guard NSWorkspace.shared.open(url) else { return }
        changeLinks(of: id) { $0.setAssignment(nil, of: card.id) }
        if docksChat { ClaudeDock.shared.placeWhenReady() }
    }

    /// Links the chats whose first message names a task that was handed over.
    func adoptTaskChats(_ found: [String: UUID], app: ChatApp) {
        guard !found.isEmpty else { return }
        for project in list.projects {
            var links = links(of: project.id)
            var started: [UUID] = []
            var adopted: [String: UUID] = [:]
            for (session, task) in found where links.adopt(TaskChat(app: app, id: session), to: task) {
                started.append(task)
                adopted[session] = task
            }
            if links != taskLinks[project.id] { taskLinks[project.id] = links }
            guard !started.isEmpty else { continue }
            do {
                try links.save(TaskLinks.file(projectsFile: store.fileURL, project: project.id))
            } catch {
                errorMessage = "Không lưu được liên kết chat: \(error.localizedDescription)"
            }
            let cards = (try? boardStore(of: project.id)?.load())?.boards.flatMap(\.namedCards)
            nameTaskChats(adopted, cards: cards ?? [])
            startTasks(started, in: project.id)
        }
    }

    func startTasks(_ tasks: [UUID], in project: UUID) {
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

    /// The commit button of a card. In the task's own worktree only its work is
    /// there; anywhere else every change goes in, so the user is told before.
    func commitTask(_ card: WorkCard, project id: UUID) {
        guard let project = list.known.first(where: { $0.id == id }),
              busyTasks.insert(card.id).inserted else { return }
        let worktree = links(of: id).worktree(of: card.id)
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let task = card.id
        Task {
            defer { busyTasks.remove(task) }
            let folders: [String]
            if let worktree {
                folders = [worktree.path]
            } else {
                folders = (try? project.loadFolders().map(\.path)) ?? []
            }
            let found = await Task.detached { () -> [GitSnapshot] in
                var roots: [String] = []
                for folder in folders {
                    if let root = GitRepository.find(from: folder)?.root, !roots.contains(root) { roots.append(root) }
                }
                return roots.compactMap { try? GitRepository(root: $0).snapshot() }
            }.value
            guard !found.isEmpty else {
                return report("Không commit được", "Dự án này không phải repository git.")
            }
            let changed = found.filter { $0.state.changeCount > 0 || $0.operation == .merge }
            // Work an AI committed in the worktree without the task's line still has to go in.
            var isAhead = false
            if let worktree { isAhead = await worktreeState(worktree).map { $0.ahead > 0 } ?? false }
            guard !changed.isEmpty || isAhead else {
                return report("Không có thay đổi để commit", worktree.map {
                    "Worktree của công việc không có file nào chưa commit và không có commit nào chưa vào \($0.base)."
                } ?? "Các thay đổi có thể đã được commit trước đó.")
            }
            if let stuck = changed.first(where: { !$0.state.conflicts.isEmpty || $0.operation != nil }) {
                return report(
                    "Không commit được",
                    "\(stuck.root) đang có xung đột hoặc merge, rebase dở. Xử lý ở Source Control trước."
                )
            }
            // Said before anything is committed.
            var bases: [String: String] = [:]
            if worktree == nil {
                for repository in changed {
                    let root = repository.root
                    do {
                        let target = try await Task.detached { try GitRepository(root: root).checkedOutBase() }.value
                        guard target.isCurrent else {
                            return report(
                                "Chưa commit",
                                "\(root) đang ở nhánh \(repository.state.branch ?? "(HEAD tách rời)"), không phải \(target.base). "
                                    + "Chuyển về \(target.base) rồi thử lại, hoặc commit ở Source Control."
                            )
                        }
                        bases[root] = target.base
                    } catch {
                        return report("Chưa commit", error.localizedDescription)
                    }
                }
            }
            guard let message = askCommitMessage(for: card, changed: changed, worktree: worktree) else { return }
            var committed: [String] = []
            var unpushed: [String] = []
            do {
                for repository in changed {
                    let root = repository.root
                    try await Task.detached {
                        let git = GitRepository(root: root)
                        try git.stageAll()
                        try git.commit(message: message, tasks: [task])
                    }.value
                    committed.append(root)
                }
                // In a worktree the commit goes to the task's branch, merged next.
                let results: [TaskMergeResult]
                if let worktree {
                    results = [try await Task.detached { try Self.repository(of: worktree).merge(worktree) }.value]
                } else {
                    var found: [TaskMergeResult] = []
                    for repository in changed {
                        guard let base = bases[repository.root] else { continue }
                        let root = repository.root
                        let result = try await Task.detached { try GitRepository(root: root).pushBase(base) }.value
                        found.append(result)
                        if case .conflicts = result { break }
                    }
                    results = found
                }
                for result in results {
                    switch result {
                    case .conflicts(let branch, let files):
                        refresh()
                        return reportConflicts(branch: branch, files: files, worktree: worktree)
                    case .merged(_, let pushError):
                        if let pushError { unpushed.append(pushError) }
                    }
                }
                finishTasks([task], in: id)
                if !unpushed.isEmpty {
                    report("Đã commit trên máy nhưng chưa push được", unpushed.joined(separator: "\n"))
                }
            } catch {
                let before = committed.isEmpty ? "" : "\n\nĐã commit (chưa push) ở: \(committed.joined(separator: ", "))"
                report("Chưa commit và push được", error.localizedDescription + before)
            }
            refresh()
        }
    }

    private func reportConflicts(branch: String, files: [String], worktree: TaskWorktree?) {
        let list = files.prefix(15).joined(separator: "\n")
            + (files.count > 15 ? "\n… và \(files.count - 15) file nữa" : "")
        let fix = if let worktree, branch == worktree.branch {
            "Mở chat của task và nhờ AI merge \(worktree.base) vào \(worktree.branch), sửa xung đột, commit. Kiểm tra lại rồi bấm Merge."
        } else {
            "Commit đã tạo trên máy nhưng chưa push. Merge \(branch) và sửa xung đột ở thư mục gốc rồi push."
        }
        report("Xung đột khi merge \(branch), đã dừng lại", list + "\n\n" + fix)
    }

    /// Nil when the user cancels.
    private func askCommitMessage(for card: WorkCard, changed: [GitSnapshot], worktree: TaskWorktree?) -> String? {
        let count = changed.reduce(0) { $0 + $1.state.changeCount }
        let files = changed.flatMap { repository in
            let name = changed.count > 1 ? URL(fileURLWithPath: repository.root).lastPathComponent + "/" : ""
            let state = repository.state
            return (state.staged + state.unstaged).map { name + $0.path }
        }
        var seen: Set<String> = []
        let unique = files.filter { seen.insert($0).inserted }
        var list = unique.prefix(10).joined(separator: "\n")
        if unique.count > 10 { list += "\n… và \(unique.count - 10) file nữa" }

        let alert = NSAlert()
        if let worktree {
            alert.messageText = "Commit và push \(worktree.base)?"
            let step = count > 0
                ? "Commit \(count) thay đổi trong worktree của công việc này vào \(worktree.branch), "
                : "Worktree không còn file chưa commit. Các commit của \(worktree.branch) được "
            alert.informativeText = step
                + "merge vào \(worktree.base) rồi push lên remote, kể cả các commit trên \(worktree.base) chưa push. "
                + "Có xung đột thì dừng.\n\n\(list)"
        } else {
            alert.messageText = "Commit TẤT CẢ thay đổi và push?"
            alert.informativeText = "Công việc này không dùng worktree nên không tách được thay đổi của từng task. "
                + "Commit sẽ gồm toàn bộ \(count) thay đổi đang có, kể cả của task khác hoặc bạn tự sửa (nếu có). "
                + "Sau đó merge commit mới trên remote và push, kể cả các commit trước đó chưa push. "
                + "Có xung đột thì dừng; xong thì công việc chuyển sang cột hoàn thành.\n\n\(list)"
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Nội dung commit"
        field.stringValue = card.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        alert.accessoryView = field
        alert.addButton(withTitle: worktree == nil ? "Commit tất cả và push" : "Commit và push")
        alert.addButton(withTitle: "Hủy")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let message = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // Git takes no empty message.
        return message.isEmpty ? card.displayTitle : message
    }

    func state(of chat: TaskChat) -> TaskChatState {
        guard let app = chat.chatApp else { return .idle }
        if isWaiting(chat.id, app: app) { return .waiting }
        if chatActivity[app]?.contains(where: { $0.id == chat.id && $0.isBusy }) == true { return .working }
        return isUnread(chat.id, app: app) ? .unread : .idle
    }

    /// What a card shows of its chats: each app it was handed to, once.
    func chatSigns(ofTask task: UUID, in project: UUID) -> [TaskChatSign] {
        let chats = taskLinks[project]?.chats(of: task) ?? []
        return ChatApp.allCases.compactMap { app in
            let states = chats.filter { $0.chatApp == app }.map(state)
            return [TaskChatState.waiting, .working, .unread, .idle].first(where: states.contains)
                .map { TaskChatSign(app: app, state: $0) }
        }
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
    func commitTargets(of project: UUID) async -> (all: [WorkCard], offered: [WorkCard])? {
        guard let storage = boardStore(of: project) else { return nil }
        return await Task.detached {
            (try? storage.load()).map {
                ($0.boards.flatMap(\.namedCards), $0.boards.flatMap(\.commitTargets))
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
                    reportConflicts(branch: branch, files: files, worktree: worktree)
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

    func confirmTask(_ title: String, _ message: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Hủy")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// An alert, because the task's window may be in front of the main one.
    func report(_ title: String, _ message: String) {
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
        } else if let url = app.chatURL(id: chat.id) {
            Task {
                if app == .claude, !(await releaseBackgroundChat(chat.id)) { return }
                if NSWorkspace.shared.open(url), docksChat { ClaudeDock.shared.placeWhenReady() }
            }
        }
    }
}
