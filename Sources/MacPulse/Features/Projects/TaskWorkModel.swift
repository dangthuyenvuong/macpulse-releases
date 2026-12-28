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

    /// Opens a new chat with the task filled in. It is linked once the user sends it.
    func assign(_ card: WorkCard, board: UUID, project id: UUID, to app: ChatApp) {
        guard let project = list.known.first(where: { $0.id == id }),
              let storage = boardStore(of: id),
              let folder = taskChatFolder(app, of: project) else { return }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil else {
            errorMessage = "Chưa cài app \(app.appName)."
            return
        }
        // `.macpulse/boards`, so the rules are beside it.
        let prompt = TaskPrompt.text(
            for: card,
            taskFile: storage.boardFolder(board).appendingPathComponent("tasks/\(card.id.uuidString).json").path,
            rules: storage.folder.deletingLastPathComponent().appendingPathComponent("AGENTS.md").path
        )
        guard let url = app.newChatURL(folder: folder, prompt: prompt) else { return }
        changeLinks(of: id) { $0.expect(card.id) }
        if project.chatProject(for: app) == nil { setChatProject(folder, app: app, for: id) }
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
