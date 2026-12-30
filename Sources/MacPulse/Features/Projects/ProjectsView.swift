import AppKit
import MacPulseCore
import SwiftUI
import UniformTypeIdentifiers

struct ProjectsView: View {
    let model: ProjectsViewModel
    @State private var removeTarget: DevProject?
    @State private var forgetTarget: DevProject?
    @State private var isShowingProjects = false
    /// Where each tab is across the window, to place a dragged one.
    @State private var tabCenters: [UUID: CGFloat] = [:]
    @AppStorage("projects.sidebarWidth") private var sidebarWidth = 250.0
    @AppStorage("projects.boardTerminalHeight") private var boardTerminalHeight = 176.0
    @AppStorage("projects.terminalHeight") private var terminalHeight = 240.0

    var body: some View {
        VStack(spacing: 0) {
            // The tabs share the title bar's line with the window buttons.
            tabBar

            if let message = model.errorMessage {
                errorBanner(message)
            }

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)

            if let project = model.selectedProject {
                GeometryReader { proxy in
                    // Always leave room for the file and terminal.
                    let maximum = max(220, proxy.size.width - 360)

                    HStack(spacing: 0) {
                        if model.isSidebarVisible {
                            ProjectSidebar(model: model, project: project) { removeTarget = project }
                                .frame(width: max(220, min(sidebarWidth, maximum)))
                            ResizeHandle(kind: .width, size: $sidebarWidth, range: 220...maximum)
                        }
                        editorColumn(project)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                ProjectsEmptyState(
                    icon: "folder.badge.plus",
                    title: "Chưa có dự án",
                    message: "Thêm thư mục dự án hoặc file .code-workspace của VS Code để bắt đầu.",
                    actionTitle: "Thêm dự án",
                    action: chooseFolder
                )
            }
        }
        .task { model.boardSync.start(model) }
        .task(id: model.sidebarMode == .boards ? model.selectedProject?.id : nil) {
            if model.sidebarMode == .boards { await model.loadBoards(model.selectedProject?.id) }
        }
        .background(Theme.windowBackground)
        .overlay {
            if let quickOpen = model.quickOpen {
                QuickOpenPanel(model: model, quickOpen: quickOpen)
            }
        }
        .background(ProjectShortcutMonitor(model: model))
        .onChange(of: model.quickOpen != nil) { _, isOpen in
            ClaudeDock.shared.isCovered = isOpen
        }
        // Each project keeps its own chat open.
        .onChange(of: model.chatApp.map { "\($0.rawValue) \(model.selectedProject?.id.uuidString ?? "")" }) { _, shown in
            // The dock takes the window of the app being listed.
            if let app = model.chatApp { ClaudeDock.shared.use(app) }
            if shown != nil, let project = model.selectedProject { model.resumeActiveChat(of: project) }
        }
        // The list does not survive leaving the screen.
        .onDisappear {
            model.isOnScreen = false
            model.closeQuickOpen(restoringFocus: false)
        }
        .onAppear { model.isOnScreen = true }
        .sheet(isPresented: Binding(
            get: { model.isShowingShortcuts },
            set: { model.isShowingShortcuts = $0 }
        )) {
            ShortcutsSheet { model.isShowingShortcuts = false }
        }
        .task {
            model.refresh()
            applyDebugHooks()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            model.refresh()
        }
        .alert(
            "Gỡ dự án khỏi danh sách?",
            isPresented: Binding(
                get: { removeTarget != nil },
                set: { if !$0 { removeTarget = nil } }
            ),
            presenting: removeTarget
        ) { project in
            Button("Hủy", role: .cancel) {}
            Button("Gỡ", role: .destructive) { model.remove(project.id) }
        } message: { project in
            Text("“\(project.name)” bị đóng tab và các terminal của dự án sẽ đóng. Thư mục trên máy vẫn còn nguyên; bạn có thể mở lại dự án từ nút “+”." + runningWarning(project) + unsavedWarning(project))
        }
        .alert(
            "Xóa dự án khỏi lịch sử?",
            isPresented: Binding(
                get: { forgetTarget != nil },
                set: { if !$0 { forgetTarget = nil } }
            ),
            presenting: forgetTarget
        ) { project in
            Button("Hủy", role: .cancel) {}
            Button("Xóa", role: .destructive) { model.forget(project.id) }
        } message: { project in
            Text("MacPulse sẽ quên “\(project.name)” cùng các kết nối database đã lưu; bảng công việc và script SQL của dự án sẽ vào Thùng rác. Thư mục trên máy vẫn còn nguyên.")
        }
    }

    private func runningWarning(_ project: DevProject) -> String {
        let count = model.runningCommandCount(in: project.id)
        return count > 0 ? " \(count) terminal đang chạy lệnh, các lệnh này sẽ bị dừng." : ""
    }

    private func unsavedWarning(_ project: DevProject) -> String {
        let count = model.unsavedPaths(in: project.id).count
        return count > 0 ? " \(count) file chưa lưu, thay đổi sẽ mất." : ""
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 8) {
            // Scroll only when the tabs do not fit, so "+" stays beside the last tab.
            ViewThatFits(in: .horizontal) {
                tabs
                scrollingTabs
            }

            // A popover, not a menu, for the reason given in `RunMenu`.
            IconButton(title: "Mở dự án", icon: "plus", isActive: isShowingProjects) {
                isShowingProjects.toggle()
            }
            .popover(isPresented: $isShowingProjects, arrowEdge: .trailing) {
                ProjectMenu(
                    projects: model.knownProjects,
                    openIDs: Set(model.projects.map(\.id)),
                    selectedID: model.list.selectedID,
                    onOpen: { project in
                        isShowingProjects = false
                        if model.isOpen(project.id) {
                            model.select(project.id)
                        } else {
                            model.add(project.url)
                        }
                    },
                    onForget: { project in
                        isShowingProjects = false
                        forgetTarget = project
                    },
                    onChooseFolder: {
                        isShowingProjects = false
                        // Let the popover close before the modal panel takes over.
                        Task { chooseFolder() }
                    }
                )
            }

            Spacer(minLength: 0)

            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("v\(version)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
                    .help("Phiên bản MacPulse đang chạy")
            }

            IconButton(title: "Phím tắt", icon: "questionmark") {
                model.isShowingShortcuts = true
            }
        }
        .padding(.horizontal, 8)
        // Centred on the window buttons, 14 points from the top.
        .frame(height: 28)
        .padding(.bottom, 4)
    }

    private var scrollingTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) { tabs }
                // A project picked from the "+" list may have its tab out of sight.
                .onChange(of: model.list.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                .onAppear {
                    if let id = model.list.selectedID { proxy.scrollTo(id) }
                }
        }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(model.projects) { project in
                ProjectTab(
                    project: project,
                    isSelected: project.id == model.list.selectedID,
                    runningCount: model.runningTerminalCount(in: project.id),
                    chats: model.chatCounts(in: project),
                    onSelect: { model.select(project.id) },
                    onDrag: { drag(project.id, to: $0) },
                    onRemove: { removeTarget = project }
                )
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: {
                    tabCenters[project.id] = $0
                }
            }
        }
    }

    /// The dragged tab goes after every other tab whose middle the pointer has passed.
    private func drag(_ id: UUID, to x: CGFloat) {
        let index = model.projects.filter { $0.id != id && (tabCenters[$0.id] ?? 0) < x }.count
        withAnimation(.easeOut(duration: 0.15)) {
            model.reorder(id, to: index)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
            Text(message).lineLimit(3)
            Spacer(minLength: 8)
            IconButton(title: "Đóng", icon: "xmark") {
                model.errorMessage = nil
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.yellow)
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
    }

    // MARK: - File viewer and terminal

    private func editorColumn(_ project: DevProject) -> some View {
        let isVisible = model.terminals(for: project.id).isVisible
        // The Claude window takes the file's place; the terminal stays below.
        let dockedApp = model.docksChat && model.isSidebarVisible
            ? model.chatApp.flatMap { project.chatProject(for: $0) == nil ? nil : $0 } : nil
        let isDocked = dockedApp != nil

        return GeometryReader { proxy in
            // Always leave some of the file visible above the panel. The Claude
            // window cannot be made lower than 400 points.
            let inBoards = model.sidebarMode == .boards
            let height = inBoards ? $boardTerminalHeight : $terminalHeight
            let maximum = max(100, proxy.size.height - (inBoards || isDocked ? 400 : 120))

            VStack(spacing: 0) {
                Group {
                    if model.sidebarMode == .boards, TaskWorktree.isTaskWorktree(project.path) {
                        ProjectsEmptyState(
                            icon: "arrow.triangle.branch",
                            title: "Đây là worktree của một công việc",
                            message: "Bảng công việc nằm ở tab dự án gốc."
                        )
                    } else if model.sidebarMode == .boards, let path = model.planDocumentPath {
                        planViewer(path, in: project)
                    } else if model.sidebarMode == .boards {
                        if let board = model.workBoards?.selected {
                            WorkBoardView(model: model, board: board)
                        } else if model.workBoards != nil {
                            ProjectsEmptyState(
                                icon: "checklist",
                                title: "Chưa có bảng",
                                message: "Tạo bảng để bắt đầu.",
                                actionTitle: "Tạo bảng"
                            ) { model.updateBoards { $0.add("Công việc") } }
                        }
                    } else if isDocked {
                        ClaudeDockPanel(app: dockedApp ?? .claude) { model.docksChat = false }
                    } else if let selection = model.git.selection {
                        GitDiffView(model: model, selection: selection)
                    } else {
                        viewer(project)
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let table = model.scriptTable {
                    if model.isScriptPanelVisible {
                        ResizeHandle(kind: .height, size: height, range: 100...maximum)
                        ScriptPanel(model: model, project: project, table: table)
                            .frame(height: min(height.wrappedValue, maximum))
                    } else {
                        hiddenScriptBar
                    }
                } else if isVisible {
                    ResizeHandle(kind: .height, size: height, range: 100...maximum)
                    TerminalPanel(model: model, project: project)
                        .frame(height: min(height.wrappedValue, maximum))
                } else {
                    hiddenTerminalBar(project)
                }
            }
        }
        .task(id: project.id) { model.prepareTerminal(for: project) }
    }

    private var hiddenScriptBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
            HStack {
                DetailActionButton(title: "Script SQL", icon: "scroll", shortcut: "⌘J") {
                    model.isScriptPanelVisible = true
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
    }

    private func hiddenTerminalBar(_ project: DevProject) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
            HStack {
                DetailActionButton(title: "Terminal", icon: "terminal", shortcut: "⌘J") {
                    model.toggleTerminal(for: project)
                }
                RunButtons(model: model, project: project)
                    .fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal, showsIndicators: false) {
                    TerminalChips(model: model, project: project)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func viewer(_ project: DevProject) -> some View {
        if let path = model.selectedFile {
            VStack(alignment: .leading, spacing: 0) {
                EditorTabBar(model: model, project: project)

                Rectangle()
                    .fill(Theme.divider)
                    .frame(height: 1)

                if let table = TableRef(path: path) {
                    DatabaseTableView(
                        model: model.databases, ref: table,
                        onEdit: { model.pinTab(path) },
                        onRunStatement: { model.runSQL($0, on: table) }
                    )
                    .id(path)
                } else {
                    EditorPathBar(model: model, project: project, path: path)
                        .id(path)

                    fileContent(path)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ProjectsEmptyState(
                icon: "doc.text",
                title: "Chưa chọn file",
                message: "Chọn một file ở cây thư mục để xem nội dung."
            )
        }
    }

    /// A plan document in place of the board. It is an editor tab underneath,
    /// so saving, drafts and outside changes work as for any file.
    private func planViewer(_ path: String, in project: DevProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.planDocuments.first?.url.path == path {
                PlanFeatureList(model: model).id(project.id)
            } else {
                EditorPathBar(model: model, project: project, path: path)
                fileContent(path)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .id(path)
        .task(id: path) {
            if model.selectedFile != path { model.openFile(path) }
        }
    }

    @ViewBuilder
    private func fileContent(_ path: String) -> some View {
        if FilePreview.isPreviewable(fileName: path) {
            let url = URL(fileURLWithPath: path)
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
            if let attributes {
                FilePreviewView(url: url, modified: attributes[.modificationDate] as? Date)
                    .id(path)
                    .padding(8)
            } else {
                ProjectsEmptyState(icon: "questionmark.folder", title: "Không còn file này", message: path)
            }
        } else {
            textContent(path)
        }
    }

    @ViewBuilder
    private func textContent(_ path: String) -> some View {
        let document = model.documents[path]
        switch document?.disk {
        case .text(let saved) where SyntaxLanguage.isMarkdown(path)
            && !model.showsMarkdownSource(path)
            // Larger files would be slow to restyle on each key.
            && saved.utf16.count <= 200_000:
            MarkdownEditorView(text: document?.edited ?? saved, memory: editorMemory(path)) {
                model.edit(path, text: $0)
            }
                .id(path)
        case .text(let saved):
            let isEditable = saved.utf8.count <= ProjectFiles.maxEditableBytes
            VStack(spacing: 0) {
                if !isEditable {
                    Text("File lớn hơn \(Self.fileSize(ProjectFiles.maxEditableBytes)): chỉ xem, không sửa được.")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.vertical, 4)
                }
                CodeTextView(
                    text: document?.edited ?? saved,
                    language: SyntaxLanguage.of(fileName: URL(fileURLWithPath: path).lastPathComponent),
                    isEditable: isEditable,
                    memory: editorMemory(path)
                ) { model.edit(path, text: $0) }
            }
            .id(path)
        case .binary:
            ProjectsEmptyState(
                icon: "doc",
                title: "Không xem được dạng văn bản",
                message: "File này là file nhị phân hoặc không dùng mã UTF-8."
            )
        case .tooLarge(let bytes):
            ProjectsEmptyState(
                icon: "doc",
                title: "File quá lớn",
                message: "File \(Self.fileSize(bytes)) vượt giới hạn xem \(Self.fileSize(ProjectFiles.maxTextBytes))."
            )
        case .unreadable(let reason):
            ProjectsEmptyState(
                icon: "exclamationmark.triangle",
                title: "Không đọc được file",
                message: reason
            )
        case nil:
            ProgressView()
                .controlSize(.small)
        }
    }

    private func editorMemory(_ path: String) -> EditorMemory {
        EditorMemory(load: { model.editorPositions[path] }, save: { model.editorPositions[path] = $0 })
    }

    private static func fileSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: - Actions

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        // Files are limited to VS Code workspaces; folders stay selectable.
        panel.canChooseFiles = true
        panel.allowedContentTypes = UTType(filenameExtension: VSCodeWorkspace.fileExtension).map { [$0] } ?? []
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Chọn thư mục dự án hoặc file .code-workspace"
        panel.prompt = "Mở dự án"
        if panel.runModal() == .OK, let url = panel.url {
            model.add(url)
        }
    }

    private func applyDebugHooks() {
        #if DEBUG
        if let view = ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_SIDEBAR"] {
            model.sidebarMode = view == "git" ? .sourceControl
                : view == "claude" ? .claude : view == "codex" ? .codex : ProjectSidebarMode(rawValue: view) ?? .explorer
        }
        if ProcessInfo.processInfo.environment["MACPULSE_DATABASE_SHEET"] != nil {
            model.selectedProject.map(model.newDatabaseConnection)
        }
        // "schema.table" of the first connection, shown as a tab.
        if let name = ProcessInfo.processInfo.environment["MACPULSE_DATABASE_OPEN"],
           let project = model.selectedProject,
           let connection = model.databases.connections(of: project.id).first {
            let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let ref = TableRef(
                    connectionID: connection.id, database: connection.database,
                    schema: parts[0], table: parts[1]
                )
                let state = model.databases.tableState(ref)
                state.filter = ProcessInfo.processInfo.environment["MACPULSE_DATABASE_WHERE"] ?? ""
                state.section = ProcessInfo.processInfo.environment["MACPULSE_DATABASE_SECTION"]
                    .flatMap(DatabaseTableState.Section.init) ?? .data
                model.openTable(ref, pinned: true)
                // Only for test runs, which have a list of their own.
                if let script = ProcessInfo.processInfo.environment["MACPULSE_DATABASE_SCRIPT"],
                   ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_FILE"] != nil {
                    model.scripts.prepare(project.id)
                    if let file = model.scripts.activeFile(of: project.id) {
                        model.scripts.edit(file, in: project.id, text: script)
                        model.runScript(in: project, on: ref)
                    }
                }
            }
        }
        if let path = ProcessInfo.processInfo.environment["MACPULSE_GIT_DIFF"] {
            // After the repository has been read.
            Task {
                try? await Task.sleep(for: .seconds(2))
                guard let repository = model.git.repositories.first,
                      let change = (repository.state.staged + repository.state.unstaged)
                          .first(where: { $0.path == path })
                else { return }
                model.git.showDiff(change, in: repository.root)
            }
        }
        if ProcessInfo.processInfo.environment["MACPULSE_CLAUDE_DOCK"] != nil {
            model.docksChat = true
        }
        if let path = ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_SELECT"] {
            model.reveal(relativePath: path)
        }
        if let query = ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_QUICK_OPEN"] {
            model.toggleQuickOpen(in: nil)
            model.quickOpen?.query = query
        }
        if ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_RUN_ALL"] != nil,
           let project = model.selectedProject {
            // After the shell of the first terminal is up.
            Task {
                try? await Task.sleep(for: .seconds(2))
                model.foldersWithTasks(in: project).forEach { model.runAllTasks(of: $0, in: project) }
            }
        }
        if let task = ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_BUTTON"],
           let project = model.selectedProject {
            Task {
                try? await Task.sleep(for: .seconds(2))
                for folder in model.folders(of: project) {
                    let buttons = model.runConfigurations[folder.path]?.buttons ?? []
                    for button in buttons where button.task == task {
                        model.press(button, of: folder, in: project)
                    }
                }
            }
        }
        #endif
    }
}
