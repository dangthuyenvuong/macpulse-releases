import UniformTypeIdentifiers
import AppKit
import MacPulseDatabase
import Foundation
import MacPulseCore
import Observation

struct ProjectTreeRow: Identifiable {
    let node: ProjectFileNode
    let depth: Int
    let isExpanded: Bool
    /// The row of an item that is still being named.
    var isDraft = false
    /// The root folder this row is listed under. Folders of a workspace may nest,
    /// so the path alone does not identify a row.
    var root = ""
    /// A workspace folder itself: it cannot be renamed, moved or trashed from here.
    var isRoot = false

    var id: String { root + "\u{0}" + node.path }
}

/// A name being typed in the tree: for a new item, or to rename one.
struct ProjectTreeEdit: Equatable {
    enum Kind: Equatable {
        case newFile, newFolder
        case rename(String)
    }

    let id = UUID()
    let kind: Kind
    let parent: String
}

/// An open file. `edited` holds text that has not been saved.
struct ProjectDocument {
    var disk: ProjectFileContent
    var edited: String?

    var isDirty: Bool { edited != nil }
}

/// State for the Projects screen. It is owned by `RootView`, so open folders and
/// files survive switching to another sidebar item.
@MainActor
@Observable
final class ProjectsViewModel {
    /// One instance, so quitting can see the terminals too.
    static let shared = ProjectsViewModel()

    private(set) var list = DevProjectList()
    private(set) var listings: [String: ProjectDirectoryListing] = [:]
    private(set) var directoryErrors: [String: String] = [:]
    private(set) var documents: [String: ProjectDocument] = [:]
    var errorMessage: String?
    /// The one part of the screen that keys go to.
    var focus: ProjectFocusRegion?
    var isSidebarVisible = UserDefaults.standard.object(forKey: "projects.sidebarVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isSidebarVisible, forKey: "projects.sidebarVisible") }
    }
    var isShowingShortcuts = false
    /// The ⌘P list, while it is open.
    private(set) var quickOpen: QuickOpenModel?
    /// Where the keyboard was before ⌘P.
    @ObservationIgnored private weak var responderBeforeQuickOpen: NSResponder?
    /// Files shown in each project since launch, the latest first.
    @ObservationIgnored private var recentFiles: [UUID: [String]] = [:]
    /// Both are per project, so one project's choice is not the next one's.
    var isScriptPanelVisible: Bool {
        get { list.selectedID.map { !hiddenScriptPanels.contains($0) } ?? true }
        set {
            guard let id = list.selectedID else { return }
            if newValue { hiddenScriptPanels.remove(id) } else { hiddenScriptPanels.insert(id) }
        }
    }
    /// The terminal was asked for while a table is open.
    var prefersTerminal: Bool {
        get { list.selectedID.map { terminalPreferred.contains($0) } ?? false }
        set {
            guard let id = list.selectedID else { return }
            if newValue { terminalPreferred.insert(id) } else { terminalPreferred.remove(id) }
        }
    }
    private var hiddenScriptPanels: Set<UUID> = []
    private var terminalPreferred: Set<UUID> = []
    /// What a tab had open, to bring back when it is picked again.
    @ObservationIgnored private var openCards: [UUID: WorkCardWindow.Opened] = [:]
    @ObservationIgnored private var openDiffs: [UUID: GitDiffSelection] = [:]
    /// Where editors and lists were, by file and by list.
    @ObservationIgnored var editorPositions: [String: EditorPosition] = [:]
    @ObservationIgnored var scrollOffsets: [String: CGFloat] = [:]
    /// The search and folded parts of each project's chat lists.
    var chatFilters: [String: ChatFilter] = [:]
    @ObservationIgnored private(set) lazy var scripts = ScriptModel(
        folder: store.fileURL.deletingLastPathComponent().appendingPathComponent("scripts")
    )
    /// Saved beside the projects list, so a test list has its own connections.
    @ObservationIgnored private(set) lazy var databases = DatabaseModel(store: DatabaseStore(
        fileURL: store.fileURL.deletingLastPathComponent().appendingPathComponent("databases.json")
    ))
    /// Which view the left column shows; each project keeps its own.
    private(set) var workBoards: WorkBoards?
    var planDocuments: [PlanDocuments.Document] = []
    /// The plan document each project shows in place of its board.
    var openPlanDocuments: [UUID: String] = [:]
    var planSections: [PlanFeatureSection] = []
    /// Projects a review of the features is being started for.
    var startingReviews: Set<UUID> = []
    /// The last review started for each project.
    @ObservationIgnored var featureReviews: [UUID: String] = [:]
    /// A chat the popup is asked to bring up.
    var chatBubbleRequest: ChatBubbleRequest?
    let boardSync = BoardSyncModel()
    let team = TeamModel()
    /// The chats of each project's tasks, as far as they have been read.
    var taskLinks: [UUID: TaskLinks] = [:]
    /// Tasks whose worktree is being made or merged.
    var busyTasks: Set<UUID> = []
    /// Chats a task is being made of.
    @ObservationIgnored var makingTaskOfChats: Set<String> = []
    /// Why the last background run of a task did not start.
    var backgroundProblems: [UUID: BackgroundProblem] = [:]
    /// The sign-in of the `claude` command, started from a task.
    let claudeLogin = ClaudeLogin()
    private var loadedBoardsID: UUID?
    /// Whether the boards shown are in the project's .macpulse folder.
    @ObservationIgnored private var boardsAreSaved = false
    /// The last read failure, so a broken file is reported once.
    @ObservationIgnored private var boardsError: String?

    /// Boards live in the project folder, or in the first folder of a workspace.
    private nonisolated static func boardStore(_ project: DevProject, projectsFile: URL) throws -> WorkBoardStore {
        guard let folder = try project.loadFolders().first,
              // A task's worktree holds a copy of the boards that nobody may edit.
              !TaskWorktree.isTaskWorktree(folder.path)
        else { throw CocoaError(.fileNoSuchFile) }
        return WorkBoardStore(
            projectsFile: projectsFile, project: project.id,
            root: URL(fileURLWithPath: folder.path, isDirectory: true)
        )
    }

    func boardStore(of project: UUID) -> WorkBoardStore? {
        guard let found = list.known.first(where: { $0.id == project }) else { return nil }
        return try? Self.boardStore(found, projectsFile: store.fileURL)
    }

    /// Boards were changed by something other than the view: show them again.
    func boardsChanged(of id: UUID) {
        guard loadedBoardsID == id, let project = list.known.first(where: { $0.id == id }) else { return }
        show(Result { try Self.boardStore(project, projectsFile: store.fileURL).load() }, of: id)
    }

    func loadBoards(_ id: UUID?) async {
        guard let id, let project = list.projects.first(where: { $0.id == id }),
              !TaskWorktree.isTaskWorktree(project.path) else { return }
        if loadedBoardsID != id {
            loadedBoardsID = nil
            workBoards = nil
            planDocuments = []
            planSections = []
            boardsError = nil
        }
        reloadPlan(project)
        let file = store.fileURL
        let result = await Task.detached(priority: .userInitiated) {
            Result { try Self.boardStore(project, projectsFile: file).load() }
        }.value
        guard !Task.isCancelled, list.selectedID == id else { return }
        show(result, of: id)
        team.model = self
        boardSync.start(self, project: id)
        await team.load(id)
    }

    /// Picks up changes made outside, such as by git.
    private func reloadBoards(_ project: DevProject) {
        guard loadedBoardsID == project.id else { return }
        reloadPlan(project)
        let members = team.teams[project.id]
        team.reload(project.id)
        if team.teams[project.id] != members { boardSync.pokeTeam(project: project.id) }
        let before = workBoards?.boards ?? []
        show(Result { try Self.boardStore(project, projectsFile: store.fileURL).load() }, of: project.id)
        boardSync.poke(project: project.id, boards: changedBoards(from: before, to: workBoards?.boards ?? []))
    }

    private func changedBoards(from before: [WorkBoard], to after: [WorkBoard]) -> Set<UUID> {
        let prior = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let current = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(prior.keys).union(current.keys).filter { prior[$0] != current[$0] }
    }

    private func show(_ result: Result<WorkBoards?, any Error>, of id: UUID) {
        switch result {
        case .success(let found):
            boardsError = nil
            // With nothing saved, the default board already shown stays as it is.
            if found == nil, loadedBoardsID == id, !boardsAreSaved { return }
            let next = found ?? WorkBoards()
            boardsAreSaved = found != nil
            loadedBoardsID = id
            if workBoards != next { workBoards = next }
        case .failure(let error):
            let message = "Không đọc được bảng công việc: \(error.localizedDescription)"
            if boardsError != message { errorMessage = message }
            boardsError = message
        }
    }

    @discardableResult
    func updateBoards(_ change: (inout WorkBoards) -> Void) -> Bool {
        guard let id = loadedBoardsID, list.selectedID == id, let current = workBoards else { return false }
        return updateBoards(of: id, fallback: current, change) != nil
    }

    func deleteBoard(_ board: UUID) {
        guard let project = selectedProject, let store = boardStore(of: project.id) else { return }
        do {
            if let key = store.syncProjectKey(board: board) {
                try store.recordBoardDeletion(board, key: key)
            }
            if !updateBoards({ $0.remove(board) }) {
                try store.recordBoardDeletion(board, key: nil)
            }
        } catch {
            errorMessage = "Không ghi được yêu cầu xóa bảng: \(error.localizedDescription)"
        }
    }

    /// The task window outlives a switch to another project, so it names its own.
    func updateBoards(of id: UUID, fallback: WorkBoards, _ change: (inout WorkBoards) -> Void) -> WorkBoards? {
        guard let project = list.known.first(where: { $0.id == id }) else { return nil }
        do {
            var changed = Set<UUID>()
            var deleted: Set<UUID> = []
            let result = try Self.boardStore(project, projectsFile: store.fileURL)
                .update(fallback: loadedBoards(of: id) ?? fallback) { boards in
                    let before = boards.boards
                    change(&boards)
                    changed = changedBoards(from: before, to: boards.boards)
                    deleted = Set(before.flatMap(\.cards).map(\.id)).subtracting(boards.boards.flatMap(\.cards).map(\.id))
                }
            // The chats of a deleted task are free to be given another.
            if deleted.contains(where: { !links(of: id).chats(of: $0).isEmpty }) {
                changeLinks(of: id) { links in deleted.forEach { links.forget($0) } }
            }
            if loadedBoardsID == id {
                workBoards = result.boards
                boardsAreSaved = result.isSaved
            }
            boardSync.poke(project: id, boards: changed)
            return result.boards
        } catch {
            errorMessage = "Không lưu được bảng công việc: \(error.localizedDescription)"
            return nil
        }
    }

    func loadedBoards(of id: UUID) -> WorkBoards? {
        loadedBoardsID == id ? workBoards : nil
    }

    /// The task whose window was just closed, lit on and off so it is easy to
    /// find again on the board.
    /// The task whose window is open, marked on the board.
    var openedCard: UUID?
    private(set) var flashingCard: UUID?
    private(set) var flashLit = false
    @ObservationIgnored private var flashTask: Task<Void, Never>?

    func flashCard(_ id: UUID) {
        flashTask?.cancel()
        flashingCard = id
        flashTask = Task {
            for step in 0..<6 {
                flashLit = step.isMultiple(of: 2)
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            flashingCard = nil
            flashLit = false
        }
    }

    func openCard(_ card: WorkCard, board: UUID) {
        guard let project = selectedProject, let boards = loadedBoards(of: project.id) else { return }
        let storage = try? Self.boardStore(project, projectsFile: store.fileURL)
        WorkCardWindow.show(card, board: board, project: project.id, boards: boards, store: storage, model: self)
    }

    var sidebarMode: ProjectSidebarMode {
        get { list.selectedID.flatMap { sidebarModes[$0] } ?? .explorer }
        set {
            guard let id = list.selectedID else { return }
            sidebarModes[id] = newValue
            if newValue != .sourceControl { git.closeDiff() }
        }
    }
    private var sidebarModes: [UUID: ProjectSidebarMode] = [:]
    var chatApp: ChatApp? { sidebarMode.chatApp }
    var showsChat: Bool { chatApp != nil }
    let git = SourceControlModel()
    /// Whether the chat app's window is laid over the right-hand area.
    var docksChat = UserDefaults.standard.object(forKey: "projects.docksClaude") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(docksChat, forKey: "projects.docksClaude")
            if !docksChat { ClaudeDock.shared.restore() }
        }
    }
    @ObservationIgnored let claude = ProjectsViewModel.claudeCatalog()
    @ObservationIgnored let codex = ProjectsViewModel.codexCatalog()
    /// The chat lists last read, shown while reading again.
    @ObservationIgnored private var chatLists: [String: [ChatSession]] = [:]
    /// Markdown files switched from the preview to their source.
    private var markdownSourcePaths: Set<String> = []

    func showsMarkdownSource(_ path: String) -> Bool { markdownSourcePaths.contains(path) }

    func setMarkdownSource(_ isSource: Bool, for path: String) {
        if isSource {
            markdownSourcePaths.insert(path)
        } else {
            markdownSourcePaths.remove(path)
        }
    }
    /// What is about to go to the Trash, waiting for a yes.
    var trashTargets: [ProjectFileNode] = []
    @ObservationIgnored weak var explorerView: NSView?
    @ObservationIgnored private var cutMarker: Int?
    private(set) var edit: ProjectTreeEdit?
    private var gitStatuses: [String: GitStatus] = [:]
    /// The roots of each project shown so far.
    private var folderCache: [UUID: [WorkspaceFolder]] = [:]
    private var selections: [UUID: String] = [:]
    /// The rows a Shift selection runs between. It counts only while its head is
    /// still the selection, so anything else that selects ends it.
    private var ranges: [UUID: (anchor: String, head: String)] = [:]
    @ObservationIgnored private var gitTask: Task<Void, Never>?
    @ObservationIgnored private var gitIsStale = false

    private var terminalsByProject: [UUID: ProjectTerminals] = [:]
    /// The buttons read from each root's `.vscode` folder, keyed by root path.
    private(set) var runConfigurations: [String: RunConfigurations] = [:]
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var watchedPaths: [String] = []

    private var expanded: [UUID: Set<String>] = [:]
    private var editors: [UUID: EditorTabs] = [:]
    /// Terminals from the last run, started when their project is first shown.
    @ObservationIgnored private var pendingTerminals: [UUID: AppState.Terminals] = [:]
    let store: DevProjectStore
    let buttonRuns: ButtonRunsModel

    init(store: DevProjectStore = ProjectsViewModel.defaultStore()) {
        self.store = store
        buttonRuns = ButtonRunsModel(
            directory: store.fileURL.deletingLastPathComponent().appendingPathComponent("button-runs")
        )
        var listIsLoaded = false
        do {
            list = try store.load()
            listIsLoaded = true
        } catch {
            // Keep the unreadable file for recovery before anything overwrites it.
            let backup = store.fileURL.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: store.fileURL, to: backup)
            errorMessage = "Không đọc được danh sách dự án đã lưu. File cũ được giữ tại \(backup.path)."
        }
        if selectedProject == nil {
            list.selectedID = list.projects.first?.id
        }
        git.onChange = { [weak self] in self?.refresh() }
        git.taskFinisher = { [weak self] in
            let project = self?.selectedProject?.id
            return { tasks in
                if let project { self?.finishTasks(tasks, in: project) }
            }
        }
        restore(AppStateController.shared.state.projects)
        attachTerminals(closingUnlisted: listIsLoaded)
        watchRunningCommands()
        watchChatActivity()
    }

    /// The chats working or lately finished, of every project.
    var chatActivity: [ChatApp: [ChatActivity]] = [:]
    /// Whether the Projects screen is the one shown.
    var isOnScreen = false

    func markTrackingStart() {
        list.chatSeenSince = Date()
        persist()
    }

    /// Writes only when it changes what is unread.
    func markChatSeen(_ sessionID: String, app: ChatApp) {
        guard let chat = chatActivity[app]?.first(where: { $0.id == sessionID }),
              list.isUnread(chat, app: app), let finished = chat.finishedAt else { return }
        list.markChatSeen(sessionID, upTo: finished)
        persist()
    }

    /// The one view all projects shared before each kept its own.
    private static func sharedSidebarMode() -> ProjectSidebarMode {
        let defaults = UserDefaults.standard
        if let mode = defaults.string(forKey: "projects.sidebarMode").flatMap(ProjectSidebarMode.init) {
            return mode
        }
        // Saved by versions that had only two views.
        return defaults.bool(forKey: "projects.showsClaude") ? .claude : .explorer
    }

    // MARK: - Restore

    private func restore(_ saved: [String: AppState.Project]) {
        let sharedMode = Self.sharedSidebarMode()
        for project in list.projects {
            guard let state = saved[project.id.uuidString] else { continue }
            sidebarModes[project.id] = state.sidebarMode.flatMap(ProjectSidebarMode.init) ?? sharedMode
            expanded[project.id] = state.expanded
            var tabs = state.tabs ?? EditorTabs()
            // State saved before there were tabs has only the one file.
            if state.tabs == nil, let file = state.openFile {
                tabs.open(file)
            }
            let drafts = state.drafts ?? [:]
            // A tab with unsaved text stays even if its file is gone.
            tabs.keep { path in
                if let table = TableRef(path: path) {
                    return databases.connection(table.connectionID) != nil
                }
                return drafts[path] != nil || FileManager.default.fileExists(atPath: path)
            }
            for (path, draft) in drafts where tabs.paths.contains(path) {
                documents[path] = ProjectDocument(disk: .text(draft.base), edited: draft.text)
            }
            editors[project.id] = tabs
            selections[project.id] = state.selection
            pendingTerminals[project.id] = state.terminals
            git.messages.merge(state.commitMessages ?? [:]) { current, _ in current }
            git.tasks.merge(state.commitTaskIDs ?? [:]) { current, _ in current }
            databases.expanded.formUnion(state.databaseExpanded ?? [])
            databases.diagrams.merge(state.diagrams ?? [:]) { current, _ in current }
        }
    }

    /// Keeps the running marks on terminal and project tabs current.
    private func watchRunningCommands() {
        Task { [weak self] in
            while let self {
                terminalsByProject.values.flatMap(\.sessions).forEach { $0.refreshRunning() }
                checkButtonRuns()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// How many of a project's terminals are marked as running a command.
    func runningTerminalCount(in projectID: UUID) -> Int {
        terminals(for: projectID).sessions.filter(\.isRunning).count
    }

    /// Shows the shells that kept running while the app was closed. Those of a
    /// project no longer listed are ended.
    private func attachTerminals(closingUnlisted: Bool) {
        let found = TerminalConnection.shared.connect(projectsFile: store.fileURL)
        var live: [UUID: [TerminalInfo]] = [:]
        for info in found {
            let isListed = list.projects.contains { $0.id == info.metadata.projectID }
            if isListed, !info.isExited {
                live[info.metadata.projectID, default: []].append(info)
            } else if isListed || closingUnlisted {
                TerminalConnection.shared.close(info.id)
            }
        }
        for (projectID, infos) in live {
            // The live shells replace what was saved from them.
            let saved = pendingTerminals.removeValue(forKey: projectID)
            var state = ProjectTerminals()
            // The order they were opened in, whatever order the host lists them.
            for info in infos.sorted(by: { $0.metadata.number < $1.metadata.number }) {
                let session = TerminalSession(attachingTo: info)
                session.rename(saved?.names?[info.id.uuidString] ?? "")
                session.flutterReady = saved?.flutterSessions?[info.id.uuidString]
                session.restartReady = session.flutterReady != nil && saved?.flutterRestartReady?.contains(info.id.uuidString) == true
                session.claudeSessionID = saved?.claudeSessions?[info.id.uuidString]
                watchClose(of: session, in: projectID)
                state.sessions.append(session)
            }
            let active = state.sessions.first { $0.number == saved?.activeNumber }
            state.activeID = (active ?? state.sessions.first)?.id
            state.isVisible = saved?.showsPanel ?? true
            state.nextNumber = max(saved?.nextNumber ?? 1, (infos.map(\.metadata.number).max() ?? 0) + 1)
            terminalsByProject[projectID] = state
        }
    }

    private func watchClose(of session: TerminalSession, in projectID: UUID) {
        guard session.runItemID != nil else { return }
        session.onCloseRequested = { [weak self, id = session.id] in
            self?.closeTerminal(id, in: projectID)
        }
    }

    func savedState() -> [String: AppState.Project] {
        var result: [String: AppState.Project] = [:]
        for project in list.projects {
            var state = AppState.Project()
            state.expanded = expanded[project.id] ?? []
            state.sidebarMode = (sidebarModes[project.id] ?? .explorer).rawValue
            state.openFile = editors[project.id]?.active
            state.tabs = editors[project.id]
            state.selection = selections[project.id]
            state.terminals = terminalsByProject[project.id].map(snapshot)
                ?? pendingTerminals[project.id]
            state.drafts = drafts(for: editors[project.id]?.paths ?? [])
            // Repositories belong to the project whose folders hold them or sit in them.
            let roots = folders(of: project).map(\.path)
            let messages = git.messages.filter { repository, message in
                !message.isEmpty && roots.contains {
                    $0 == repository || $0.hasPrefix(repository + "/") || repository.hasPrefix($0 + "/")
                }
            }
            if !messages.isEmpty { state.commitMessages = messages }
            let tasks = git.tasks.filter { repository, _ in
                roots.contains {
                    $0 == repository || $0.hasPrefix(repository + "/") || repository.hasPrefix($0 + "/")
                }
            }
            if !tasks.isEmpty { state.commitTaskIDs = tasks }
            // Rows and diagrams are named after their connection.
            let connections = databases.connections(of: project.id).map(\.id.uuidString)
            let open = databases.expanded.filter { key in connections.contains { key.hasPrefix($0) } }
            if !open.isEmpty { state.databaseExpanded = open.sorted() }
            let diagrams = databases.diagrams.filter { path, _ in
                TableRef(path: path).map { connections.contains($0.connectionID.uuidString) } == true
            }
            if !diagrams.isEmpty { state.diagrams = diagrams }
            result[project.id.uuidString] = state
        }
        return result
    }

    private func drafts(for paths: [String]) -> [String: AppState.Draft]? {
        var drafts: [String: AppState.Draft] = [:]
        for path in paths {
            if let document = documents[path], let text = document.edited, case .text(let base) = document.disk {
                drafts[path] = AppState.Draft(text: text, base: base)
            }
        }
        return drafts.isEmpty ? nil : drafts
    }

    private func snapshot(_ terminals: ProjectTerminals) -> AppState.Terminals {
        let live = terminals.sessions.filter { !$0.isExited }
        var saved = AppState.Terminals(
            sessions: live.map(\.savedState),
            activeIndex: live.firstIndex { $0.id == terminals.activeID },
            isVisible: terminals.isVisible && !live.isEmpty,
            nextNumber: terminals.nextNumber
        ).withoutTasks()
        // These count task terminals too, which the host may bring back.
        saved.activeNumber = terminals.active?.number
        saved.showsPanel = terminals.isVisible && !live.isEmpty
        saved.names = Dictionary(uniqueKeysWithValues: live.compactMap { session in
            session.customName.map { (session.id.uuidString, $0) }
        })
        saved.flutterSessions = Dictionary(uniqueKeysWithValues: live.compactMap { session in
            session.flutterReady.map { (session.id.uuidString, $0) }
        })
        saved.flutterRestartReady = Set(live.filter { $0.restartReady }.map { $0.id.uuidString })
        saved.claudeSessions = Dictionary(uniqueKeysWithValues: live.compactMap { session in
            session.claudeSessionID.map { (session.id.uuidString, $0) }
        })
        return saved
    }

    private func restoreTerminals(_ saved: AppState.Terminals, in project: DevProject) {
        // Keep them for later while the folder is missing, e.g. an unmounted disk.
        guard let home = directory(of: project), isDirectory(home) else { return }
        pendingTerminals[project.id] = nil
        // State saved by an earlier version may still hold task terminals.
        let saved = saved.withoutTasks()

        var state = ProjectTerminals()
        state.sessions = saved.sessions.map {
            let session = TerminalSession(
                metadata: TerminalMetadata(projectID: project.id, number: $0.number),
                directory: isDirectory($0.directory) ? $0.directory : home,
                previousOutput: $0.output
            )
            session.rename($0.name ?? "")
            return session
        }
        let active = saved.activeIndex.flatMap { state.sessions.indices.contains($0) ? $0 : nil }
        state.activeID = state.sessions.isEmpty ? nil : state.sessions[active ?? 0].id
        state.isVisible = saved.isVisible
        state.nextNumber = saved.nextNumber
        terminalsByProject[project.id] = state
    }

    private func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    var projects: [DevProject] { list.projects }

    var selectedProject: DevProject? {
        list.projects.first { $0.id == list.selectedID }
    }

    var tabs: EditorTabs {
        list.selectedID.flatMap { editors[$0] } ?? EditorTabs()
    }

    var selectedFile: String? { tabs.active }

    /// The active tab when it is a file, not a table.
    private var activeFilePath: String? {
        selectedFile.flatMap { TableRef(path: $0) == nil ? $0 : nil }
    }

    /// The highlighted file or folder.
    var selection: String? {
        list.selectedID.flatMap { selections[$0] }
    }

    /// Every highlighted row: one, or those a Shift selection covers.
    var selectedPaths: [String] {
        guard let id = list.selectedID, let selection else { return [] }
        guard let range = ranges[id], range.head == selection else { return [selection] }
        let rows = treeRows.filter { !$0.isDraft }.map(\.node.path)
        return TreeSelection.range(in: rows, anchor: range.anchor, head: range.head)
    }

    /// Selects from where the range began, or from the selection, to `path`.
    func extendSelection(to path: String) {
        guard let id = list.selectedID else { return }
        let anchor = ranges[id].flatMap { $0.head == selections[id] ? $0.anchor : nil } ?? selections[id] ?? path
        ranges[id] = (anchor, path)
        selections[id] = path
    }

    // MARK: - Roots

    /// Empty when a workspace file cannot be read.
    func folders(of project: DevProject) -> [WorkspaceFolder] {
        folderCache[project.id] ?? (try? project.loadFolders()) ?? []
    }

    /// Where a project's shells start by default.
    private func directory(of project: DevProject) -> String? {
        folders(of: project).first?.path
    }

    /// The root that holds `path`; the deepest one when roots nest.
    func root(of path: String, in project: DevProject) -> WorkspaceFolder? {
        folders(of: project)
            .filter { path == $0.path || path.hasPrefix($0.path + "/") }
            .max { $0.path.count < $1.path.count }
    }

    func isRoot(_ path: String) -> Bool {
        guard let project = selectedProject, project.isWorkspace else { return false }
        return folders(of: project).contains { $0.path == path }
    }

    /// Relative to its root; a workspace also names the root.
    func displayPath(_ path: String, in project: DevProject) -> String {
        guard let root = root(of: path, in: project) else { return path }
        let rest = String(path.dropFirst(root.path.count + 1))
        guard project.isWorkspace else { return rest.isEmpty ? path : rest }
        return rest.isEmpty ? root.name : root.name + "/" + rest
    }

    func gitState(of path: String, root: String) -> GitFileState? {
        gitStatuses[root]?.state(of: path)
    }

    var treeRows: [ProjectTreeRow] {
        guard let project = selectedProject else { return [] }
        let open = expanded[project.id] ?? []
        var rows: [ProjectTreeRow] = []
        for folder in folders(of: project) {
            guard project.isWorkspace else {
                appendRows(of: folder.path, root: folder.path, depth: 0, open: open, into: &rows)
                continue
            }
            let isExpanded = open.contains(folder.path)
            let node = ProjectFileNode(path: folder.path, name: folder.name, isDirectory: true)
            rows.append(ProjectTreeRow(
                node: node, depth: 0, isExpanded: isExpanded, root: folder.path, isRoot: true
            ))
            if isExpanded {
                appendRows(of: folder.path, root: folder.path, depth: 1, open: open, into: &rows)
            }
        }
        return rows
    }

    private func appendRows(
        of directory: String,
        root: String,
        depth: Int,
        open: Set<String>,
        into rows: inout [ProjectTreeRow]
    ) {
        if let edit, edit.parent == directory, edit.kind == .newFile || edit.kind == .newFolder {
            let node = ProjectFileNode(
                path: directory + "/\u{0}" + edit.id.uuidString,
                name: "",
                isDirectory: edit.kind == .newFolder
            )
            rows.append(ProjectTreeRow(node: node, depth: depth, isExpanded: false, isDraft: true, root: root))
        }
        for node in listings[directory]?.nodes ?? [] {
            let isExpanded = node.isDirectory && open.contains(node.path)
            rows.append(ProjectTreeRow(node: node, depth: depth, isExpanded: isExpanded, root: root))
            if isExpanded {
                appendRows(of: node.path, root: root, depth: depth + 1, open: open, into: &rows)
            }
        }
    }

    // MARK: - Tabs

    /// Opens a folder or workspace in a tab, or goes to the tab it already has.
    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let existing = list.projects.first(where: { $0.path == path }) {
            select(existing.id)
            return
        }
        resetCurrentTabState()
        list.add(url)
        persist()
        refresh()
        restoreTabState()
    }

    /// Projects ever opened, open tabs first.
    var knownProjects: [DevProject] { list.known }

    func isOpen(_ id: UUID) -> Bool { list.projects.contains { $0.id == id } }

    func select(_ id: UUID) {
        guard list.selectedID != id else { return }
        resetCurrentTabState()
        list.selectedID = id
        if sidebarMode != .sourceControl { git.closeDiff() }
        persist()
        refresh()
        restoreTabState()
    }

    func reorder(_ id: UUID, to index: Int) {
        var reordered = list
        reordered.reorder(id, to: index)
        guard reordered != list else { return }
        list = reordered
        persist()
    }

    /// Puts away what belongs to the tab being left.
    private func resetCurrentTabState() {
        if let id = list.selectedID {
            openDiffs[id] = git.selection
            openCards[id] = openedCard == nil ? nil : WorkCardWindow.opened
            if openedCard != nil { WorkCardWindow.current?.close() }
        }
        closeQuickOpen(restoringFocus: false)
        edit = nil
        gitStatuses = [:]
        runConfigurations = [:]
    }

    /// Brings back what the tab now shown had open.
    private func restoreTabState() {
        guard let id = list.selectedID else { return }
        if let diff = openDiffs.removeValue(forKey: id) { git.showDiff(diff.change, in: diff.root) }
        guard let open = openCards.removeValue(forKey: id),
              let project = list.known.first(where: { $0.id == open.project }),
              let storage = try? Self.boardStore(project, projectsFile: store.fileURL),
              let boards = (try? storage.load()) ?? nil,
              let board = boards.boards.first(where: { $0.id == open.board }),
              let card = board.cards.first(where: { $0.id == open.card })
        else { return }
        // Without the keyboard, so ⌘1 to ⌘9 can be pressed again.
        WorkCardWindow.show(
            card, board: board.id, project: project.id, boards: boards, store: storage, model: self,
            takesKeyboard: false
        )
    }

    /// Closes the tab. Its database connections and scripts stay for reopening.
    func remove(_ id: UUID) {
        terminalsByProject[id]?.sessions.forEach { $0.close() }
        terminalsByProject[id] = nil
        list.remove(id)
        DatabaseConnectionWindow.close(ifFor: id)
        WorkCardWindow.close(ifFor: id)
        boardSync.stop(id)
        expanded[id] = nil
        let closed = editors.removeValue(forKey: id)?.paths ?? []
        release(closed)
        selections[id] = nil
        sidebarModes[id] = nil
        folderCache[id] = nil
        pendingTerminals[id] = nil
        openCards = openCards.filter { $0.key != id && $0.value.project != id }
        openDiffs[id] = nil
        hiddenScriptPanels.remove(id)
        terminalPreferred.remove(id)
        edit = nil
        persist()
        refresh()
        restoreTabState()
    }

    /// Drops a closed project along with what MacPulse saved for it.
    func forget(_ id: UUID) {
        guard !isOpen(id) else { return }
        // The boards in the project folder stay: forgetting never touches it.
        let links = TaskLinks.file(projectsFile: store.fileURL, project: id)
        for file in WorkBoardStore.supportFiles(projectsFile: store.fileURL, project: id) + [links]
        where FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.trashItem(at: file, resultingItemURL: nil) }
            catch { errorMessage = error.localizedDescription; return }
        }
        if loadedBoardsID == id {
            loadedBoardsID = nil
            workBoards = nil
        }
        taskLinks[id] = nil
        databases.removeAll(of: id)
        scripts.removeAll(of: id)
        list.forget(id)
        persist()
    }

    private func persist() {
        do {
            try store.save(list)
        } catch {
            errorMessage = "Không lưu được danh sách dự án: \(error.localizedDescription)"
        }
    }

    // MARK: - Claude Code

    static func claudeCatalog() -> ClaudeCatalog {
        #if DEBUG
        if let home = ProcessInfo.processInfo.environment["MACPULSE_CLAUDE_HOME"] {
            let url = URL(fileURLWithPath: home)
            return ClaudeCatalog(
                transcripts: url.appendingPathComponent("projects"),
                desktop: url.appendingPathComponent("desktop"),
                live: url.appendingPathComponent("sessions")
            )
        }
        #endif
        return .standard()
    }

    static func codexCatalog() -> CodexCatalog {
        #if DEBUG
        if let home = ProcessInfo.processInfo.environment["MACPULSE_CODEX_HOME"] {
            let url = URL(fileURLWithPath: home)
            return CodexCatalog(home: url, logs: url.appendingPathComponent("logs"))
        }
        #endif
        return .standard()
    }

    func catalog(_ app: ChatApp) -> any ChatCatalog {
        app == .claude ? claude : codex
    }

    func setChatProject(_ path: String?, app: ChatApp, for id: UUID) {
        list.setChatProject(path, app: app, for: id)
        persist()
    }

    var chatPins: [String: Bool] { list.chatPins ?? [:] }

    func cachedChats(_ app: ChatApp, of path: String) -> [ChatSession]? {
        chatLists["\(app.rawValue):\(path)"]
    }

    func loadChats(_ app: ChatApp, of path: String) async -> [ChatSession] {
        let chats = await catalog(app).sessions(of: path, pins: chatPins)
        chatLists["\(app.rawValue):\(path)"] = chats
        return chats
    }

    func toggleChatPin(_ chat: ChatSession) {
        list.setChatPinned(!chat.isPinned, id: chat.id, appValue: chat.isPinnedInApp)
        persist()
    }

    func title(of chat: ChatSession) -> String {
        list.title(of: chat)
    }

    /// Kept here only: nothing is written to either app's files. An empty name
    /// goes back to the default one.
    func renameChat(_ chat: ChatSession, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != title(of: chat) else { return }
        list.setChatName(name, id: chat.id)
        persist()
    }

    /// Names the chats of tasks just handed over after those tasks.
    func nameTaskChats(_ chats: [String: UUID], cards: [WorkCard]) {
        for (chat, task) in chats {
            guard let card = cards.first(where: { $0.id == task }) else { continue }
            list.setTaskChatName(card.title, id: chat)
        }
        persist()
    }

    func isChatDone(_ chat: ChatSession) -> Bool {
        list.isChatDone(chat.id, lastActivity: chat.lastActivity)
    }

    func toggleChatDone(_ chat: ChatSession) {
        let done = !isChatDone(chat)
        list.setChatDone(done, id: chat.id)
        // Nothing left to read in a finished chat.
        if done { markChatSeen(chat.id, app: chat.app) }
        persist()
    }

    func markChatsDone(_ chats: [TaskChat]) {
        guard !chats.isEmpty else { return }
        for chat in chats {
            list.setChatDone(true, id: chat.id)
            if let app = chat.chatApp { markChatSeen(chat.id, app: app) }
        }
        persist()
    }

    /// The folder a project's chats are in: the one matched with it, one of its
    /// own the app has chats for, or its first, where a new chat would start.
    func chatFolder(_ app: ChatApp, of project: DevProject) async -> String? {
        if let path = project.chatProject(for: app) { return path }
        let paths = folders(of: project).map(\.path)
        let known = await catalog(app).projects()
        return known.first { paths.contains($0.path) }?.path ?? paths.first
    }

    func activeChat(_ app: ChatApp, of projectID: UUID) -> String? {
        list.activeChat(app: app, of: projectID)
    }

    func setActiveChat(_ sessionID: String, app: ChatApp, of projectID: UUID) {
        guard activeChat(app, of: projectID) != sessionID else { return }
        list.setActiveChat(sessionID, app: app, of: projectID)
        persist()
    }

    /// Puts the chat app back on the chat this project was left on, as a click
    /// on that chat would.
    func resumeActiveChat(of project: DevProject) {
        guard let app = chatApp, let id = activeChat(app, of: project.id),
              let path = project.chatProject(for: app) else { return }
        Task {
            guard await catalog(app).focusedSession()?.id != id,
                  let chat = await catalog(app).sessions(of: path, pins: chatPins).first(where: { $0.id == id }),
                  isDirectory(chat.directory), let url = chat.desktopURL,
                  // Another tab may have been picked in the meantime.
                  selectedProject?.id == project.id, chatApp == app,
                  ClaudeDock.isRunning(app)
            else { return }
            // Unlike a click on the chat, this leaves the keyboard here.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            ClaudeDock.shared.keepKeyboard(from: app)
            _ = try? await NSWorkspace.shared.open(url, configuration: configuration)
            if docksChat { ClaudeDock.shared.placeWhenReady() }
        }
    }

    private func claudeTerminal(_ sessionID: String, in projectID: UUID) -> TerminalSession? {
        terminals(for: projectID).sessions.first { $0.claudeSessionID == sessionID && !$0.isExited }
    }

    func isClaudeSessionOpen(_ sessionID: String, in projectID: UUID) -> Bool {
        claudeTerminal(sessionID, in: projectID)?.isRunning == true
    }

    /// Brings up the chat's app on it, starting the app if needed. Without the
    /// app, the chat opens in a terminal.
    func showInApp(_ chat: ChatSession, in project: DevProject) {
        markChatSeen(chat.id, app: chat.app)
        guard chat.app == .claude else { return present(chat, in: project) }
        Task {
            guard await releaseBackgroundChat(chat.id) else { return }
            present(chat, in: project)
        }
    }

    private func present(_ chat: ChatSession, in project: DevProject) {
        guard let url = chat.desktopURL, open(url, in: chat.app) else { return openInTerminal(chat, in: project) }
        if docksChat { ClaudeDock.shared.placeWhenReady() }
    }

    /// A new chat in the app, or in a terminal without the app.
    func newChat(_ app: ChatApp, in project: DevProject) {
        guard let path = project.chatProject(for: app), isDirectory(path) else { return }
        guard let url = app.newChatURL(folder: path), open(url, in: app) else {
            newTerminal(in: project, directory: path)
            terminals(for: project.id).active?.type(command(app))
            return
        }
        if docksChat { ClaudeDock.shared.placeWhenReady() }
    }

    /// Only the app itself will do: a browser also claims some of these links.
    private func open(_ url: URL, in app: ChatApp) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil
            && NSWorkspace.shared.open(url)
    }

    private func command(_ app: ChatApp) -> String {
        // Set when the app itself was started from inside Claude Code.
        app == .claude ? "env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT claude" : "codex"
    }

    /// Resumes a chat in its own terminal.
    private func openInTerminal(_ chat: ChatSession, in project: DevProject) {
        guard UUID(uuidString: chat.id) != nil, isDirectory(chat.directory) else { return }
        let existing = claudeTerminal(chat.id, in: project.id)
        if let existing, existing.hasRunningCommand || existing.claudeStartedAt.timeIntervalSinceNow > -5 {
            showTerminal(existing.id, in: project.id)
            return
        }
        // Two programs writing one chat would tangle it.
        if existing == nil, chat.lastActivity.timeIntervalSinceNow > -60,
           !TerminalConfirmation.resumeActiveChat(title(of: chat)) {
            return
        }
        if let existing { closeTerminal(existing.id, in: project.id) }
        newTerminal(in: project, directory: chat.directory)
        guard let session = terminals(for: project.id).active else { return }
        session.claudeSessionID = chat.id
        session.claudeStartedAt = Date()
        session.rename(title(of: chat))
        session.type("\(command(chat.app)) \(chat.app == .claude ? "--resume" : "resume") \(chat.id)")
    }

    // MARK: - Workspace folders

    /// A project that is one folder becomes a workspace file the user saves.
    func addFoldersToWorkspace(of project: DevProject) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Chọn thư mục để thêm vào workspace"
        panel.prompt = "Thêm"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let added = panel.urls.map { $0.standardizedFileURL.path }

        do {
            if project.isWorkspace {
                try VSCodeWorkspace.add(added, toFileAt: project.path)
            } else {
                guard let file = chooseWorkspaceFile(for: project) else { return }
                try VSCodeWorkspace.create(at: file.path, folders: [project.path] + added)
                list.move(project.id, to: file)
                directoryErrors[project.path] = nil
                folderCache[project.id] = nil
                expanded[project.id, default: []].insert(project.path)
                persist()
            }
            expanded[project.id, default: []].formUnion(added)
        } catch {
            errorMessage = "Không thêm được thư mục: \(error.localizedDescription)"
        }
        refresh()
    }

    private func chooseWorkspaceFile(for project: DevProject) -> URL? {
        let panel = NSSavePanel()
        panel.message = "Lưu workspace để mở nhiều thư mục cùng lúc"
        panel.nameFieldStringValue = "\(project.name).\(VSCodeWorkspace.fileExtension)"
        panel.directoryURL = URL(fileURLWithPath: project.path).deletingLastPathComponent()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, var url = panel.url else { return nil }
        if !VSCodeWorkspace.isWorkspaceFile(url.path) {
            url.appendPathExtension(VSCodeWorkspace.fileExtension)
        }
        guard !list.known.contains(where: { $0.path == url.standardizedFileURL.path }) else {
            errorMessage = "Workspace này đã có trong danh sách dự án. Hãy chọn tên khác."
            return nil
        }
        return url
    }

    /// Only the workspace file changes; the folder and its open files stay.
    func removeFromWorkspace(_ folder: String, of project: DevProject) {
        do {
            try VSCodeWorkspace.remove(folder, fromFileAt: project.path)
            expanded[project.id]?.remove(folder)
            listings[folder] = nil
        } catch {
            errorMessage = "Không gỡ được thư mục: \(error.localizedDescription)"
        }
        refresh()
    }

    // MARK: - Tree and file

    /// Re-reads what the current tab shows, so changes made by other tools appear.
    func refresh() {
        guard let project = selectedProject else {
            watch([])
            git.load(folders: [])
            return
        }
        let folders: [WorkspaceFolder]
        do {
            folders = try project.loadFolders()
            directoryErrors[project.path] = nil
        } catch {
            folders = []
            directoryErrors[project.path] = error.localizedDescription
        }
        if folderCache[project.id] != folders { folderCache[project.id] = folders }
        // A workspace opens with all its folders expanded, as VS Code does.
        if project.isWorkspace, expanded[project.id] == nil, !folders.isEmpty {
            expanded[project.id] = Set(folders.map(\.path))
        }

        watch(folders.map(\.path))
        for folder in folders { loadDirectory(folder.path) }
        for path in expanded[project.id] ?? [] {
            loadDirectory(path)
        }
        loadActiveDocument()
        loadGitStatus()
        git.load(folders: folders.map(\.path))
        let names = Dictionary(folders.map { ($0.name, $0.path) }) { first, _ in first }
        let configurations = Dictionary(uniqueKeysWithValues: folders.map {
            ($0.path, RunConfigurations.load(root: $0.path, folders: names))
        })
        if configurations != runConfigurations { runConfigurations = configurations }
        showTaskAppearances(in: project)
        reloadBoards(project)
    }

    /// Gives each task terminal the icon, color and group its task has now.
    private func showTaskAppearances(in project: DevProject) {
        for session in terminals(for: project.id).sessions where session.runItemID != nil {
            for folder in folders(of: project) {
                guard let configurations = runConfigurations[folder.path] else { continue }
                // A workspace adds the folder to the title of its task terminals.
                let suffix = project.isWorkspace ? " · \(folder.name)" : ""
                guard let name = session.taskName, name.hasSuffix(suffix),
                      let appearance = configurations.appearance(ofTask: String(name.dropLast(suffix.count)))
                else { continue }
                session.show(appearance)
                break
            }
        }
    }

    /// One git process at a time; changes that arrive meanwhile run it once more.
    private func loadGitStatus() {
        guard gitTask == nil else {
            gitIsStale = true
            return
        }
        guard let project = selectedProject else { return }
        let roots = folders(of: project).map(\.path)
        gitTask = Task {
            let statuses = await Task.detached(priority: .utility) {
                roots.map { ($0, GitStatus.load(directory: $0)) }
            }.value
            gitTask = nil
            let isCurrent = selectedProject?.id == project.id
            if isCurrent { gitStatuses = Dictionary(uniqueKeysWithValues: statuses) }
            if gitIsStale || !isCurrent {
                gitIsStale = false
                loadGitStatus()
            }
        }
    }

    private func watch(_ paths: [String]) {
        guard paths != watchedPaths else { return }
        watchedPaths = paths
        watcher = paths.isEmpty ? nil : FolderWatcher(paths: paths) { [weak self] in self?.refresh() }
    }

    // MARK: - Terminals

    /// How many terminals have a command running, in one project or in all.
    func runningCommandCount(in projectID: UUID? = nil) -> Int {
        let states = projectID.map { [terminals(for: $0)] } ?? Array(terminalsByProject.values)
        return states.flatMap(\.sessions).filter(\.hasRunningCommand).count
    }

    func terminals(for projectID: UUID) -> ProjectTerminals {
        terminalsByProject[projectID] ?? ProjectTerminals()
    }

    /// Gives a project its first shell the first time it is shown.
    func prepareTerminal(for project: DevProject) {
        guard terminalsByProject[project.id] == nil else { return }
        if let saved = pendingTerminals[project.id] {
            restoreTerminals(saved, in: project)
        } else {
            newTerminal(in: project)
            // Opening the first shell was not asked for.
            prefersTerminal = false
        }
    }

    /// Opens a shell in the panel, in `directory` when one is given.
    func newTerminal(in project: DevProject, directory: String? = nil) {
        prefersTerminal = true
        // In a workspace, the folder being worked in; otherwise the first one.
        let selected = selections[project.id].flatMap { root(of: $0, in: project)?.path }
        guard let home = directory ?? selected ?? self.directory(of: project), isDirectory(home) else { return }

        var state = terminals(for: project.id)
        let session = TerminalSession(
            metadata: TerminalMetadata(projectID: project.id, number: state.nextNumber),
            directory: home
        )
        state.nextNumber += 1
        state.sessions.append(session)
        state.activeID = session.id
        state.isVisible = true
        terminalsByProject[project.id] = state
    }

    /// The buttons to show: not those that already have a terminal. A compound
    /// task opens terminals named after its parts, so their buttons go too.
    func availableRunItems(in project: DevProject) -> [RunItem] {
        let sessions = terminals(for: project.id).sessions
        let opened = Set(sessions.compactMap(\.runItemID))
        let taskNames = Set(sessions.filter { $0.runItemID != nil }.compactMap(\.taskName))
        return folders(of: project).flatMap { folder in
            let configurations = runConfigurations[folder.path]
            let buttonTasks = Set(configurations?.buttons.map(\.task) ?? [])
            return (configurations?.items ?? []).compactMap { item -> RunItem? in
                // A toolbar button's task is not offered twice.
                if item.kind == .task, buttonTasks.contains(item.name) { return nil }
                var item = item
                if project.isWorkspace { item.folder = folder.path }
                let title = terminalTitle(item.name, folder: item.folder, in: project)
                return opened.contains(item.id) || (item.kind == .task && taskNames.contains(title))
                    ? nil : item
            }
        }
    }

    /// Folders of a workspace often share task names, so the title says which.
    private func terminalTitle(_ name: String, folder: String?, in project: DevProject) -> String {
        guard let folder, let root = folders(of: project).first(where: { $0.path == folder })
        else { return name }
        return "\(name) · \(root.name)"
    }

    var runProblems: [String] {
        guard let project = selectedProject else { return [] }
        return folders(of: project).flatMap { folder in
            (runConfigurations[folder.path]?.problems ?? []).map {
                project.isWorkspace ? "\(folder.name): \($0)" : $0
            }
        }
    }

    private func saveBeforeRun(_ file: String) -> Bool {
        guard isDirty(file) else { return true }
        let alert = NSAlert()
        alert.messageText = "Lưu “\(URL(fileURLWithPath: file).lastPathComponent)” trước khi chạy?"
        alert.addButton(withTitle: "Lưu và chạy")
        alert.addButton(withTitle: "Hủy").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn && save(file)
    }

    func flutterAction(_ action: FlutterAction, _ session: TerminalSession) {
        guard action == .restart ? session.restartReady : session.flutterReady == true else { return }
        if let file = activeFilePath, file.hasSuffix(".dart"), isDirty(file), !save(file) { return }
        session.sendFlutter(action)
    }

    func runAndDebug() {
        guard let project = selectedProject else { return }
        let file = activeFilePath
        if let file, !saveBeforeRun(file) { return }
        let roots = folders(of: project)
        let candidates = file.flatMap { root(of: $0, in: project) }.map { [$0] } ?? roots
        do {
            var choices: [RunItem] = []
            for folder in candidates {
                let config = loadConfigurations(folder.path, in: project)
                for var item in try config.launchItems() {
                    if project.isWorkspace { item.folder = folder.path }
                    choices.append(item)
                }
            }
            if !choices.isEmpty {
                guard let item = chooseLaunch(choices, in: project) else { return }
                run(item, in: project)
                return
            }
            guard let file, let folder = root(of: file, in: project) else {
                throw RunConfigurationError.invalidFile
            }
            let command = try loadConfigurations(folder.path, in: project).fileCommand(file)
            prefersTerminal = true
            open([command], itemID: "file:" + file, folder: project.isWorkspace ? folder.path : nil, in: project)
        } catch {
            TerminalConfirmation.cannotRun("Run and Debug", reason: error.localizedDescription)
        }
    }

    private func chooseLaunch(_ choices: [RunItem], in project: DevProject) -> RunItem? {
        guard choices.count > 1 else { return choices.first }
        let alert = NSAlert()
        alert.messageText = "Chọn cấu hình chạy"
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        for item in choices {
            picker.menu?.addItem(withTitle: terminalTitle(item.name, folder: item.folder, in: project),
                                 action: nil, keyEquivalent: "")
        }
        picker.selectItem(at: 0)
        alert.accessoryView = picker
        alert.addButton(withTitle: "Chạy")
        alert.addButton(withTitle: "Hủy").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn, choices.indices.contains(picker.indexOfSelectedItem)
        else { return nil }
        return choices[picker.indexOfSelectedItem]
    }

    /// Runs a task or launch configuration, each command in a new terminal of its name.
    func run(_ item: RunItem, in project: DevProject) {
        guard let home = item.folder ?? directory(of: project) else { return }
        do {
            // Read again, so an edit made a moment ago counts.
            let commands = try loadConfigurations(home, in: project)
                .commands(for: item, activeFile: activeFilePath)
            if item.kind == .launch {
                guard !commands.isEmpty else { throw RunConfigurationError.invalidLaunch }
                prefersTerminal = true
            }
            open(commands, itemID: item.id, folder: item.folder, in: project)
        } catch {
            TerminalConfirmation.cannotRun(item.name, reason: error.localizedDescription)
        }
    }

    /// Compose files are only read once the user picks them, and only from inside the project.
    func addComposeFiles(to project: DevProject) {
        let roots = folders(of: project).map(\.path)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.yaml]
        panel.directoryURL = roots.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
        panel.message = "Chọn file Compose trong thư mục dự án"
        panel.prompt = "Thêm"
        guard panel.runModal() == .OK else { return }
        let picked = panel.urls.map { $0.standardizedFileURL.path }
        let inside = picked.filter { file in roots.contains { file.hasPrefix($0 + "/") } }
        if inside.count < picked.count {
            errorMessage = "Chỉ thêm được file nằm trong thư mục dự án."
        }
        list.addComposeFiles(inside, to: project.id)
        persist()
    }

    func removeComposeFile(_ file: String, from project: DevProject) {
        list.removeComposeFile(file, from: project.id)
        persist()
    }

    /// Opens a Docker log or shell in a terminal of its own, or shows the one already running it.
    func openDocker(_ command: RunCommand, in project: DevProject) {
        prefersTerminal = true
        let folders = folders(of: project)
        // In a workspace the same service name may be in two folders.
        let folder = project.isWorkspace
            ? folders.first { command.directory == $0.path || command.directory.hasPrefix($0.path + "/") }?.path
            : nil
        open([command], itemID: "docker:\(command.directory):\(command.name)", folder: folder, in: project)
    }

    /// Roots whose `tasks.json` has tasks, each with its own "run all" button.
    func foldersWithTasks(in project: DevProject) -> [WorkspaceFolder] {
        folders(of: project).filter { folder in
            guard let configurations = runConfigurations[folder.path] else { return false }
            let alone = Set(configurations.buttons.map(\.task))
            return configurations.items.contains { $0.kind == .task && !alone.contains($0.name) }
        }
    }

    func runAllTasks(of folder: WorkspaceFolder, in project: DevProject) {
        do {
            let commands = try loadConfigurations(folder.path, in: project)
                .commandsForAllTasks(activeFile: activeFilePath)
            open(commands, itemID: "all:\(folder.path)",
                 folder: project.isWorkspace ? folder.path : nil, in: project)
        } catch {
            TerminalConfirmation.cannotRun("Tất cả task của \(folder.name)", reason: error.localizedDescription)
        }
    }

    // MARK: - Toolbar buttons

    func buttonItemID(_ button: ToolbarButton, in folder: WorkspaceFolder) -> String {
        "button:\(folder.path):\(button.task)"
    }

    /// Runs the button's task in its own terminal, or shows it while it runs.
    func press(_ button: ToolbarButton, of folder: WorkspaceFolder, in project: DevProject) {
        let itemID = buttonItemID(button, in: folder)
        if let run = buttonRuns.running.first(where: { $0.itemID == itemID && $0.projectID == project.id }) {
            showTerminal(run.terminalID, in: project.id)
            return
        }
        do {
            let configurations = loadConfigurations(folder.path, in: project)
            guard let item = configurations.items.first(where: { $0.kind == .task && $0.name == button.task })
            else { return TerminalConfirmation.cannotRun(button.title, reason: "Task này không còn trong tasks.json.") }
            let commands = try configurations.commands(for: item, activeFile: activeFilePath)
            guard commands.count == 1, let command = commands.first else {
                return TerminalConfirmation.cannotRun(button.title, reason: "Button chỉ chạy được task gồm một lệnh.")
            }
            guard isDirectory(command.directory) else {
                return TerminalConfirmation.cannotRun(button.title, reason: "Không có thư mục \(command.directory).")
            }
            let title = terminalTitle(command.name, folder: project.isWorkspace ? folder.path : nil, in: project)
            if let existing = terminals(for: project.id).sessions.first(where: {
                $0.matchesRun(itemID, title: title)
            }) {
                if existing.hasRunningCommand { return showTerminal(existing.id, in: project.id) }
                closeTerminal(existing.id, in: project.id)
            }
            start(command, title: title, itemID: itemID, in: project) { [buttonRuns] script, terminalID in
                // Without its record the command still runs, it just is not reported.
                do {
                    try buttonRuns.began(ButtonRun(
                        terminalID: terminalID, projectID: project.id, itemID: itemID, title: button.title,
                        closesTerminal: button.closesTerminal
                    ))
                } catch {
                    return script
                }
                return buttonRuns.wrap(script, terminalID: terminalID)
            }
        } catch {
            TerminalConfirmation.cannotRun(button.title, reason: error.localizedDescription)
        }
    }

    func showButtonTerminal(_ run: ButtonRun) {
        guard projects.contains(where: { $0.id == run.projectID }) else { return }
        select(run.projectID)
        showTerminal(run.terminalID, in: run.projectID)
    }

    private func checkButtonRuns() {
        guard !buttonRuns.running.isEmpty else { return }
        let closing = buttonRuns.check { run in
            guard let session = terminals(for: run.projectID).sessions.first(where: { $0.id == run.terminalID })
            else { return .gone }
            return session.isExited || session.isAwaitingClose ? .idle : .busy
        }
        closing.forEach { closeTerminal($0.terminalID, in: $0.projectID) }
    }

    private func loadConfigurations(_ root: String, in project: DevProject) -> RunConfigurations {
        let names = Dictionary(folders(of: project).map { ($0.name, $0.path) }) { first, _ in first }
        return RunConfigurations.load(root: root, folders: names)
    }

    private func open(_ commands: [RunCommand], itemID: String, folder: String?, in project: DevProject) {
        for command in commands {
            guard isDirectory(command.directory) else {
                TerminalConfirmation.cannotRun(command.name, reason: "Không có thư mục \(command.directory).")
                return
            }
            let title = terminalTitle(command.name, folder: folder, in: project)
            let existing = terminals(for: project.id).sessions.first {
                $0.matchesRun(itemID, title: title)
            }
            // A part that is already running, such as the server, is not started
            // twice; a finished one gives up its terminal to the new run.
            if let existing {
                if existing.hasRunningCommand {
                    terminalsByProject[project.id]?.activeID = existing.id
                    terminalsByProject[project.id]?.isVisible = existing.flutterReady == nil
                    continue
                }
                closeTerminal(existing.id, in: project.id)
            }
            start(command, title: title, itemID: itemID, in: project)
        }
    }

    /// `prepare` may change the line typed into the new terminal.
    private func start(
        _ command: RunCommand, title: String, itemID: String, in project: DevProject,
        prepare: (String, UUID) -> String = { script, _ in script }
    ) {
        var state = terminals(for: project.id)
        // A line typed before the shell reads it is cut at 1024 bytes, so a long
        // command goes in through the environment instead.
        var script = command.script
        var environment = command.environment
        if script.utf8.count > 900 {
            environment["MACPULSE_TASK"] = script
            script = "eval \"$MACPULSE_TASK\""
        }
        let session = TerminalSession(
            metadata: TerminalMetadata(
                projectID: project.id, number: state.nextNumber,
                taskName: title, runItemID: itemID,
                icon: command.appearance.icon, color: command.appearance.color,
                group: command.appearance.group
            ),
            directory: command.directory,
            extraEnvironment: environment
        )
        state.nextNumber += 1
        state.sessions.append(session)
        state.activeID = session.id
        session.flutterReady = command.isFlutter ? false : nil
        state.isVisible = !command.isFlutter
        terminalsByProject[project.id] = state
        watchClose(of: session, in: project.id)
        session.launchFile = activeFilePath
        session.run(prepare(script, session.id))
    }

    /// Stops the task in this terminal and runs it again from its file.
    func restart(_ session: TerminalSession, in project: DevProject) {
        guard let itemID = session.runItemID else { return }
        if itemID.hasPrefix("file:") {
            let path = String(itemID.dropFirst("file:".count))
            do {
                guard let folder = root(of: path, in: project) else { throw RunConfigurationError.invalidFile }
                let command = try loadConfigurations(folder.path, in: project).fileCommand(path)
                guard saveBeforeRun(path) else { return }
                closeTerminal(session.id, in: project.id)
                let title = terminalTitle(command.name, folder: project.isWorkspace ? folder.path : nil, in: project)
                start(command, title: title, itemID: itemID, in: project)
            } catch {
                TerminalConfirmation.cannotRun(session.title, reason: error.localizedDescription)
            }
            return
        }
        for folder in folders(of: project) {
            let configurations = loadConfigurations(folder.path, in: project)
            if let button = configurations.buttons.first(where: { buttonItemID($0, in: folder) == itemID }) {
                closeTerminal(session.id, in: project.id)
                press(button, of: folder, in: project)
                return
            }
            let prefix = project.isWorkspace ? folder.path : nil
            let commands: [RunCommand]
            if itemID == "all:\(folder.path)" {
                commands = (try? configurations.commandsForAllTasks(activeFile: activeFilePath)) ?? []
            } else if let item = configurations.items.first(where: {
                var item = $0
                item.folder = prefix
                return item.id == itemID
            }) {
                let file = item.kind == .launch ? session.launchFile ?? activeFilePath : activeFilePath
                if item.kind == .launch, let file, !saveBeforeRun(file) { return }
                commands = (try? configurations.commands(for: item, activeFile: file)) ?? []
            } else {
                continue
            }
            guard let command = commands.first(where: {
                terminalTitle($0.name, folder: prefix, in: project) == session.taskName
            }) else { continue }
            let title = session.taskName ?? session.title
            let customName = session.customName
            closeTerminal(session.id, in: project.id)
            start(command, title: title, itemID: itemID, in: project)
            terminals(for: project.id).active?.launchFile = session.launchFile
            terminals(for: project.id).active?.rename(customName ?? "")
            return
        }
        TerminalConfirmation.cannotRun(session.title, reason: "Task này không còn trong tasks.json.")
    }

    /// Keeps the list and ⌘W on the pane that has the keyboard.
    func terminalGotFocus(_ view: NSResponder) {
        guard let id = list.selectedID,
              let session = terminals(for: id).sessions.first(where: { $0.view === view }),
              terminalsByProject[id]?.activeID != session.id
        else { return }
        terminalsByProject[id]?.activeID = session.id
    }

    /// Selects a terminal and opens the panel if it is hidden.
    func showTerminal(_ id: UUID, in projectID: UUID) {
        prefersTerminal = true
        selectTerminal(id, in: projectID)
        terminalsByProject[projectID]?.isVisible = true
    }

    func selectTerminal(_ id: UUID, in projectID: UUID) {
        terminalsByProject[projectID]?.activeID = id
    }

    /// Asks first when a command would be stopped.
    func requestCloseTerminals(except keptID: UUID, in projectID: UUID) {
        let others = terminals(for: projectID).sessions.filter { $0.id != keptID }
        guard TerminalConfirmation.closeTerminals(others) else { return }
        selectTerminal(keptID, in: projectID)
        others.forEach { closeTerminal($0.id, in: projectID) }
    }

    func closeTerminal(_ id: UUID, in projectID: UUID) {
        guard var state = terminalsByProject[projectID],
              let index = state.sessions.firstIndex(where: { $0.id == id })
        else { return }
        state.sessions.remove(at: index).close()
        if state.activeID == id {
            state.activeID = state.sessions.isEmpty
                ? nil
                : state.sessions[min(index, state.sessions.count - 1)].id
        }
        if state.sessions.isEmpty {
            state.isVisible = false
        }
        terminalsByProject[projectID] = state
    }

    /// Hiding keeps the shells running. Showing an empty panel starts one.
    func toggleTerminal(for project: DevProject) {
        let state = terminals(for: project.id)
        if !state.isVisible, state.sessions.isEmpty {
            newTerminal(in: project)
        } else {
            terminalsByProject[project.id, default: state].isVisible.toggle()
        }
    }

    /// A single click previews a file; `pinned` keeps its tab.
    func activate(_ node: ProjectFileNode, pinned: Bool = false) {
        guard let id = list.selectedID else { return }
        ranges[id] = nil
        selections[id] = node.path
        if node.isDirectory {
            if expanded[id, default: []].remove(node.path) == nil {
                expanded[id, default: []].insert(node.path)
                loadDirectory(node.path)
            }
        } else {
            git.closeDiff()
            editors[id, default: EditorTabs()].open(node.path)
            if pinned { editors[id]?.pin(node.path) }
            loadActiveDocument()
        }
    }

    // MARK: - Quick open

    func toggleQuickOpen(in window: NSWindow?) {
        guard quickOpen == nil else { return closeQuickOpen() }
        guard let project = selectedProject else { return }
        responderBeforeQuickOpen = window?.firstResponder
        let folders = folders(of: project)
        let paths = ([selectedFile].compactMap { $0 } + (recentFiles[project.id] ?? []) + tabs.paths)
        var seen: Set<String> = []
        let recent = paths
            .filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0) }
            .map { QuickOpenFile(path: $0, relativePath: displayPath($0, in: project)) }
        // As in VS Code, the file before the current one comes first.
        let ordered = recent.first?.path == selectedFile && recent.count > 1
            ? Array(recent.dropFirst()) + [recent[0]]
            : recent
        quickOpen = QuickOpenModel(roots: folders, recent: ordered)
    }

    func closeQuickOpen(restoringFocus: Bool = true) {
        guard let quickOpen else { return }
        quickOpen.cancel()
        self.quickOpen = nil
        let previous = responderBeforeQuickOpen as? NSView
        if restoringFocus, let window = explorerView?.window ?? previous?.window {
            window.makeFirstResponder(previous?.window === window ? previous : nil)
        }
    }

    func openFromQuickOpen(_ file: QuickOpenFile) {
        closeQuickOpen(restoringFocus: false)
        // The docked chat window takes the editor's place.
        if showsChat || sidebarMode == .boards { sidebarMode = .explorer }
        openFile(file.path)
        focusEditorWhenShown(file.path)
    }

    /// The editor appears once the file is read.
    private func focusEditorWhenShown(_ path: String) {
        let window = NSApp.keyWindow
        window?.makeFirstResponder(nil)
        Task {
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                // Stop if the user has already moved on.
                guard selectedFile == path, quickOpen == nil,
                      window?.firstResponder === window else { return }
                if documents[path] != nil, let editor = window?.contentView?
                    .firstSubview(identifiedBy: ProjectFocusRegion.editorIdentifier) {
                    window?.makeFirstResponder(editor)
                    return
                }
            }
        }
    }

    private func rememberRecent(_ path: String) {
        guard let id = list.selectedID else { return }
        var paths = recentFiles[id] ?? []
        paths.removeAll { $0 == path }
        recentFiles[id] = Array(([path] + paths).prefix(20))
    }

    // MARK: - Database

    func newDatabaseConnection(in project: DevProject) {
        DatabaseConnectionWindow.show(projectID: project.id, editing: nil, model: databases)
    }

    /// Opens like a file: a preview tab until pinned.
    func openTable(_ table: TableRef, pinned: Bool = false) {
        guard let id = list.selectedID else { return }
        git.closeDiff()
        prefersTerminal = false
        editors[id, default: EditorTabs()].open(table.path)
        if pinned { editors[id]?.pin(table.path) }
    }

    /// The table whose script panel stands where the terminal is.
    var scriptTable: TableRef? {
        // The docked chat window hides the table, and the terminal stays below it.
        let chatCovers = docksChat && isSidebarVisible
            && chatApp.flatMap { selectedProject?.chatProject(for: $0) } != nil
        guard sidebarMode != .boards, !chatCovers, !prefersTerminal, git.selection == nil,
              let table = selectedFile.flatMap(TableRef.init(path:)),
              databases.connection(table.connectionID) != nil
        else { return nil }
        return table
    }

    /// Runs the selected part of the active script, else the line the cursor is
    /// on; the whole script when the editor does not have the focus.
    func runScript(in project: DevProject, on table: TableRef) {
        guard let file = scripts.activeFile(of: project.id),
              let text = scripts.text(file, in: project.id)
        else { return }
        var script = text
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.string == text {
            let selection = editor.selectedRange()
            if selection.length > 0 {
                script = (text as NSString).substring(with: selection)
            } else {
                let line = SQLScript.line(in: text, at: selection.location)
                guard !SQLScript.statements(line.text).isEmpty else { return NSSound.beep() }
                // Half of a DELETE or UPDATE can reach more rows than the whole.
                // One without WHERE is confirmed by `runSQL` as it is.
                let verb = line.text.lowercased().split { !$0.isLetter }.first
                if line.isPartial, verb == "delete" || verb == "update", !SQLScript.isDestructive(line.text),
                   !TerminalConfirmation.runLine(line.text) {
                    return
                }
                script = line.text
            }
        }
        runSQL(script, key: file, on: table)
    }

    /// Runs statements after confirming those that destroy data. Rows they
    /// return take the table's place; errors are shown in a dialog.
    func runSQL(_ script: String, key: URL? = nil, on table: TableRef) {
        guard let connection = databases.connection(table.connectionID),
              databases.confirmDiscard(table)
        else { return }
        let destructive = SQLScript.statements(script).filter(SQLScript.isDestructive)
        if !destructive.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Chạy lệnh làm mất dữ liệu trên “\(connection.displayName)”?"
            alert.informativeText = destructive.prefix(5).map { String($0.prefix(200)) }.joined(separator: "\n\n")
            alert.addButton(withTitle: "Chạy")
            alert.addButton(withTitle: "Hủy")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        databases.retryKeychain()
        scripts.run(
            key ?? URL(fileURLWithPath: "/query/" + table.table), script: script, connection: connection,
            password: databases.password(for: connection), database: table.database
        ) { [weak self] outcome in
            self?.show(outcome, of: connection, on: table)
        }
    }

    private func show(
        _ outcome: Result<[StatementResult], Error>, of connection: DatabaseConnection, on table: TableRef
    ) {
        let results: [StatementResult]
        switch outcome {
        case .success(let value): results = value
        case .failure(let error):
            DatabaseModel.report("Không chạy được script", error.localizedDescription)
            return
        }
        // Anything but a read may have changed what the tables show.
        if results.contains(where: { $0.error == nil && $0.command != "SELECT" }) {
            databases.reload(connection: connection.id, database: table.database)
        }
        let isOpen = editors.values.contains { $0.paths.contains(table.path) }
        if isOpen, let rows = results.last(where: {
            $0.error == nil && (!$0.columns.isEmpty || $0.command == "SELECT")
        }) {
            databases.tableState(table).show(rows)
        }
        if let failed = results.first(where: { $0.error != nil }) {
            DatabaseModel.report(
                "Lỗi ở câu lệnh \(results.count)", "\(failed.error ?? "")\n\n\(failed.statement.prefix(500))"
            )
        }
    }

    /// Removes a connection and the tabs of its tables.
    func removeConnection(_ connectionID: UUID) {
        for projectID in Array(editors.keys) {
            editors[projectID]?.keep { TableRef(path: $0)?.connectionID != connectionID }
        }
        databases.remove(connectionID)
    }

    // MARK: - Editor tabs

    /// Shows a file in the editor, from outside the file tree.
    func openFile(_ path: String) {
        guard let id = list.selectedID else { return }
        git.closeDiff()
        editors[id, default: EditorTabs()].open(path)
        editors[id]?.pin(path)
        selections[id] = path
        loadActiveDocument()
    }

    func selectTab(_ path: String) {
        guard let id = list.selectedID else { return }
        editors[id]?.open(path)
        // The explorer's selection is a file; a table tab leaves it alone.
        if TableRef(path: path) == nil {
            selections[id] = path
        } else {
            git.closeDiff()
            prefersTerminal = false
        }
        loadActiveDocument()
    }

    func pinTab(_ path: String) {
        guard let id = list.selectedID else { return }
        editors[id]?.pin(path)
    }

    /// Unsaved text is dropped, so the caller asks first.
    func closeTab(_ path: String) {
        guard let id = list.selectedID else { return }
        editors[id]?.close(path)
        if let active = editors[id]?.active, TableRef(path: active) == nil { selections[id] = active }
        release([path])
        loadActiveDocument()
    }

    func edit(_ path: String, text: String) {
        guard var document = documents[path], case .text(let saved) = document.disk else { return }
        document.edited = text == saved ? nil : text
        documents[path] = document
        pinTab(path)
    }

    func isDirty(_ path: String) -> Bool {
        if let table = TableRef(path: path) { return databases.tableState(table).hasChanges }
        return documents[path]?.isDirty == true
    }

    /// Files with unsaved text, open in one project or in any.
    func unsavedPaths(in projectID: UUID? = nil) -> [String] {
        let open = projectID.map { [editors[$0] ?? EditorTabs()] } ?? Array(editors.values)
        return Set(open.flatMap(\.paths)).filter(isDirty).sorted()
    }

    func saveActiveFile() {
        if let table = selectedFile.flatMap(TableRef.init(path:)) {
            NSApp.keyWindow?.makeFirstResponder(nil)
            databases.saveChanges(table)
        } else if let selectedFile {
            save(selectedFile)
        }
    }

    /// Returns false when the text is still unsaved.
    @discardableResult
    func save(_ path: String) -> Bool {
        guard let document = documents[path], let text = document.edited else { return true }
        let url = URL(fileURLWithPath: path)
        // Something else may have written the file since it was opened.
        if ProjectFiles.read(url) != document.disk,
           !TerminalConfirmation.overwrite(url.lastPathComponent) {
            return false
        }
        do {
            try ProjectFiles.write(text, to: url)
        } catch {
            errorMessage = "Không lưu được “\(url.lastPathComponent)”: \(error.localizedDescription)"
            return false
        }
        documents[path] = ProjectDocument(disk: .text(text))
        errorMessage = nil
        return true
    }

    /// Forgets documents that no project has a tab for.
    private func release(_ paths: [String]) {
        let open = Set(editors.values.flatMap(\.paths))
        for path in paths where !open.contains(path) {
            documents[path] = nil
            if let table = TableRef(path: path) { databases.forget(table) }
        }
    }

    /// Opens a file by path relative to the project, expanding its parents.
    func reveal(relativePath: String) {
        guard let project = selectedProject, let home = directory(of: project) else { return }
        var url = URL(fileURLWithPath: home, isDirectory: true)
        let parts = relativePath.split(separator: "/").map(String.init)
        for part in parts.dropLast() {
            url.appendPathComponent(part)
            expanded[project.id, default: []].insert(url.path)
        }
        if let file = parts.last {
            let path = url.appendingPathComponent(file).path
            editors[project.id, default: EditorTabs()].open(path)
            selections[project.id] = path
        }
        refresh()
    }

    // MARK: - Keyboard and drag and drop

    func focusExplorer() {
        explorerView?.window?.makeFirstResponder(explorerView)
    }

    /// The selected item, only while its row is on screen.
    var selectedNode: ProjectFileNode? {
        guard isSidebarVisible else { return nil }
        return treeRows.first { !$0.isDraft && $0.node.path == selection }?.node
    }

    /// The selected items on screen; a folder stands for what is inside it.
    var selectedNodes: [ProjectFileNode] {
        guard isSidebarVisible else { return [] }
        let paths = Set(TreeSelection.topmost(selectedPaths))
        return treeRows.filter { !$0.isDraft && paths.contains($0.node.path) }.map(\.node)
    }

    /// Asks before the selected items go to the Trash. A workspace's folders stay.
    func requestTrashSelection() {
        trashTargets = selectedNodes.filter { !isRoot($0.path) }
    }

    /// With `extending` the range grows. Otherwise a file preview that is open
    /// follows the selection from file to file.
    func moveSelection(by offset: Int, extending: Bool = false) {
        guard let id = list.selectedID else { return }
        let paths = treeRows.filter { !$0.isDraft }.map(\.node.path)
        guard !paths.isEmpty else { return }
        let current = selection.flatMap { paths.firstIndex(of: $0) }
        let next = current.map { min(max($0 + offset, 0), paths.count - 1) } ?? 0
        guard !extending else { return extendSelection(to: paths[next]) }
        ranges[id] = nil
        selections[id] = paths[next]
        if editors[id]?.preview != nil,
           let node = treeRows.first(where: { $0.node.path == paths[next] })?.node, !node.isDirectory {
            activate(node)
        }
    }

    /// The right arrow opens a folder, then steps into it.
    func expandSelection() {
        guard let id = list.selectedID, let node = selectedNode, node.isDirectory else { return }
        if expanded[id]?.contains(node.path) == true {
            moveSelection(by: 1)
        } else {
            activate(node)
        }
    }

    /// The left arrow closes a folder, then steps out to its parent.
    func collapseSelection() {
        guard let id = list.selectedID, let node = selectedNode else { return }
        if node.isDirectory, expanded[id]?.remove(node.path) != nil { return }
        let parent = URL(fileURLWithPath: node.path).deletingLastPathComponent().path
        if !isRoot(node.path), parent != selectedProject?.path { selections[id] = parent }
    }

    /// The folder that new and pasted items go into.
    private var targetDirectory: String? {
        guard let node = selectedNode else { return selectedProject.flatMap(directory) }
        return node.isDirectory
            ? node.path
            : URL(fileURLWithPath: node.path).deletingLastPathComponent().path
    }

    /// Puts the selection on the system clipboard, so Finder can paste it too.
    func copySelection(cut: Bool) {
        let nodes = selectedNodes.filter { !(cut && isRoot($0.path)) }
        guard !nodes.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(nodes.map { URL(fileURLWithPath: $0.path) as NSURL })
        cutMarker = cut ? board.changeCount : nil
    }

    func paste() {
        let board = NSPasteboard.general
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        guard let urls = urls as? [URL], let directory = targetDirectory else { return }
        transfer(urls, into: directory, moving: cutMarker == board.changeCount)
        cutMarker = nil
    }

    /// Items dropped from inside the project move; anything from outside is copied.
    func drop(_ urls: [URL], into directory: String) {
        guard let project = selectedProject else { return }
        var urls = urls
        // Dragging one of the selected rows takes them all along.
        if urls.count == 1, selectedPaths.count > 1, selectedPaths.contains(urls[0].path) {
            urls = selectedNodes.map { URL(fileURLWithPath: $0.path) }
                .filter { $0.path != directory && !directory.hasPrefix($0.path + "/") }
        }
        for url in urls where !isRoot(url.path) {
            transfer([url], into: directory, moving: root(of: url.path, in: project) != nil)
        }
    }

    private func transfer(_ urls: [URL], into directory: String, moving: Bool) {
        guard let id = list.selectedID else { return }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        for url in urls {
            do {
                let result = try moving
                    ? ProjectFileOperations.move(url, into: folder)
                    : ProjectFileOperations.copy(url, into: folder)
                let path = directory + "/" + result.lastPathComponent
                if moving, url.path != path { move(url.path, to: path, in: id) }
                selections[id] = path
                errorMessage = nil
            } catch {
                errorMessage = "Không đưa được “\(url.lastPathComponent)” vào thư mục: \(error.localizedDescription)"
            }
        }
        if directory != selectedProject?.path {
            expanded[id, default: []].insert(directory)
        }
        refresh()
    }

    // MARK: - Commands

    /// Asks first when the text has not been saved.
    func requestCloseTab(_ path: String) {
        if let table = TableRef(path: path) {
            guard databases.confirmDiscard(table) else { return }
        } else if isDirty(path) {
            switch TerminalConfirmation.closeFile(URL(fileURLWithPath: path).lastPathComponent) {
            case .save: guard save(path) else { return }
            case .discard: break
            case .cancel: return
            }
        }
        closeTab(path)
    }

    func cycleTab(by offset: Int) {
        let paths = tabs.paths
        guard let active = tabs.active, let index = paths.firstIndex(of: active) else { return }
        selectTab(paths[(index + offset + paths.count) % paths.count])
    }

    func cycleTerminal(by offset: Int) {
        guard let id = list.selectedID else { return }
        let state = terminals(for: id)
        let sessions = state.clusters.flatMap { $0 }
        guard let index = sessions.firstIndex(where: { $0.id == state.activeID }) else { return }
        selectTerminal(sessions[(index + offset + sessions.count) % sessions.count].id, in: id)
    }

    func requestCloseActiveTerminal() {
        guard let id = list.selectedID, let session = terminals(for: id).active,
              TerminalConfirmation.closeTerminal(session)
        else { return }
        closeTerminal(session.id, in: id)
    }

    // MARK: - Editing the tree

    /// Starts naming a new item. Without a folder it goes beside the selection.
    func beginCreate(isFolder: Bool, in directory: String? = nil) {
        guard let project = selectedProject, let home = self.directory(of: project) else { return }
        let parent = directory ?? selection.map { selected in
            listings[selected] != nil && expanded[project.id]?.contains(selected) == true
                ? selected
                : URL(fileURLWithPath: selected).deletingLastPathComponent().path
        } ?? home
        if parent != project.path {
            expanded[project.id, default: []].insert(parent)
            loadDirectory(parent)
        }
        edit = ProjectTreeEdit(kind: isFolder ? .newFolder : .newFile, parent: parent)
    }

    func beginRename(_ node: ProjectFileNode) {
        guard !isRoot(node.path) else { return }
        edit = ProjectTreeEdit(
            kind: .rename(node.path),
            parent: URL(fileURLWithPath: node.path).deletingLastPathComponent().path
        )
    }

    func cancelEdit() {
        edit = nil
    }

    /// Returns false, leaving the field open, when the name cannot be used.
    @discardableResult
    func commitEdit(_ name: String) -> Bool {
        guard let edit, let id = list.selectedID else { return true }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            self.edit = nil
            return true
        }
        do {
            switch edit.kind {
            case .newFile, .newFolder:
                let url = try ProjectFileOperations.create(
                    name: name,
                    in: URL(fileURLWithPath: edit.parent, isDirectory: true),
                    isDirectory: edit.kind == .newFolder
                )
                let path = edit.parent + "/" + url.lastPathComponent
                selections[id] = path
                if edit.kind == .newFile {
                    editors[id, default: EditorTabs()].open(path)
                    editors[id]?.pin(path)
                }
            case .rename(let old):
                let url = try ProjectFileOperations.rename(URL(fileURLWithPath: old), to: name)
                move(old, to: edit.parent + "/" + url.lastPathComponent, in: id)
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        self.edit = nil
        errorMessage = nil
        refresh()
        return true
    }

    func duplicate(_ node: ProjectFileNode) {
        do {
            _ = try ProjectFileOperations.duplicate(URL(fileURLWithPath: node.path))
            refresh()
        } catch {
            errorMessage = "Không nhân bản được “\(node.name)”: \(error.localizedDescription)"
        }
    }

    func moveToTrash(_ nodes: [ProjectFileNode]) {
        guard let id = list.selectedID else { return }
        var failures: [String] = []
        for node in nodes where !isRoot(node.path) {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: node.path), resultingItemURL: nil)
                move(node.path, to: nil, in: id)
            } catch {
                failures.append("Không chuyển được “\(node.name)” vào Thùng rác: \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
        refresh()
    }

    func collapseAll() {
        guard let id = list.selectedID else { return }
        expanded[id] = []
    }

    /// Carries open folders and files along with a rename, or drops them.
    private func move(_ old: String, to new: String?, in id: UUID) {
        func moved(_ path: String) -> String? {
            guard path == old || path.hasPrefix(old + "/") else { return path }
            return new.map { $0 + path.dropFirst(old.count) }
        }
        expanded[id] = Set((expanded[id] ?? []).compactMap(moved))
        for path in editors[id]?.paths ?? [] {
            let target = moved(path)
            if target != path, let document = documents.removeValue(forKey: path), let target {
                documents[target] = document
            }
        }
        editors[id]?.relocate(moved)
        selections[id] = selections[id].flatMap(moved)
    }

    private func loadDirectory(_ path: String) {
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ProjectFiles.list(URL(fileURLWithPath: path, isDirectory: true)) }
            }.value
            switch result {
            case .success(let listing):
                listings[path] = listing
                directoryErrors[path] = nil
            case .failure(let error):
                listings[path] = nil
                directoryErrors[path] = error.localizedDescription
            }
        }
    }

    private func loadActiveDocument() {
        if let selectedFile { rememberRecent(selectedFile) }
        // A preview reads its own file.
        guard let path = activeFilePath, !FilePreview.isPreviewable(fileName: path) else { return }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ProjectFiles.read(URL(fileURLWithPath: path))
            }.value
            // Unsaved text stays; the tab may also have been closed meanwhile.
            guard !isDirty(path), editors.values.contains(where: { $0.paths.contains(path) })
            else { return }
            documents[path] = ProjectDocument(disk: result)
        }
    }

    private static func defaultStore() -> DevProjectStore {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_FILE"] {
            return DevProjectStore(fileURL: URL(fileURLWithPath: path))
        }
        #endif
        return DevProjectStore()
    }
}

private extension NSView {
    func firstSubview(identifiedBy identifier: NSUserInterfaceItemIdentifier) -> NSView? {
        if self.identifier == identifier { return self }
        for view in subviews {
            if let found = view.firstSubview(identifiedBy: identifier) { return found }
        }
        return nil
    }
}
