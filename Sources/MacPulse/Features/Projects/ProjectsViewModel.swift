import AppKit
import Foundation
import MacPulseCore
import Observation

struct ProjectTreeRow: Identifiable {
    let node: ProjectFileNode
    let depth: Int
    let isExpanded: Bool
    /// The row of an item that is still being named.
    var isDraft = false

    var id: String { node.path }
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
    var trashTarget: ProjectFileNode?
    @ObservationIgnored weak var explorerView: NSView?
    @ObservationIgnored private var cutMarker: Int?
    private(set) var edit: ProjectTreeEdit?
    private(set) var gitStatus = GitStatus()
    private var selections: [UUID: String] = [:]
    @ObservationIgnored private var gitTask: Task<Void, Never>?
    @ObservationIgnored private var gitIsStale = false

    private var terminalsByProject: [UUID: ProjectTerminals] = [:]
    /// The buttons read from the selected project's `.vscode` folder.
    private(set) var runConfigurations = RunConfigurations()
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var watchedPath: String?

    private var expanded: [UUID: Set<String>] = [:]
    private var editors: [UUID: EditorTabs] = [:]
    /// Terminals from the last run, started when their project is first shown.
    @ObservationIgnored private var pendingTerminals: [UUID: AppState.Terminals] = [:]
    private let store: DevProjectStore

    init(store: DevProjectStore = ProjectsViewModel.defaultStore()) {
        self.store = store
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
        restore(AppStateController.shared.state.projects)
        attachTerminals(closingUnlisted: listIsLoaded)
        watchRunningCommands()
    }

    // MARK: - Restore

    private func restore(_ saved: [String: AppState.Project]) {
        for project in list.projects {
            guard let state = saved[project.id.uuidString] else { continue }
            expanded[project.id] = state.expanded
            var tabs = state.tabs ?? EditorTabs()
            // State saved before there were tabs has only the one file.
            if state.tabs == nil, let file = state.openFile {
                tabs.open(file)
            }
            let drafts = state.drafts ?? [:]
            // A tab with unsaved text stays even if its file is gone.
            tabs.keep { drafts[$0] != nil || FileManager.default.fileExists(atPath: $0) }
            for (path, draft) in drafts where tabs.paths.contains(path) {
                documents[path] = ProjectDocument(disk: .text(draft.base), edited: draft.text)
            }
            editors[project.id] = tabs
            selections[project.id] = state.selection
            pendingTerminals[project.id] = state.terminals
        }
    }

    /// Keeps the running marks on terminal and project tabs current.
    private func watchRunningCommands() {
        Task { [weak self] in
            while let self {
                terminalsByProject.values.flatMap(\.sessions).forEach { $0.refreshRunning() }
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
            for info in infos {
                let session = TerminalSession(attachingTo: info)
                session.rename(saved?.names?[info.id.uuidString] ?? "")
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
            state.openFile = editors[project.id]?.active
            state.tabs = editors[project.id]
            state.selection = selections[project.id]
            state.terminals = terminalsByProject[project.id].map(snapshot)
                ?? pendingTerminals[project.id]
            state.drafts = drafts(for: editors[project.id]?.paths ?? [])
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
        return saved
    }

    private func restoreTerminals(_ saved: AppState.Terminals, in project: DevProject) {
        // Keep them for later while the folder is missing, e.g. an unmounted disk.
        guard isDirectory(project.path) else { return }
        pendingTerminals[project.id] = nil
        // State saved by an earlier version may still hold task terminals.
        let saved = saved.withoutTasks()

        var state = ProjectTerminals()
        state.sessions = saved.sessions.map {
            let session = TerminalSession(
                metadata: TerminalMetadata(projectID: project.id, number: $0.number),
                directory: isDirectory($0.directory) ? $0.directory : project.path,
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

    /// The highlighted file or folder.
    var selection: String? {
        list.selectedID.flatMap { selections[$0] }
    }

    var treeRows: [ProjectTreeRow] {
        guard let project = selectedProject else { return [] }
        var rows: [ProjectTreeRow] = []
        appendRows(of: project.path, depth: 0, open: expanded[project.id] ?? [], into: &rows)
        return rows
    }

    private func appendRows(
        of directory: String,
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
            rows.append(ProjectTreeRow(node: node, depth: depth, isExpanded: false, isDraft: true))
        }
        for node in listings[directory]?.nodes ?? [] {
            let isExpanded = node.isDirectory && open.contains(node.path)
            rows.append(ProjectTreeRow(node: node, depth: depth, isExpanded: isExpanded))
            if isExpanded {
                appendRows(of: node.path, depth: depth + 1, open: open, into: &rows)
            }
        }
    }

    // MARK: - Tabs

    func add(_ url: URL) {
        list.add(url)
        persist()
        refresh()
    }

    func select(_ id: UUID) {
        guard list.selectedID != id else { return }
        edit = nil
        gitStatus = GitStatus()
        runConfigurations = RunConfigurations()
        list.selectedID = id
        persist()
        refresh()
    }

    func remove(_ id: UUID) {
        terminalsByProject[id]?.sessions.forEach { $0.close() }
        terminalsByProject[id] = nil
        list.remove(id)
        expanded[id] = nil
        let closed = editors.removeValue(forKey: id)?.paths ?? []
        release(closed)
        selections[id] = nil
        pendingTerminals[id] = nil
        edit = nil
        persist()
        refresh()
    }

    private func persist() {
        do {
            try store.save(list)
        } catch {
            errorMessage = "Không lưu được danh sách dự án: \(error.localizedDescription)"
        }
    }

    // MARK: - Tree and file

    /// Re-reads what the current tab shows, so changes made by other tools appear.
    func refresh() {
        watch(selectedProject?.path)
        guard let project = selectedProject else { return }
        loadDirectory(project.path)
        for path in expanded[project.id] ?? [] {
            loadDirectory(path)
        }
        loadActiveDocument()
        loadGitStatus()
        let configurations = RunConfigurations.load(root: project.path)
        if configurations != runConfigurations { runConfigurations = configurations }
    }

    /// One git process at a time; changes that arrive meanwhile run it once more.
    private func loadGitStatus() {
        guard gitTask == nil else {
            gitIsStale = true
            return
        }
        guard let path = selectedProject?.path else { return }
        gitTask = Task {
            let status = await Task.detached(priority: .utility) {
                GitStatus.load(directory: path)
            }.value
            gitTask = nil
            if selectedProject?.path == path { gitStatus = status }
            if gitIsStale || selectedProject?.path != path {
                gitIsStale = false
                loadGitStatus()
            }
        }
    }

    private func watch(_ path: String?) {
        guard path != watchedPath else { return }
        watchedPath = path
        watcher = path.map { path in
            FolderWatcher(path: path) { [weak self] in self?.refresh() }
        }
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
        }
    }

    func newTerminal(in project: DevProject) {
        guard isDirectory(project.path) else { return }

        var state = terminals(for: project.id)
        let session = TerminalSession(
            metadata: TerminalMetadata(projectID: project.id, number: state.nextNumber),
            directory: project.path
        )
        state.nextNumber += 1
        state.sessions.append(session)
        state.activeID = session.id
        state.isVisible = true
        terminalsByProject[project.id] = state
    }

    /// The buttons to show: not those that already have a terminal. A compound
    /// task opens terminals named after its parts, so their buttons go too.
    func availableRunItems(in projectID: UUID) -> [RunItem] {
        let sessions = terminals(for: projectID).sessions
        let opened = Set(sessions.compactMap(\.runItemID))
        let taskNames = Set(sessions.filter { $0.runItemID != nil }.compactMap(\.taskName))
        return runConfigurations.items.filter {
            !opened.contains($0.id) && !($0.kind == .task && taskNames.contains($0.name))
        }
    }

    /// Runs a task or launch configuration, each command in a new terminal of its name.
    func run(_ item: RunItem, in project: DevProject) {
        let commands: [RunCommand]
        do {
            // Read again, so an edit made a moment ago counts.
            commands = try RunConfigurations.load(root: project.path)
                .commands(for: item, activeFile: selectedFile)
        } catch {
            TerminalConfirmation.cannotRun(item.name, reason: error.localizedDescription)
            return
        }
        for command in commands {
            guard isDirectory(command.directory) else {
                TerminalConfirmation.cannotRun(command.name, reason: "Không có thư mục \(command.directory).")
                return
            }
            var state = terminals(for: project.id)
            // A part that is already running, such as the server, is not started twice.
            if let running = state.sessions.first(where: {
                $0.runItemID != nil && $0.taskName == command.name && $0.hasRunningCommand
            }) {
                terminalsByProject[project.id]?.activeID = running.id
                continue
            }
            let session = TerminalSession(
                metadata: TerminalMetadata(
                    projectID: project.id, number: state.nextNumber,
                    taskName: command.name, runItemID: item.id
                ),
                directory: command.directory,
                extraEnvironment: command.environment
            )
            state.nextNumber += 1
            state.sessions.append(session)
            state.activeID = session.id
            state.isVisible = true
            terminalsByProject[project.id] = state
            watchClose(of: session, in: project.id)
            session.run(command.script)
        }
    }

    /// Selects a terminal and opens the panel if it is hidden.
    func showTerminal(_ id: UUID, in projectID: UUID) {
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
        selections[id] = node.path
        if node.isDirectory {
            if expanded[id, default: []].remove(node.path) == nil {
                expanded[id, default: []].insert(node.path)
                loadDirectory(node.path)
            }
        } else {
            editors[id, default: EditorTabs()].open(node.path)
            if pinned { editors[id]?.pin(node.path) }
            loadActiveDocument()
        }
    }

    // MARK: - Editor tabs

    func selectTab(_ path: String) {
        guard let id = list.selectedID else { return }
        editors[id]?.open(path)
        selections[id] = path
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
        selections[id] = editors[id]?.active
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
        documents[path]?.isDirty == true
    }

    /// Files with unsaved text, open in one project or in any.
    func unsavedPaths(in projectID: UUID? = nil) -> [String] {
        let open = projectID.map { [editors[$0] ?? EditorTabs()] } ?? Array(editors.values)
        return Set(open.flatMap(\.paths)).filter(isDirty).sorted()
    }

    func saveActiveFile() {
        if let selectedFile { save(selectedFile) }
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
        }
    }

    /// Opens a file by path relative to the project, expanding its parents.
    func reveal(relativePath: String) {
        guard let project = selectedProject else { return }
        var url = project.url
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

    func moveSelection(by offset: Int) {
        guard let id = list.selectedID else { return }
        let paths = treeRows.filter { !$0.isDraft }.map(\.node.path)
        guard !paths.isEmpty else { return }
        let current = selection.flatMap { paths.firstIndex(of: $0) }
        let next = current.map { min(max($0 + offset, 0), paths.count - 1) } ?? 0
        selections[id] = paths[next]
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
        if parent != selectedProject?.path { selections[id] = parent }
    }

    /// The folder that new and pasted items go into.
    private var targetDirectory: String? {
        guard let node = selectedNode else { return selectedProject?.path }
        return node.isDirectory
            ? node.path
            : URL(fileURLWithPath: node.path).deletingLastPathComponent().path
    }

    /// Puts the selection on the system clipboard, so Finder can paste it too.
    func copySelection(cut: Bool) {
        guard let node = selectedNode else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([URL(fileURLWithPath: node.path) as NSURL])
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
        guard let root = selectedProject?.path else { return }
        for url in urls {
            transfer([url], into: directory, moving: url.path.hasPrefix(root + "/"))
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
        if isDirty(path) {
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
        guard let index = state.sessions.firstIndex(where: { $0.id == state.activeID }) else { return }
        selectTerminal(state.sessions[(index + offset + state.sessions.count) % state.sessions.count].id, in: id)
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
        guard let project = selectedProject else { return }
        let parent = directory ?? selection.map { selected in
            listings[selected] != nil && expanded[project.id]?.contains(selected) == true
                ? selected
                : URL(fileURLWithPath: selected).deletingLastPathComponent().path
        } ?? project.path
        if parent != project.path {
            expanded[project.id, default: []].insert(parent)
            loadDirectory(parent)
        }
        edit = ProjectTreeEdit(kind: isFolder ? .newFolder : .newFile, parent: parent)
    }

    func beginRename(_ node: ProjectFileNode) {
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

    func moveToTrash(_ node: ProjectFileNode) {
        guard let id = list.selectedID else { return }
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: node.path), resultingItemURL: nil)
            move(node.path, to: nil, in: id)
            refresh()
        } catch {
            errorMessage = "Không chuyển được “\(node.name)” vào Thùng rác: \(error.localizedDescription)"
        }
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
        // A preview reads its own file.
        guard let path = selectedFile, !FilePreview.isPreviewable(fileName: path) else { return }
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
