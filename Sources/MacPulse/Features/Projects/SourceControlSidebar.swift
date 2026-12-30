import AppKit
import MacPulseCore
import SwiftUI

/// The left column's Source Control view: commit box, changed files and history,
/// one section per repository.
struct SourceControlSidebar: View {
    let model: ProjectsViewModel
    let project: DevProject
    @FocusState private var editingRoot: String?
    /// How many rows of each changes list have been scrolled to.
    @State private var limits: [String: Int] = [:]
    @State private var targets: [WorkCard] = []
    /// Listed only while picked.
    @State private var offered: [UUID] = []
    /// The repository whose task list is open.
    @State private var choosingTasks: String?
    private static let pageSize = 100

    private var git: SourceControlModel { model.git }

    var body: some View {
        list.task(id: project.id) {
            // Boards change from outside: the task window, an AI, git.
            while !Task.isCancelled {
                if let found = await model.commitTargets(of: project.id) {
                    targets = found.all
                    offered = found.offered.map(\.id)
                    // A task removed since is not committed for.
                    let ids = Set(targets.map(\.id))
                    for root in git.repositories.map(\.root) {
                        guard let picked = git.tasks[root] else { continue }
                        let kept = picked.filter(ids.contains)
                        if kept != picked { git.tasks[root] = kept.isEmpty ? nil : kept }
                    }
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    @ViewBuilder private var list: some View {
        if !git.repositories.isEmpty {
            ScrollView {
                // The header of the repository being scrolled through stays on top.
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(git.repositories, id: \.root) { section(for: $0) }
                }
                .padding(.bottom, 24)
                .background(ScrollMemory(key: "git/\(project.id)", model: model))
            }
        } else if !git.isLoaded {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if let folder = git.folders.first { status(folder) }
                ProjectsEmptyState(
                    icon: "arrow.triangle.branch",
                    title: "Chưa có Git",
                    message: "Dự án này chưa nằm trong repository nào.",
                    actionTitle: git.folders.isEmpty ? nil : "Khởi tạo repository",
                    action: { git.folders.first.map(git.initialize) }
                )
            }
        }
    }

    // MARK: - Repositories

    private var isMultiple: Bool { git.repositories.count > 1 }

    private func section(for repository: GitSnapshot) -> some View {
        let root = repository.root
        let isOpen = !isMultiple || !git.collapsed.contains(root)

        // No stack around the rows: they stay direct children of the lazy one, so only those
        // on screen are built.
        return Section {
            status(root)
            if isOpen {
                commitArea(repository)
                changes(repository)
                history(repository)
                if isMultiple { Color.clear.frame(height: 8) }
            }
        } header: {
            header(repository, isOpen: isOpen)
        }
    }

    private func name(of repository: GitSnapshot) -> String {
        URL(fileURLWithPath: repository.root).lastPathComponent
    }

    private func header(_ repository: GitSnapshot, isOpen: Bool) -> some View {
        // A narrow column keeps the names whole and leaves the buttons to the menu.
        ViewThatFits(in: .horizontal) {
            headerRow(repository, isOpen: isOpen, showsRemoteButtons: true)
            headerRow(repository, isOpen: isOpen, showsRemoteButtons: false)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        // Rows scroll under a pinned header.
        .background(Theme.windowBackground)
        .overlay(alignment: .top) {
            if isMultiple { Rectangle().fill(Theme.divider).frame(height: 1) }
        }
    }

    private func headerRow(
        _ repository: GitSnapshot, isOpen: Bool, showsRemoteButtons: Bool
    ) -> some View {
        let root = repository.root
        let isBusy = git.isBusy(root)

        return HStack(spacing: 2) {
            if isMultiple {
                Button {
                    if isOpen { git.collapsed.insert(root) } else { git.collapsed.remove(root) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 10)
                        Text(name(of: repository))
                            .font(.system(size: 12, weight: .bold))
                            .lineLimit(1)
                        if !isOpen, repository.state.changeCount > 0 {
                            count(repository.state.changeCount)
                        }
                    }
                    .frame(height: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tooltip(root)
                .accessibilityLabel("\(isOpen ? "Thu gọn" : "Mở") \(name(of: repository))")
                .padding(.trailing, 4)
            }
            branchMenu(repository)
            Spacer(minLength: 2)
            if showsRemoteButtons {
                IconButton(title: "Fetch", icon: "arrow.clockwise", weight: .regular, side: 22) {
                    git.fetch(root)
                }
                .disabled(isBusy)
                IconButton(
                    title: repository.state.behind > 0 ? "Pull \(repository.state.behind) commit" : "Pull",
                    icon: "arrow.down", weight: .regular, side: 22
                ) { git.pull(root) }
                    .disabled(isBusy || repository.state.upstream == nil)
                IconButton(
                    title: repository.state.ahead > 0 ? "Push \(repository.state.ahead) commit" : "Push",
                    icon: "arrow.up", weight: .regular, side: 22
                ) { git.push(repository) }
                    .disabled(isBusy || repository.state.head == nil)
            }
            moreMenu(repository)
                .disabled(isBusy)
        }
    }

    private func branchMenu(_ repository: GitSnapshot) -> some View {
        let state = repository.state
        let current = state.branch ?? state.head.map { String($0.prefix(8)) } ?? "?"

        return Menu {
            Button("Tạo nhánh mới…") { git.createBranch(in: repository) }
                .disabled(state.head == nil)
            Section("Nhánh trên máy") {
                ForEach(repository.localBranches, id: \.self) { branch in
                    Toggle(branch, isOn: Binding(
                        get: { branch == state.branch },
                        set: { _ in if branch != state.branch { git.switchBranch(branch, in: repository.root) } }
                    ))
                }
            }
            if !repository.remoteBranches.isEmpty {
                Menu("Nhánh trên remote") {
                    ForEach(repository.remoteBranches, id: \.self) { branch in
                        Button(branch) { git.checkoutRemoteBranch(branch, in: repository) }
                    }
                }
            }
            let others = (repository.localBranches + repository.remoteBranches).filter { $0 != state.branch }
            if !others.isEmpty {
                Menu("Merge vào \(current)") {
                    ForEach(others, id: \.self) { branch in
                        Button(branch) { git.merge(branch, into: repository) }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch")
                // One text: a menu label shows no more than that.
                Text(current
                    + (state.behind > 0 ? "  ↓\(state.behind)" : "")
                    + (state.ahead > 0 ? "  ↑\(state.ahead)" : ""))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: 11.5, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .disabled(git.isBusy(repository.root))
        .tooltip(state.upstream.map { "\(current) → \($0)" } ?? "\(current) (chưa có upstream)")
    }

    private func moreMenu(_ repository: GitSnapshot) -> some View {
        let root = repository.root
        let state = repository.state

        return Menu {
            Button("Fetch") { git.fetch(root) }
            Button("Pull") { git.pull(root) }
                .disabled(state.upstream == nil)
            Button("Push") { git.push(repository) }
                .disabled(state.head == nil)
            Divider()
            Button("Pull (rebase)") { git.pull(root, rebase: true) }
                .disabled(state.upstream == nil)
            Button("Đồng bộ (pull rồi push)") { git.sync(root) }
                .disabled(state.upstream == nil)
            if repository.remotes.count > 1 {
                Menu("Push lên remote và đặt làm upstream") {
                    ForEach(repository.remotes, id: \.self) { remote in
                        Button(remote) { git.push(repository, to: remote) }
                    }
                }
                .disabled(state.head == nil)
            }
            Button("Force push…") { git.forcePush(root) }
                .disabled(state.upstream == nil)
            Divider()
            Button("Stage tất cả") { git.stage(state.unstaged + state.conflicts, in: root) }
                .disabled(state.unstaged.isEmpty)
            Button("Bỏ stage tất cả") { git.unstage(state.staged, in: repository) }
                .disabled(state.staged.isEmpty)
            Button("Bỏ tất cả thay đổi…") { git.discard(state.unstaged, in: root) }
                .disabled(state.unstaged.isEmpty)
            Divider()
            Button("Stash tất cả") { git.stash(root) }
                .disabled(state.head == nil || state.changeCount == 0)
            Button("Lấy lại stash gần nhất") { git.popStash(root) }
                .disabled(state.stashCount == 0)
            Divider()
            Button("Hoàn tác commit cuối…") { git.undoLastCommit(repository) }
                .disabled(repository.history.count < 2)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 22)
        .accessibilityLabel("Thao tác git khác")
    }

    /// What is running, or why the last command failed.
    @ViewBuilder
    private func status(_ root: String) -> some View {
        if let label = git.busy[root] {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(label)
                Spacer()
                Button("Hủy") { git.cancel(root) }
                    .controlSize(.small)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        } else if let error = git.errors[root] {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                ScrollView {
                    Text(error)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
                .fixedSize(horizontal: false, vertical: true)
                IconButton(title: "Đóng", icon: "xmark", iconSize: 9, side: 18) {
                    git.dismissError(root)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.yellow)
            .padding(8)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Commit

    @ViewBuilder
    private func commitArea(_ repository: GitSnapshot) -> some View {
        let root = repository.root
        let state = repository.state

        VStack(alignment: .leading, spacing: 6) {
            if let operation = repository.operation {
                HStack(spacing: 6) {
                    Text("Đang \(operation.rawValue) dở")
                        .foregroundStyle(Theme.yellow)
                    Spacer()
                    if operation != .merge {
                        Button("Tiếp tục") { git.continueOperation(operation, in: root) }
                            .disabled(!state.conflicts.isEmpty || git.isBusy(root))
                    }
                    Button("Hủy \(operation.rawValue)") { git.abort(operation, in: root) }
                        .disabled(git.isBusy(root))
                }
                .controlSize(.small)
                .font(.system(size: 11.5))
            }

            messageField(repository)

            if !listedTargets(root).isEmpty { taskPicker(root) }

            HStack(spacing: 4) {
                Button {
                    git.commit(repository)
                } label: {
                    Label(git.amends.contains(root) ? "Sửa commit cuối" : "Commit", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!git.canCommit(repository))

                Menu {
                    Button("Commit và push") { git.commit(repository, then: .push) }
                        .disabled(!git.canCommit(repository))
                    Button("Commit và đồng bộ") { git.commit(repository, then: .sync) }
                        .disabled(!git.canCommit(repository))
                    Divider()
                    Toggle("Sửa commit cuối (amend)", isOn: Binding(
                        get: { git.amends.contains(root) },
                        set: { if $0 { git.amends.insert(root) } else { git.amends.remove(root) } }
                    ))
                    .disabled(state.head == nil)
                } label: {
                    EmptyView()
                }
                .menuStyle(.borderlessButton)
                .frame(width: 18)
                .accessibilityLabel("Kiểu commit khác")
            }

            remoteButton(repository)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    /// Return starts a new line; ⌘↩ commits.
    private func messageField(_ repository: GitSnapshot) -> some View {
        let root = repository.root
        let text = git.messages[root] ?? ""
        let hint = repository.state.branch.map { "Nội dung commit (⌘↩ để commit vào \($0))" }
            ?? "Nội dung commit (⌘↩ để commit)"

        // The hidden copy gives the editor the height of what is written.
        return Text(text.isEmpty ? hint : text + " ")
            .lineLimit(2...10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5)
            .frame(minHeight: 32, alignment: .top)
            .hidden()
            .overlay(alignment: .topLeading) {
                TextEditor(text: Binding(get: { git.messages[root] ?? "" }, set: { git.messages[root] = $0 }))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($editingRoot, equals: root)
                    .onKeyPress(keys: [.return]) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        git.commit(repository)
                        return .handled
                    }
                    .accessibilityLabel("Nội dung commit")
            }
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(hint)
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                }
            }
            .font(.system(size: 12))
            .padding(.vertical, 7)
            .padding(.horizontal, 2)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(editingRoot == root ? Theme.selection : Theme.cardBorder))
    }

    private func listedTargets(_ root: String) -> [WorkCard] {
        let picked = git.tasks[root] ?? []
        // A picked task that left the column stays listed, to be unticked.
        return targets.filter { offered.contains($0.id) || picked.contains($0.id) }
    }

    private func taskPicker(_ root: String) -> some View {
        let picked = git.tasks[root] ?? []
        let title = picked.count > 1 ? "\(picked.count) task"
            : targets.first { $0.id == picked.first }.map(taskName) ?? "Không gắn task"

        return HStack(spacing: 6) {
            Text("Task")
            Button { choosingTasks = root } label: {
                HStack {
                    Text(title).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }
            }
            // Stays open while several are ticked.
            .popover(isPresented: Binding(
                get: { choosingTasks == root },
                set: { if !$0 { choosingTasks = nil } }
            ), arrowEdge: .bottom) { taskList(root) }
        }
        .controlSize(.small)
        .font(.system(size: 11.5))
    }

    private func taskList(_ root: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(listedTargets(root)) { card in
                    Toggle(taskName(card), isOn: Binding(
                        get: { git.tasks[root]?.contains(card.id) == true },
                        set: { pick(card.id, $0, in: root) }
                    ))
                    .toggleStyle(.checkbox)
                }
            }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(width: 280)
        .frame(maxHeight: 300)
    }

    /// The message lists the picked tasks by name.
    private func pick(_ task: UUID, _ on: Bool, in root: String) {
        let old = git.tasks[root] ?? []
        let new = on ? old + [task] : old.filter { $0 != task }
        func titles(_ ids: [UUID]) -> [String] {
            ids.compactMap { id in targets.first { $0.id == id }.map(taskName) }
        }
        git.tasks[root] = new.isEmpty ? nil : new
        git.messages[root] = TaskCommitMessage.update(git.messages[root] ?? "", from: titles(old), to: titles(new))
    }

    private func taskName(_ card: WorkCard) -> String {
        card.title.isEmpty ? "Chưa đặt tên" : String(card.title.prefix(60))
    }

    /// The next step once there is nothing to commit, as VS Code offers it.
    @ViewBuilder
    private func remoteButton(_ repository: GitSnapshot) -> some View {
        let state = repository.state
        if state.changeCount == 0, repository.operation == nil, state.head != nil, state.branch != nil {
            if state.upstream == nil, !repository.remotes.isEmpty {
                wideButton("Publish nhánh", icon: "icloud.and.arrow.up", root: repository.root) {
                    git.push(repository)
                }
            } else if state.ahead > 0 || state.behind > 0 {
                wideButton("Đồng bộ ↓\(state.behind) ↑\(state.ahead)", icon: "arrow.triangle.2.circlepath",
                           root: repository.root) {
                    git.sync(repository.root)
                }
            }
        }
    }

    private func wideButton(
        _ title: String, icon: String, root: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .disabled(git.isBusy(root))
    }

    // MARK: - Changes

    @ViewBuilder
    private func changes(_ repository: GitSnapshot) -> some View {
        let root = repository.root
        let state = repository.state

        if !state.conflicts.isEmpty {
            group("Xung đột", count: state.conflicts.count) {
                rowButton("Đánh dấu tất cả đã sửa", icon: "plus", in: root) { git.stage(state.conflicts, in: root) }
            }
            rows(state.conflicts, in: repository)
        }
        if !state.staged.isEmpty {
            group("Đã stage", count: state.staged.count) {
                rowButton("Bỏ stage tất cả", icon: "minus", in: root) { git.unstage(state.staged, in: repository) }
            }
            rows(state.staged, in: repository)
        }
        group("Thay đổi", count: state.unstaged.count) {
            if !state.unstaged.isEmpty {
                rowButton("Bỏ tất cả thay đổi", icon: "arrow.uturn.backward", in: root) {
                    git.discard(state.unstaged, in: root)
                }
                rowButton("Stage tất cả", icon: "plus", in: root) { git.stage(state.unstaged, in: root) }
            }
        }
        rows(state.unstaged, in: repository)
        if state.changeCount == 0 {
            note("Không có thay đổi.")
        } else if state.isTruncated {
            note("Chỉ hiển thị \(GitWorkingState.maxChanges) file đầu tiên.")
        }
    }

    /// One list of changes, a page at a time: the next one is added when its end scrolls into view.
    @ViewBuilder
    private func rows(_ changes: [GitChange], in repository: GitSnapshot) -> some View {
        if let area = changes.first?.area {
            let key = "\(repository.root)\n\(area)"
            let limit = limits[key] ?? Self.pageSize
            // Two repositories may hold the same path, so the root is part of a row's identity.
            ForEach(changes.prefix(limit).map { (id: "\(repository.root)\n\($0.id)", change: $0) }, id: \.id) {
                row($0.change, in: repository)
            }
            if changes.count > limit {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .onAppear { limits[key] = limit + Self.pageSize }
                    // A new one each page, so it appears again if it is still in view.
                    .id("\(key)\n\(limit)")
            }
        }
    }

    private func count(_ value: Int) -> some View {
        Text("\(value)")
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 5)
            .background(Theme.cardBackgroundStrong, in: Capsule())
    }

    private func group(_ title: String, count value: Int, @ViewBuilder actions: () -> some View) -> some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            count(value)
                .padding(.leading, 4)
            Spacer()
            actions()
        }
        .foregroundStyle(Theme.secondaryText)
        .padding(.horizontal, 10)
        .frame(height: 26)
    }

    private func rowButton(
        _ title: String, icon: String, in root: String, action: @escaping () -> Void
    ) -> some View {
        IconButton(title: title, icon: icon, iconSize: 10.5, side: 20, action: action)
            .disabled(git.isBusy(root))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Theme.tertiaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 3)
    }

    private func row(_ change: GitChange, in repository: GitSnapshot) -> some View {
        let root = repository.root
        return GitChangeRow(
            change: change,
            isSelected: git.selection == GitDiffSelection(root: root, change: change),
            isBusy: git.isBusy(root),
            onSelect: { git.showDiff(change, in: root) },
            onOpen: { model.openFile(root + "/" + change.path) },
            onStage: { git.stage([change], in: root) },
            onUnstage: { git.unstage([change], in: repository) },
            onDiscard: { git.discard([change], in: root) }
        )
    }

    // MARK: - History

    @ViewBuilder
    private func history(_ repository: GitSnapshot) -> some View {
        let isShown = git.shownHistories.contains(repository.root)

        Button {
            if isShown {
                git.shownHistories.remove(repository.root)
            } else {
                git.shownHistories.insert(repository.root)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isShown ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                Text("Lịch sử")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)

        if isShown {
            ForEach(
                repository.history.map { (id: "\(repository.root)\n\($0.id)", commit: $0) }, id: \.id
            ) { item in
                let commit = item.commit
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(commit.subject).lineLimit(1)
                        Spacer(minLength: 0)
                        if commit.isUnpushed {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.iconBlue)
                                .accessibilityLabel("Chưa push")
                        }
                        // Without an upstream, only the newest is offered.
                        if commit.isUnpushed
                            || (repository.state.upstream == nil && commit.id == repository.history.first?.id) {
                            IconButton(title: "Hoàn tác đến trước commit này", icon: "arrow.uturn.backward") {
                                git.undoCommit(commit, in: repository)
                            }
                            .disabled(git.isBusy(repository.root))
                        }
                    }
                    .font(.system(size: 12))
                    Text("\(commit.id.prefix(7)) · \(commit.author) · \(commit.relativeDate)")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .help(commit.subject)
                .contextMenu {
                    Button("Sao chép mã commit") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(commit.id, forType: .string)
                    }
                    if commit.isUnpushed {
                        Button("Hoàn tác đến trước commit này…") { git.undoCommit(commit, in: repository) }
                    }
                }
            }
            if repository.history.isEmpty { note("Chưa có commit nào.") }
        }
    }
}

extension GitChange {
    var color: Color {
        switch kind {
        case .added, .untracked: Theme.green
        case .deleted, .conflicted: Theme.red
        case .renamed, .copied: Theme.iconBlue
        case .modified, .typeChanged: Theme.yellow
        }
    }
}

private struct GitChangeRow: View {
    let change: GitChange
    let isSelected: Bool
    let isBusy: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onStage: () -> Void
    let onUnstage: () -> Void
    let onDiscard: () -> Void
    @State private var isHovered = false

    private var url: URL { URL(fileURLWithPath: change.path) }

    private var folder: String {
        change.path.contains("/") ? String(change.path[..<change.path.lastIndex(of: "/")!]) : ""
    }

    var body: some View {
        HStack(spacing: 5) {
            FileIcon(name: url.lastPathComponent)
            Text(url.lastPathComponent)
                .font(.system(size: 12.5))
                .strikethrough(change.kind == .deleted)
                .lineLimit(1)
                .layoutPriority(1)
            Text(folder)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
            if isHovered {
                actions.disabled(isBusy)
            }
            Text(change.letter)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(change.color)
                .frame(width: 12)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: 22)
        .background(isSelected ? Color.white.opacity(0.12) : isHovered ? Theme.cardBackgroundStrong : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .help(change.originalPath.map { "\($0) → \(change.path)" } ?? change.path)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .contextMenu {
            Button("Xem thay đổi", action: onSelect)
            Button("Mở file", action: onOpen).disabled(change.kind == .deleted)
            Divider()
            switch change.area {
            case .staged:
                Button("Bỏ stage", action: onUnstage)
            case .unstaged:
                Button("Stage", action: onStage)
                Button("Bỏ thay đổi…", action: onDiscard)
            case .conflict:
                Button("Đánh dấu đã sửa (stage)", action: onStage)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if change.kind != .deleted {
            button("Mở file", "doc.text", onOpen)
        }
        switch change.area {
        case .staged:
            button("Bỏ stage", "minus", onUnstage)
        case .unstaged:
            button("Bỏ thay đổi", "arrow.uturn.backward", onDiscard)
            button("Stage", "plus", onStage)
        case .conflict:
            button("Đánh dấu đã sửa", "plus", onStage)
        }
    }

    private func button(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        IconButton(title: title, icon: icon, iconSize: 10.5, side: 20, action: action)
    }
}
