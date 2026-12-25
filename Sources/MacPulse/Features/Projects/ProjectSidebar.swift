import AppKit
import MacPulseCore
import SwiftUI

enum ProjectSidebarMode: String {
    case explorer, claude, sourceControl, database, boards
}

/// The explorer on the left of a project: view tabs with actions, then the file tree.
struct ProjectSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject
    let onRemoveProject: () -> Void
    @State private var claudeReload = 0

    var body: some View {
        VStack(spacing: 0) {
            viewTabs

            if model.sidebarMode == .boards {
                WorkBoardSidebar(model: model).id(project.id)
            } else if model.showsClaude {
                ClaudeSidebar(model: model, project: project, reload: claudeReload)
            } else if model.sidebarMode == .database {
                DatabaseSidebar(model: model, project: project)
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
                get: { model.trashTarget != nil },
                set: { if !$0 { model.trashTarget = nil } }
            ),
            presenting: model.trashTarget
        ) { node in
            Button("Hủy", role: .cancel) {}
            Button("Chuyển vào Thùng rác", role: .destructive) { model.moveToTrash(node) }
        } message: { node in
            let unsaved = model.unsavedPaths(in: project.id)
                .contains { $0 == node.path || $0.hasPrefix(node.path + "/") }
            Text((node.isDirectory
                ? "Thư mục “\(node.name)” và mọi thứ bên trong sẽ được chuyển vào Thùng rác."
                : "File “\(node.name)” sẽ được chuyển vào Thùng rác.")
                + (unsaved ? " Thay đổi chưa lưu sẽ mất." : ""))
        }
    }

    private var viewTabs: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                modes
                Spacer(minLength: 0)
                actions
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) { modes }
                HStack(spacing: 2) { actions }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var modes: some View {
        viewTab("Explorer", icon: "folder", shortcut: "⇧⌘E", mode: .explorer)
        viewTab("Source Control", icon: "arrow.triangle.branch", shortcut: "⌃⇧G", mode: .sourceControl)
            .overlay(alignment: .topTrailing) { changeBadge }
        viewTab("Database", icon: "cylinder.split.1x2", mode: .database)
        viewTab("Công việc", icon: "checklist", mode: .boards)
        viewTab("Chat AI", icon: "sparkles", mode: .claude)
    }

    @ViewBuilder
    private var actions: some View {
        if model.showsClaude {
            headerButton(
                model.docksClaude ? "Tách cửa sổ Claude" : "Gắn cửa sổ Claude vào bên phải",
                icon: model.docksClaude ? "rectangle.on.rectangle" : "rectangle.righthalf.inset.filled"
            ) {
                model.docksClaude.toggle()
                if model.docksClaude { DispatchQueue.main.async { ClaudeDock.shared.show() } }
            }
            headerButton("Chat mới", icon: "plus.bubble") { model.newClaudeChat(in: project) }
                .disabled(project.claudeProject == nil)
            headerButton("Làm mới", icon: "arrow.clockwise") { claudeReload += 1 }
        } else if model.sidebarMode == .database {
            headerButton("Kết nối mới", icon: "plus") {
                model.newDatabaseConnection(in: project)
            }
        } else if model.sidebarMode == .sourceControl {
            headerButton("Làm mới", icon: "arrow.clockwise") { model.refresh() }
        } else if model.sidebarMode == .explorer {
            headerButton("File mới", icon: "doc.badge.plus", shortcut: "⌘N") { create(isFolder: false) }
            headerButton("Thư mục mới", icon: "folder.badge.plus", shortcut: "⇧⌘N") { create(isFolder: true) }
            headerButton("Làm mới", icon: "arrow.clockwise") { model.refresh() }
            headerButton("Thu gọn tất cả", icon: "square.on.square") { model.collapseAll() }
        }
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
        _ title: String, icon: String, shortcut: String? = nil, mode: ProjectSidebarMode
    ) -> some View {
        let isSelected = model.sidebarMode == mode
        return Button {
            model.sidebarMode = mode
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                .frame(width: 26, height: 28)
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
                    ForEach(rows) { row in
                        treeRow(row)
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
    private func treeRow(_ row: ProjectTreeRow) -> some View {
        if let edit = model.edit, row.isDraft || edit.kind == .rename(row.node.path) {
            ProjectTreeNameField(model: model, row: row)
                .id(edit.id)
        } else {
            ProjectTreeRowView(
                row: row,
                isSelected: model.selection == row.node.path,
                isFocused: model.focus == .explorer,
                gitState: model.gitState(of: row.node.path, root: row.root)
            ) {
                model.focusExplorer()
                // The second click of a double click keeps the tab.
                model.activate(row.node, pinned: (NSApp.currentEvent?.clickCount ?? 1) > 1)
            } onDrop: { urls in
                model.drop(urls, into: row.node.isDirectory
                    ? row.node.path
                    : URL(fileURLWithPath: row.node.path).deletingLastPathComponent().path)
            }
            .contextMenu { menu(for: row) }
        }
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
            Button("Chuyển vào Thùng rác", role: .destructive) { model.trashTarget = node }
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
