import AppKit
import MacPulseCore
import SwiftUI

enum ProjectSidebarMode: String {
    case explorer, claude, codex, sourceControl, database, docker, boards

    /// The chat app this view lists.
    var chatApp: ChatApp? {
        switch self {
        case .claude: .claude
        case .codex: .codex
        default: nil
        }
    }
}

/// The explorer on the left of a project: view tabs with actions, then the file tree.
struct ProjectSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject
    let onRemoveProject: () -> Void
    @State private var chatReload = 0
    @State private var dockerReload = 0

    var body: some View {
        VStack(spacing: 0) {
            viewTabs
            viewHeader

            if model.sidebarMode == .boards {
                WorkBoardSidebar(model: model).id(project.id)
            } else if let app = model.chatApp {
                chatActions(app)
                // Each app keeps its own list, search and marks.
                ChatSidebar(model: model, project: project, app: app, reload: chatReload)
                    .id(app)
            } else if model.sidebarMode == .database {
                DatabaseSidebar(model: model, project: project)
            } else if model.sidebarMode == .docker {
                DockerSidebar(model: model, project: project, reload: dockerReload).id(project.id)
            } else if model.sidebarMode == .sourceControl, model.directoryErrors[project.path] == nil {
                SourceControlSidebar(model: model, project: project)
            } else if let error = model.directoryErrors[project.path] {
                ProjectsEmptyState(
                    icon: "exclamationmark.triangle",
                    title: project.isWorkspace ? "Không mở được workspace" : "Không mở được thư mục",
                    message: "\(error) Thư mục có thể đã bị di chuyển hoặc đổi tên.",
                    actionTitle: "Gỡ khỏi danh sách",
                    action: onRemoveProject
                )
            } else {
                tree
            }
        }
        .background(ExplorerKeyTarget(model: model))
        .alert(
            "Chuyển vào Thùng rác?",
            isPresented: Binding(
                get: { !model.trashTargets.isEmpty },
                set: { if !$0 { model.trashTargets = [] } }
            ),
            presenting: model.trashTargets
        ) { nodes in
            Button("Hủy", role: .cancel) {}
            Button("Chuyển vào Thùng rác", role: .destructive) { model.moveToTrash(nodes) }
        } message: { nodes in
            Text(trashMessage(nodes))
        }
    }

    private func trashMessage(_ nodes: [ProjectFileNode]) -> String {
        let unsaved = model.unsavedPaths(in: project.id).contains { path in
            nodes.contains { path == $0.path || path.hasPrefix($0.path + "/") }
        }
        let what: String
        if nodes.count == 1, let node = nodes.first {
            what = node.isDirectory
                ? "Thư mục “\(node.name)” và mọi thứ bên trong sẽ được chuyển vào Thùng rác."
                : "File “\(node.name)” sẽ được chuyển vào Thùng rác."
        } else {
            let names = nodes.prefix(5).map { "“\($0.name)”" }.joined(separator: ", ")
            what = "\(nodes.count) mục (\(names)\(nodes.count > 5 ? ", …" : "")) sẽ được chuyển vào Thùng rác"
                + (nodes.contains(where: \.isDirectory) ? ", cùng mọi thứ trong các thư mục." : ".")
        }
        return what + (unsaved ? " Thay đổi chưa lưu sẽ mất." : "")
    }

    /// The views on one row. What the selected view can do goes in the header
    /// below, so these never wrap or move when the view changes.
    private var viewTabs: some View {
        HStack(spacing: 4) {
            modes
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private var hasActions: Bool {
        switch model.sidebarMode {
        case .explorer, .sourceControl, .database, .docker: true
        case .claude, .codex, .boards: false
        }
    }

    @ViewBuilder
    private var modes: some View {
        viewTab("Explorer", icon: "folder", shortcut: "⇧⌘E", mode: .explorer)
        viewTab("Source Control", icon: "arrow.triangle.branch", shortcut: "⌃⇧G", mode: .sourceControl)
            .overlay(alignment: .topTrailing) { changeBadge }
        viewTab("Database", icon: "cylinder.split.1x2", mode: .database)
        viewTab("Docker", icon: "shippingbox", mode: .docker)
        viewTab("Công việc", icon: "checklist", mode: .boards)
        viewTab("Claude Code", icon: "sparkles", app: .claude, mode: .claude)
            .overlay { chatBadges(.claude) }
        viewTab("ChatGPT", icon: "bubble.left.and.bubble.right", app: .codex, mode: .codex)
            .overlay { chatBadges(.codex) }
    }

    /// On the app's icon: unread chats at the top, working ones at the bottom
    /// and, on the other side, those waiting for an answer.
    private func chatBadges(_ app: ChatApp) -> some View {
        let counts = model.chatCounts(app, in: project)
        return ZStack {
            if counts.unread > 0 {
                CountBadge(count: counts.unread, color: Theme.selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if counts.waiting > 0 {
                WaitingBadge(count: counts.waiting)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if counts.busy > 0 {
                BusyBadge(count: counts.busy)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .padding(-2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(counts.summary)
    }

    /// The name of the view and its actions. The chat views have their own
    /// header, and the boards need none.
    @ViewBuilder
    private var viewHeader: some View {
        switch model.sidebarMode {
        case .explorer:
            header("Explorer") {
                headerButton("File mới", icon: "doc.badge.plus", shortcut: "⌘N") { create(isFolder: false) }
                headerButton("Thư mục mới", icon: "folder.badge.plus", shortcut: "⇧⌘N") { create(isFolder: true) }
                headerButton("Làm mới", icon: "arrow.clockwise") { model.refresh() }
                headerButton("Thu gọn tất cả", icon: "square.on.square") { model.collapseAll() }
            }
        case .sourceControl:
            header("Source Control") {
                headerButton("Làm mới", icon: "arrow.clockwise") { model.refresh() }
            }
        case .database:
            header("Database") {
                headerButton("Kết nối mới", icon: "plus") { model.newDatabaseConnection(in: project) }
            }
        case .docker:
            header("Docker") {
                headerButton("Thêm file Compose", icon: "plus") { model.addComposeFiles(to: project) }
                headerButton("Làm mới", icon: "arrow.clockwise") { dockerReload += 1 }
            }
        case .claude, .codex, .boards:
            EmptyView()
        }
    }

    private func header(_ title: String, @ViewBuilder actions: () -> some View) -> some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            actions()
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.bottom, 4)
    }

    /// Which app's chats are listed, and what can be done with them.
    private func chatActions(_ app: ChatApp) -> some View {
        HStack(spacing: 4) {
            Text(app.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .fixedSize()
            Text(model.chatCounts(app, in: project).summary)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            headerButton(
                model.docksChat ? "Tách cửa sổ \(app.appName)" : "Gắn cửa sổ \(app.appName) vào bên phải",
                icon: model.docksChat ? "rectangle.on.rectangle" : "rectangle.righthalf.inset.filled"
            ) {
                model.docksChat.toggle()
                if model.docksChat { DispatchQueue.main.async { ClaudeDock.shared.show() } }
            }
            headerButton("Làm mới", icon: "arrow.clockwise") { chatReload += 1 }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    /// How many files have changed, as on VS Code's Source Control icon.
    @ViewBuilder
    private var changeBadge: some View {
        let count = model.git.changeCount
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                .foregroundStyle(Color.white)
                .padding(.horizontal, 3)
                .frame(minWidth: 13, minHeight: 13)
                .background(Theme.selection, in: Capsule())
                .offset(x: 3, y: -2)
                .allowsHitTesting(false)
                .accessibilityLabel("\(count) file thay đổi")
        }
    }

    private func viewTab(
        _ title: String, icon: String, shortcut: String? = nil, app: ChatApp? = nil, mode: ProjectSidebarMode
    ) -> some View {
        let isSelected = model.sidebarMode == mode
        return Button {
            model.sidebarMode = mode
        } label: {
            // A chat app is told apart by its own icon, where it is installed.
            Group {
                if let image = app.flatMap(Self.appIcon) {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: 20, height: 20)
                        .saturation(isSelected ? 1 : 0)
                        .opacity(isSelected ? 1 : 0.7)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 15))
                        .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                }
            }
                .frame(width: 28, height: 30)
                .background(
                    isSelected ? Theme.cardBackgroundStrong : .clear,
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tooltip(title, shortcut: shortcut)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static var appIcons: [ChatApp: NSImage] = [:]

    private static func appIcon(_ app: ChatApp) -> NSImage? {
        if let image = appIcons[app] { return image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        appIcons[app] = image
        return image
    }

    private func headerButton(
        _ title: String, icon: String, shortcut: String? = nil, action: @escaping () -> Void
    ) -> some View {
        IconButton(title: title, icon: icon, weight: .regular, side: 22, shortcut: shortcut, action: action)
    }

    private func create(isFolder: Bool, in directory: String? = nil) {
        model.beginCreate(isFolder: isFolder, in: directory)
    }

    private var tree: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let rows = model.treeRows
                    let selected = Set(model.selectedPaths)
                    ForEach(rows) { row in
                        treeRow(row, selected: selected)
                        if row.isExpanded {
                            notice(row.node.path, depth: row.depth + 1)
                        }
                    }
                    if !project.isWorkspace { notice(project.path, depth: 0) }
                    if rows.isEmpty, model.listings[project.path] != nil {
                        Text("Thư mục trống. Chuột phải để tạo file hoặc thư mục.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(12)
                    }
                }
                .padding(.bottom, 24)
                .background(ScrollMemory(key: "tree/\(project.id)", model: model))
                // Fill the column, so a right click below the rows still lands here.
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture { model.focusExplorer() }
                // Below the rows of a workspace there is no one folder to act on.
                .dropDestination(for: URL.self) { urls, _ in
                    guard !project.isWorkspace else { return false }
                    model.drop(urls, into: project.path)
                    return true
                }
                .contextMenu {
                    if !project.isWorkspace {
                        Button("Mở terminal tại đây") { model.newTerminal(in: project, directory: project.path) }
                        Divider()
                        Button("File mới") { create(isFolder: false, in: project.path) }
                        Button("Thư mục mới") { create(isFolder: true, in: project.path) }
                        Divider()
                    }
                    addFolderButton
                }
            }
            .onChange(of: model.selection) { _, path in
                if let row = model.treeRows.first(where: { $0.node.path == path }) { scroller.scrollTo(row.id) }
            }
            }
        }
    }

    @ViewBuilder
    private func treeRow(_ row: ProjectTreeRow, selected: Set<String>) -> some View {
        if let edit = model.edit, row.isDraft || edit.kind == .rename(row.node.path) {
            ProjectTreeNameField(model: model, row: row)
                .id(edit.id)
        } else {
            ProjectTreeRowView(
                row: row,
                isSelected: selected.contains(row.node.path),
                isFocused: model.focus == .explorer,
                gitState: model.gitState(of: row.node.path, root: row.root)
            ) {
                model.focusExplorer()
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    return model.extendSelection(to: row.node.path)
                }
                // The second click of a double click keeps the tab.
                model.activate(row.node, pinned: (NSApp.currentEvent?.clickCount ?? 1) > 1)
            } onDrop: { urls in
                model.drop(urls, into: row.node.isDirectory
                    ? row.node.path
                    : URL(fileURLWithPath: row.node.path).deletingLastPathComponent().path)
            }
            .contextMenu {
                if selected.count > 1, selected.contains(row.node.path) {
                    selectionMenu
                } else {
                    menu(for: row)
                }
            }
        }
    }

    /// What can be done with several rows at once.
    @ViewBuilder
    private var selectionMenu: some View {
        Button("Cắt") { model.copySelection(cut: true) }
        Button("Sao chép") { model.copySelection(cut: false) }
        Button("Sao chép đường dẫn") {
            copy(model.selectedPaths.joined(separator: "\n"))
        }
        Divider()
        Button("Chuyển vào Thùng rác", role: .destructive) { model.requestTrashSelection() }
    }

    private var addFolderButton: some View {
        Button("Thêm thư mục vào workspace…") { model.addFoldersToWorkspace(of: project) }
    }

    @ViewBuilder
    private func menu(for row: ProjectTreeRow) -> some View {
        let node = row.node
        let parent = node.isDirectory
            ? node.path
            : URL(fileURLWithPath: node.path).deletingLastPathComponent().path

        if node.isDirectory {
            Button("Mở terminal tại đây") { model.newTerminal(in: project, directory: node.path) }
            Divider()
        } else {
            Button("Mở") { model.activate(node, pinned: true) }
        }
        Button("File mới") { create(isFolder: false, in: parent) }
        Button("Thư mục mới") { create(isFolder: true, in: parent) }
        Divider()
        addFolderButton
        if row.isRoot {
            // A workspace keeps at least one folder.
            Button("Gỡ thư mục khỏi workspace") { model.removeFromWorkspace(node.path, of: project) }
                .disabled(model.folders(of: project).count < 2)
        }
        Divider()
        if !row.isRoot {
            Button("Đổi tên") { model.beginRename(node) }
            Button("Nhân bản") { model.duplicate(node) }
            Divider()
        }
        Button("Sao chép đường dẫn") { copy(node.path) }
        Button("Sao chép đường dẫn tương đối") {
            copy(model.displayPath(node.path, in: project))
        }
        Button("Hiện trong Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
        }
        if !row.isRoot {
            Divider()
            Button("Chuyển vào Thùng rác", role: .destructive) { model.trashTargets = [node] }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Explains a folder whose contents are missing from the tree.
    @ViewBuilder
    private func notice(_ path: String, depth: Int) -> some View {
        let text = model.directoryErrors[path]
            ?? (model.listings[path]?.isTruncated == true
                ? "Chỉ hiển thị \(ProjectFiles.maxEntries) mục đầu tiên."
                : nil)
        if let text {
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.leading, CGFloat(depth) * 10 + 24)
                .padding(.vertical, 3)
        }
    }
}

private struct Chevron: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Theme.secondaryText)
            .frame(width: 16)
    }
}

/// Folders show a chevron, files the icon of their type, in the same column.
private struct RowIcon: View {
    let row: ProjectTreeRow
    let name: String

    var body: some View {
        if row.node.isDirectory {
            Chevron(isExpanded: row.isExpanded)
        } else {
            FileIcon(name: name)
        }
    }
}

private struct ProjectTreeRowView: View {
    let row: ProjectTreeRow
    let isSelected: Bool
    let isFocused: Bool
    let gitState: GitFileState?
    let action: () -> Void
    let onDrop: ([URL]) -> Void
    @State private var isHovered = false
    @State private var isDropTarget = false

    private var gitColor: Color? {
        switch gitState {
        case .new: Theme.green
        case .modified: Theme.yellow
        case .ignored, nil: nil
        }
    }

    private var gitHint: String {
        switch gitState {
        case .new: "File mới, chưa commit"
        case .modified: "Đã sửa"
        case .ignored: "Git không theo dõi"
        case nil: ""
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            RowIcon(row: row, name: row.node.name)
            Text(row.node.name)
                .font(.system(size: 12.5, weight: row.isRoot ? .semibold : .regular))
                .foregroundStyle(gitColor ?? .white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if let gitColor {
                Circle()
                    .fill(gitColor.opacity(0.6))
                    .frame(width: 6, height: 6)
            }
        }
        .opacity(gitState == .ignored ? 0.45 : 1)
        .padding(.leading, CGFloat(row.depth) * 10 + 8)
        .padding(.trailing, 8)
        .frame(height: 22)
        .background(isDropTarget ? Theme.selection.opacity(0.35) : isSelected ? (isFocused ? Theme.selection.opacity(0.55) : Color.white.opacity(0.12)) : isHovered ? Theme.cardBackgroundStrong : .clear)
        .contentShape(Rectangle())
        // Not a Button: that would swallow the drag.
        .onTapGesture(perform: action)
        .draggable(URL(fileURLWithPath: row.node.path))
        .dropDestination(for: URL.self) { urls, _ in
            onDrop(urls)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .onHover { isHovered = $0 }
        .help(row.node.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
        .accessibilityHint(gitHint)
    }
}

/// The inline field for naming a new or renamed item. Return saves, Escape cancels.
private struct ProjectTreeNameField: View {
    let model: ProjectsViewModel
    let row: ProjectTreeRow
    @State private var name: String
    @FocusState private var isFocused: Bool

    init(model: ProjectsViewModel, row: ProjectTreeRow) {
        self.model = model
        self.row = row
        _name = State(initialValue: row.node.name)
    }

    var body: some View {
        HStack(spacing: 5) {
            RowIcon(row: row, name: name)
            TextField("", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 4)
                .frame(height: 20)
                .background(Theme.cardBackground)
                .overlay(Rectangle().stroke(Theme.selection, lineWidth: 1))
                .focused($isFocused)
                .onSubmit { if model.commitEdit(name) { refocus() } }
                .onExitCommand {
                    model.cancelEdit()
                    refocus()
                }
                .accessibilityLabel(row.isDraft ? "Tên mục mới" : "Tên mới")
        }
        .padding(.leading, CGFloat(row.depth) * 10 + 8)
        .padding(.trailing, 8)
        .frame(height: 22)
        .onAppear { DispatchQueue.main.async { isFocused = true } }
        .onChange(of: isFocused) { wasFocused, focused in
            // Clicking elsewhere keeps a usable name and drops anything else.
            if wasFocused, !focused, !model.commitEdit(name) {
                model.cancelEdit()
            }
        }
    }

    /// Keys go back to the tree once the field is gone.
    private func refocus() {
        DispatchQueue.main.async { model.focusExplorer() }
    }
}
