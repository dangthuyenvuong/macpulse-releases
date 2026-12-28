import AppKit
import MacPulseCore
import Observation

/// The file whose diff fills the right-hand area.
struct GitDiffSelection: Equatable {
    let root: String
    let change: GitChange
}

/// State for the Source Control view. It follows the project that
/// `ProjectsViewModel` shows.
@MainActor
@Observable
final class SourceControlModel {
    /// One per repository among the project's folders.
    private(set) var repositories: [GitSnapshot] = []
    private(set) var folders: [String] = []
    /// False until the first read of this project ends.
    private(set) var isLoaded = false
    /// Repositories folded away, when there are several.
    var collapsed: Set<String> = []
    /// What is running in each repository; one command at a time.
    private(set) var busy: [String: String] = [:]
    private(set) var errors: [String: String] = [:]
    /// Unfinished commit messages, keyed by repository root.
    var messages: [String: String] = [:]
    var amends: Set<String> = []
    /// The tasks the next commit is for, keyed by repository root.
    var tasks: [String: [UUID]] = [:]
    var shownHistories: Set<String> = []
    private(set) var selection: GitDiffSelection?
    private(set) var diff: GitDiff?
    private(set) var diffError: String?

    /// Re-reads the project after a command changed files.
    @ObservationIgnored var onChange: () -> Void = {}
    /// Asked as a commit starts, for what to do with its tasks once it is made:
    /// another project may be on screen by then.
    @ObservationIgnored var taskFinisher: () -> ([UUID]) -> Void = { { _ in } }
    @ObservationIgnored private var cancellations: [String: GitCancellation] = [:]
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private var diffTask: Task<Void, Never>?

    var changeCount: Int {
        repositories.reduce(0) { $0 + $1.state.changeCount }
    }

    // MARK: - Reading

    /// One read at a time; changes that arrive meanwhile run it once more.
    func load(folders: [String]) {
        if folders != self.folders {
            self.folders = folders
            repositories = []
            isLoaded = false
            closeDiff()
        }
        guard loadTask == nil else {
            isStale = true
            return
        }
        loadTask = Task {
            let found = await Self.background { Self.read(folders) }
            loadTask = nil
            if self.folders == folders {
                if repositories != found { repositories = found }
                isLoaded = true
                reloadDiff()
            }
            if isStale || self.folders != folders {
                isStale = false
                load(folders: self.folders)
            }
        }
    }

    private nonisolated static func read(_ folders: [String]) -> [GitSnapshot] {
        var roots: [String] = []
        for folder in folders {
            if let root = GitRepository.find(from: folder)?.root, !roots.contains(root) {
                roots.append(root)
            }
        }
        return roots.compactMap { try? GitRepository(root: $0).snapshot() }
    }

    /// Git can take long, on the network most of all, so it gets a real thread.
    private nonisolated static func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - Diff

    func showDiff(_ change: GitChange, in root: String) {
        let next = GitDiffSelection(root: root, change: change)
        if selection != next {
            selection = next
            diff = nil
            diffError = nil
        }
        reloadDiff()
    }

    func closeDiff() {
        diffTask?.cancel()
        selection = nil
        diff = nil
        diffError = nil
    }

    /// Follows the file as it changes, and as it moves between staged and not.
    private func reloadDiff() {
        guard let selection, isLoaded else { return }
        guard let state = repositories.first(where: { $0.root == selection.root })?.state else {
            return closeDiff()
        }
        let changes = state.conflicts + state.staged + state.unstaged
        let path = selection.change.path
        guard let change = changes.first(where: { $0.path == path && $0.area == selection.change.area })
            ?? changes.first(where: { $0.path == path })
        else { return closeDiff() }
        let next = GitDiffSelection(root: selection.root, change: change)
        self.selection = next

        diffTask?.cancel()
        diffTask = Task {
            let result = await Self.background {
                Result { try GitRepository(root: next.root).diff(of: next.change) }
            }
            guard !Task.isCancelled, self.selection == next else { return }
            switch result {
            case .success(let value):
                if diff != value { diff = value }
                diffError = nil
            case .failure(let error):
                diff = nil
                diffError = error.localizedDescription
            }
        }
    }

    // MARK: - Commands

    func isBusy(_ root: String) -> Bool { busy[root] != nil }

    func cancel(_ root: String) {
        cancellations[root]?.cancel()
    }

    func dismissError(_ root: String) {
        errors[root] = nil
    }

    private func perform(
        _ label: String,
        in root: String,
        then success: @escaping () -> Void = {},
        finally: @escaping () -> Void = {},
        _ work: @escaping @Sendable (GitRepository, GitCancellation) throws -> Void
    ) {
        guard busy[root] == nil else { return }
        let cancellation = GitCancellation()
        busy[root] = label
        cancellations[root] = cancellation
        errors[root] = nil
        Task {
            let result = await Self.background {
                Result { try work(GitRepository(root: root), cancellation) }
            }
            busy[root] = nil
            cancellations[root] = nil
            switch result {
            case .success: success()
            case .failure(let error): errors[root] = error.localizedDescription
            }
            finally()
            onChange()
        }
    }

    func stage(_ changes: [GitChange], in root: String) {
        perform("Đang stage…", in: root) { repository, _ in try repository.stage(changes) }
    }

    func unstage(_ changes: [GitChange], in repository: GitSnapshot) {
        let hasCommits = repository.state.head != nil
        perform("Đang bỏ stage…", in: repository.root) { repository, _ in
            try repository.unstage(changes, hasCommits: hasCommits)
        }
    }

    func discard(_ changes: [GitChange], in root: String) {
        guard !changes.isEmpty else { return }
        let new = changes.filter { $0.kind == .untracked || $0.kind == .added }.count
        let name = changes.count == 1 ? "“\(changes[0].path)”" : "\(changes.count) file"
        var message = new == changes.count
            ? "File mới sẽ được chuyển vào Thùng rác."
            : "Thay đổi chưa stage sẽ mất và không khôi phục được."
        if new > 0, new < changes.count { message += " \(new) file mới sẽ được chuyển vào Thùng rác." }
        guard confirm("Bỏ thay đổi của \(name)?", message, action: "Bỏ thay đổi") else { return }
        perform("Đang bỏ thay đổi…", in: root) { repository, _ in try repository.discard(changes) }
    }

    enum AfterCommit { case nothing, push, sync }

    func canCommit(_ repository: GitSnapshot) -> Bool {
        let root = repository.root
        let message = messages[root]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard busy[root] == nil, repository.state.conflicts.isEmpty else { return false }
        if amends.contains(root) { return repository.state.head != nil }
        if repository.operation == .merge { return true }
        return !message.isEmpty && !(repository.state.staged.isEmpty && repository.state.unstaged.isEmpty)
    }

    func commit(_ repository: GitSnapshot, then after: AfterCommit = .nothing) {
        guard canCommit(repository) else { return }
        let root = repository.root
        let message = messages[root] ?? ""
        let amend = amends.contains(root)
        let picked = tasks[root] ?? []
        var stagesAll = false
        if repository.state.staged.isEmpty, !amend, repository.operation == nil {
            guard confirm(
                "Chưa stage file nào",
                "Stage tất cả \(repository.state.unstaged.count) file thay đổi rồi commit?",
                action: "Stage tất cả và commit", isDestructive: false
            ) else { return }
            stagesAll = true
        }
        let state = repository.state
        let remotes = repository.remotes
        let stageFirst = stagesAll
        let finish = taskFinisher()
        let committed = Flag()
        // A push or pull that fails afterwards does not take the commit back.
        perform("Đang commit…", in: root, finally: { [self] in
            guard committed.isSet else { return }
            messages[root] = nil
            tasks[root] = nil
            amends.remove(root)
            if !picked.isEmpty { finish(picked) }
        }) { repository, cancellation in
            if stageFirst { try repository.stageAll() }
            try repository.commit(message: message, amend: amend, tasks: picked, cancellation: cancellation)
            committed.isSet = true
            guard after != .nothing else { return }
            if let branch = state.branch, state.upstream == nil {
                guard let remote = repository.defaultRemote(among: remotes) else { throw GitError("Đã commit, nhưng repository chưa có remote để push.") }
                try repository.publish(branch: branch, to: remote, cancellation: cancellation)
                return
            }
            if after == .sync { try repository.pull(cancellation: cancellation) }
            try repository.push(cancellation: cancellation)
        }
    }

    func fetch(_ root: String) {
        perform("Đang fetch…", in: root) { try $0.fetch(cancellation: $1) }
    }

    func pull(_ root: String, rebase: Bool = false) {
        perform("Đang pull…", in: root) { try $0.pull(rebase: rebase, cancellation: $1) }
    }

    /// Publishes the branch when it has no upstream yet.
    func push(_ repository: GitSnapshot, to chosen: String? = nil) {
        let root = repository.root
        guard let branch = repository.state.branch else {
            errors[root] = "HEAD đang tách khỏi nhánh. Tạo hoặc chuyển sang một nhánh trước khi push."
            return
        }
        if chosen == nil, repository.state.upstream != nil {
            perform("Đang push…", in: root) { try $0.push(cancellation: $1) }
            return
        }
        let remotes = repository.remotes
        perform(chosen.map { "Đang push lên \($0)…" } ?? "Đang publish nhánh…", in: root) {
            guard let remote = chosen ?? $0.defaultRemote(among: remotes) else {
                throw GitError("Repository chưa có remote. Thêm bằng: git remote add origin <url>")
            }
            try $0.publish(branch: branch, to: remote, cancellation: $1)
        }
    }

    func forcePush(_ root: String) {
        guard confirm(
            "Force push?",
            "Nhánh trên remote sẽ bị ghi đè bằng nhánh trên máy. Lệnh dùng --force-with-lease nên dừng lại nếu remote có commit mà bạn chưa fetch.",
            action: "Force push"
        ) else { return }
        perform("Đang force push…", in: root) { try $0.push(forceWithLease: true, cancellation: $1) }
    }

    /// Pull, then push what is still ahead.
    func sync(_ root: String) {
        perform("Đang đồng bộ…", in: root) {
            try $0.pull(cancellation: $1)
            try $0.push(cancellation: $1)
        }
    }

    func switchBranch(_ name: String, in root: String) {
        perform("Đang chuyển nhánh…", in: root) { repository, _ in try repository.switchBranch(name) }
    }

    func checkoutRemoteBranch(_ name: String, in repository: GitSnapshot) {
        // With a local branch of that name already, switch to it.
        let local = name.split(separator: "/", maxSplits: 1).last.map(String.init) ?? name
        if repository.localBranches.contains(local) {
            switchBranch(local, in: repository.root)
        } else {
            perform("Đang chuyển nhánh…", in: repository.root) { repository, _ in
                try repository.trackRemoteBranch(name)
            }
        }
    }

    func createBranch(in repository: GitSnapshot) {
        let alert = NSAlert()
        alert.messageText = "Tạo nhánh mới"
        alert.informativeText = "Nhánh được tạo từ \(repository.state.branch ?? "commit hiện tại") và chuyển sang ngay."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Tên nhánh"
        alert.accessoryView = field
        alert.addButton(withTitle: "Tạo nhánh")
        alert.addButton(withTitle: "Hủy")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        perform("Đang tạo nhánh…", in: repository.root) { repository, _ in try repository.createBranch(name) }
    }

    func merge(_ name: String, into repository: GitSnapshot) {
        guard confirm(
            "Merge “\(name)” vào “\(repository.state.branch ?? "HEAD")”?",
            "Nếu có xung đột, các file xung đột sẽ hiện để bạn sửa.",
            action: "Merge", isDestructive: false
        ) else { return }
        perform("Đang merge…", in: repository.root) { try $0.merge(name, cancellation: $1) }
    }

    func stash(_ root: String) {
        perform("Đang stash…", in: root) { repository, _ in try repository.stash() }
    }

    func popStash(_ root: String) {
        perform("Đang lấy lại stash…", in: root) { repository, _ in try repository.popStash() }
    }

    /// Undoes a commit of the history, with those made after it.
    func undoCommit(_ commit: GitCommit, in repository: GitSnapshot) {
        guard let index = repository.history.firstIndex(where: { $0.id == commit.id }) else { return }
        var message = index == 0
            ? "“\(commit.subject)” được gỡ, các thay đổi của nó vẫn ở trạng thái đã stage."
            : "\(index + 1) commit, từ “\(commit.subject)” đến mới nhất, được gỡ. Thay đổi của chúng vẫn ở trạng thái đã stage."
        if !commit.isUnpushed, repository.state.upstream != nil {
            message += " Commit này đã được push, lần push sau sẽ cần force."
        }
        guard confirm("Hoàn tác commit?", message, action: "Hoàn tác") else { return }
        let root = repository.root
        // The last commit may be taken back even when it was pushed.
        let isLast = index == 0
        let written = Written()
        perform("Đang hoàn tác…", in: root, then: { [self] in
            // Its message comes back, to commit again.
            guard messages[root]?.isEmpty != false else { return }
            let (text, picked) = TaskCommitMessage.split(written.message)
            messages[root] = text
            if !picked.isEmpty { tasks[root] = picked }
        }) { repository, _ in
            if isLast {
                written.message = repository.message(of: commit.id)
                try repository.undoLastCommit()
            } else {
                written.message = try repository.undoCommits(from: commit.id)
            }
        }
    }

    /// Set by the background work; read only after it ends.
    private final class Flag: @unchecked Sendable {
        var isSet = false
    }

    /// Carries a message out of the background work; read only after it ends.
    private final class Written: @unchecked Sendable {
        var message = ""
    }

    func undoLastCommit(_ repository: GitSnapshot) {
        guard let commit = repository.history.first else { return }
        undoCommit(commit, in: repository)
    }

    func continueOperation(_ operation: GitOperation, in root: String) {
        perform("Đang tiếp tục \(operation.rawValue)…", in: root) {
            try $0.continueOperation(operation, cancellation: $1)
        }
    }

    func abort(_ operation: GitOperation, in root: String) {
        guard confirm(
            "Hủy \(operation.rawValue)?",
            "Repository trở lại như trước khi bắt đầu, phần xung đột đã sửa sẽ mất.",
            action: "Hủy \(operation.rawValue)"
        ) else { return }
        perform("Đang hủy \(operation.rawValue)…", in: root) { repository, _ in try repository.abort(operation) }
    }

    func initialize(_ folder: String) {
        perform("Đang khởi tạo…", in: folder) { _, _ in try GitRepository.initialize(folder) }
    }

    private func confirm(_ title: String, _ message: String, action: String, isDestructive: Bool = true) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let button = alert.addButton(withTitle: action)
        button.hasDestructiveAction = isDestructive
        // Return must not destroy anything by accident.
        if isDestructive { button.keyEquivalent = "" }
        alert.addButton(withTitle: "Hủy")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
