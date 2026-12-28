import Foundation

/// The git commands behind the Source Control view. Every call blocks, so run
/// them off the main actor.
public struct GitRepository: Sendable {
    public let root: String

    public init(root: String) {
        self.root = root
    }

    /// The repository holding `directory`, spelled the way `directory` is, so
    /// that paths keep matching the file tree even through symlinks.
    public static func find(from directory: String) -> GitRepository? {
        guard let output = try? GitProcess.run(["rev-parse", "--show-cdup"], in: directory),
              output.status == 0
        else { return nil }
        var url = URL(fileURLWithPath: directory, isDirectory: true)
        for part in output.text.trimmingCharacters(in: .newlines).split(separator: "/") where part == ".." {
            url.deleteLastPathComponent()
        }
        return GitRepository(root: url.path)
    }

    public static func initialize(_ directory: String) throws {
        try GitRepository(root: directory).git(["init"])
    }

    // MARK: - Reading

    public func snapshot() throws -> GitSnapshot {
        var snapshot = GitSnapshot(root: root)
        let status = try GitProcess.run(
            ["--no-optional-locks", "status", "--porcelain=v2", "--branch", "--show-stash",
             "--untracked-files=all", "-z"],
            in: root
        )
        guard status.status == 0 else { throw failure(status) }
        snapshot.state = GitWorkingState(porcelain: status.text)
        if status.isTruncated { snapshot.state.isTruncated = true }
        snapshot.operation = operation()
        snapshot.remotes = lines(["remote"])
        for name in lines(["for-each-ref", "--count=200", "--sort=-committerdate",
                           "--format=%(refname)", "refs/heads", "refs/remotes"]) {
            if name.hasPrefix("refs/heads/") {
                snapshot.localBranches.append(String(name.dropFirst("refs/heads/".count)))
            } else if !name.hasSuffix("/HEAD") {
                snapshot.remoteBranches.append(String(name.dropFirst("refs/remotes/".count)))
            }
        }
        snapshot.history = history(of: snapshot.state)
        return snapshot
    }

    private func history(of state: GitWorkingState) -> [GitCommit] {
        guard state.head != nil else { return [] }
        let unpushed = state.upstream == nil || state.ahead == 0
            ? [] : Set(lines(["rev-list", "--max-count=200", "@{upstream}..HEAD"]))
        return lines(["log", "--max-count=30", "--no-show-signature",
                      "--format=%H%x1f%s%x1f%an%x1f%ar", "HEAD"]).compactMap { line in
            guard var commit = Self.commit(line) else { return nil }
            commit.isUnpushed = unpushed.contains(commit.id)
            return commit
        }
    }

    /// The commits of every branch and tag whose message names a task, newest first.
    public func commits(task: UUID) -> [GitCommit] {
        // HEAD by name is an error before the first commit.
        guard !lines(["rev-parse", "--verify", "--quiet", "HEAD"]).isEmpty else { return [] }
        return lines(["log", "--max-count=50", "--no-show-signature", "--regexp-ignore-case",
                      "--fixed-strings", "--grep=\(TaskPrompt.trailer(task))",
                      "--format=%H%x1f%s%x1f%an%x1f%ar", "HEAD", "--branches", "--remotes", "--tags"])
            .compactMap { Self.commit($0) }
    }

    private static func commit(_ line: String) -> GitCommit? {
        let parts = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return nil }
        return GitCommit(id: parts[0], subject: parts[1], author: parts[2], relativeDate: parts[3])
    }

    private func operation() -> GitOperation? {
        guard let directory = lines(["rev-parse", "--absolute-git-dir"]).first else { return nil }
        func exists(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: directory + "/" + name)
        }
        if exists("rebase-merge") || exists("rebase-apply") { return .rebase }
        if exists("MERGE_HEAD") { return .merge }
        if exists("CHERRY_PICK_HEAD") { return .cherryPick }
        if exists("REVERT_HEAD") { return .revert }
        return nil
    }

    public func diff(of change: GitChange) throws -> GitDiff {
        // Neither may run a program that the repository configures.
        var arguments = ["--no-optional-locks", "--literal-pathspecs", "diff",
                         "--no-color", "--no-ext-diff", "--no-textconv"]
        switch change.kind {
        case .untracked:
            arguments += ["--no-index", "--", "/dev/null", change.path]
        default:
            if change.area == .staged { arguments.append("--cached") }
            arguments += ["--find-renames", "--"]
            arguments += [change.originalPath, change.path].compactMap { $0 }
        }
        let output = try GitProcess.run(arguments, in: root, limit: 1_000_000)
        // `--no-index` exits with 1 when the files differ.
        guard output.status == 0 || output.isTruncated || (change.kind == .untracked && output.status == 1)
        else { throw failure(output) }
        var diff = GitDiff(unified: output.text)
        if output.isTruncated { diff.isTruncated = true }
        return diff
    }

    // MARK: - Index and working tree

    public func stage(_ changes: [GitChange]) throws {
        try git(["add", "--all"], paths: changes.map(\.path))
    }

    public func stageAll() throws {
        try git(["add", "--all"])
    }

    public func unstage(_ changes: [GitChange], hasCommits: Bool) throws {
        // Both sides of a rename have to leave the index together.
        let paths = changes.flatMap { [$0.originalPath, $0.path].compactMap { $0 } }
        try git(hasCommits ? ["reset", "--quiet"] : ["rm", "--cached", "--quiet", "-r", "--force"], paths: paths)
    }

    /// Puts changed files back as the index has them. New files go to the Trash,
    /// so this part can be undone.
    public func discard(_ changes: [GitChange]) throws {
        let unstaged = changes.filter { $0.area == .unstaged }
        // `added` here means added with `git add -N`: the index has no content.
        let intended = unstaged.filter { $0.kind == .added }
        if !intended.isEmpty {
            try git(["rm", "--cached", "--quiet", "--force"], paths: intended.map(\.path))
        }
        let restored = unstaged.filter { $0.kind != .untracked && $0.kind != .added }
        if !restored.isEmpty {
            try git(["restore", "--worktree"], paths: restored.map(\.path))
        }
        for change in unstaged where change.kind == .untracked || change.kind == .added {
            let url = URL(fileURLWithPath: root).appendingPathComponent(change.path)
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    // MARK: - Commits

    /// An empty message keeps the one git prepared: when amending, or finishing a merge.
    public func commit(
        message: String, amend: Bool = false, tasks: [UUID] = [], cancellation: GitCancellation? = nil
    ) throws {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        var arguments = ["commit"]
        if amend { arguments.append("--amend") }
        // Git places it with the other trailers, also in a message it prepared.
        // One line for each task, and none twice when amending.
        for task in tasks { arguments += ["--trailer", TaskPrompt.trailer(task)] }
        if !tasks.isEmpty { arguments = ["-c", "trailer.ifexists=addIfDifferent"] + arguments }
        arguments += message.isEmpty ? ["--no-edit"] : ["-F", "-"]
        try git(arguments, input: message.isEmpty ? nil : Data(message.utf8), cancellation: cancellation)
    }

    /// The whole message of a commit.
    public func message(of id: String) -> String {
        text(["log", "-1", "--no-show-signature", "--format=%B", id])
    }

    /// Takes back the last commit and leaves its changes staged.
    public func undoLastCommit() throws {
        try git(["reset", "--soft", "HEAD~1"])
    }

    /// Takes back a commit that was not pushed, and those after it. Their changes
    /// stay staged. Returns the commit's message.
    public func undoCommits(from id: String) throws -> String {
        try checkName(id)
        let parent = id + "~1"
        guard !lines(["rev-parse", "--verify", "--quiet", parent]).isEmpty else {
            throw GitError("Không hoàn tác được commit đầu tiên của repository.")
        }
        guard lines(["rev-list", "--max-count=1", id, "^HEAD"]).isEmpty else {
            throw GitError("Commit này không nằm trên nhánh hiện tại.")
        }
        // Undoing a merge this way would leave everything it brought in as changes.
        guard lines(["rev-list", "--merges", "--max-count=1", "\(parent)..HEAD"]).isEmpty else {
            throw GitError("Có commit merge trong đoạn cần hoàn tác. Hãy làm việc này bằng terminal.")
        }
        if !lines(["rev-parse", "--verify", "--quiet", "@{upstream}"]).isEmpty,
           lines(["rev-list", "--max-count=1", id, "^@{upstream}"]).isEmpty {
            throw GitError("Commit này đã được push.")
        }
        let message = message(of: id)
        try git(["reset", "--soft", parent])
        return message
    }

    public func continueOperation(_ operation: GitOperation, cancellation: GitCancellation? = nil) throws {
        try git([operation.rawValue, "--continue"], cancellation: cancellation)
    }

    public func abort(_ operation: GitOperation) throws {
        try git([operation.rawValue, "--abort"])
    }

    // MARK: - Remotes

    public func fetch(cancellation: GitCancellation? = nil) throws {
        try git(["fetch", "--all", "--prune"], cancellation: cancellation)
    }

    public func pull(rebase: Bool = false, cancellation: GitCancellation? = nil) throws {
        var arguments = ["pull"]
        if rebase {
            arguments.append("--rebase")
        } else if lines(["config", "--get-regexp", "^(pull\\.(rebase|ff)|branch\\..*\\.rebase)$"]).isEmpty {
            // Git refuses diverged branches unless told how to join them.
            arguments += ["--no-rebase", "--no-edit"]
        }
        try git(arguments, cancellation: cancellation)
    }

    public func push(forceWithLease: Bool = false, cancellation: GitCancellation? = nil) throws {
        try git(["push"] + (forceWithLease ? ["--force-with-lease"] : []), cancellation: cancellation)
    }

    /// The first push of a branch, which also sets its upstream.
    public func publish(branch: String, to remote: String, cancellation: GitCancellation? = nil) throws {
        try checkName(branch)
        try checkName(remote)
        try git(["push", "--set-upstream", remote, branch], cancellation: cancellation)
    }

    /// Where a new branch is published unless the user picks another remote.
    public func defaultRemote(among remotes: [String]) -> String? {
        if let name = lines(["config", "--get", "remote.pushDefault"]).first, remotes.contains(name) {
            return name
        }
        return remotes.contains("origin") ? "origin" : remotes.first
    }

    // MARK: - Branches and stashes

    public func switchBranch(_ name: String) throws {
        try checkName(name)
        try git(["switch", name])
    }

    /// Creates a local branch that follows `name`, such as `origin/main`.
    public func trackRemoteBranch(_ name: String) throws {
        try checkName(name)
        try git(["switch", "--track", name])
    }

    public func createBranch(_ name: String) throws {
        try checkName(name)
        try git(["switch", "--create", name])
    }

    public func merge(_ name: String, cancellation: GitCancellation? = nil) throws {
        try checkName(name)
        try git(["merge", "--no-edit", name], cancellation: cancellation)
    }

    public func stash() throws {
        try git(["stash", "push", "--include-untracked"])
    }

    public func popStash() throws {
        try git(["stash", "pop"])
    }

    // MARK: - Running

    /// A name starting with a dash would be read as an option.
    private func checkName(_ name: String) throws {
        guard !name.isEmpty, !name.hasPrefix("-") else { throw GitError("Tên không hợp lệ: \(name)") }
    }

    /// `paths` go through standard input, so any number of them fits.
    private func git(
        _ arguments: [String],
        paths: [String]? = nil,
        input: Data? = nil,
        cancellation: GitCancellation? = nil
    ) throws {
        var arguments = arguments
        var input = input
        if let paths {
            // An empty list would mean every file.
            guard !paths.isEmpty else { return }
            arguments = ["--literal-pathspecs"] + arguments + ["--pathspec-from-file=-", "--pathspec-file-nul"]
            input = Data(paths.map { $0 + "\0" }.joined().utf8)
        }
        let output = try GitProcess.run(arguments, in: root, input: input, cancellation: cancellation)
        guard output.status == 0 else { throw failure(output) }
    }

    private func lines(_ arguments: [String]) -> [String] {
        guard let output = try? GitProcess.run(["--no-optional-locks"] + arguments, in: root),
              output.status == 0
        else { return [] }
        return output.text.split(separator: "\n").map(String.init)
    }

    /// The output as written, blank lines included.
    private func text(_ arguments: [String]) -> String {
        guard let output = try? GitProcess.run(["--no-optional-locks"] + arguments, in: root),
              output.status == 0
        else { return "" }
        return output.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func failure(_ output: GitOutput) -> GitError {
        // Some failures, such as merge conflicts, are explained on standard output.
        let message = [output.errorText, output.text]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return GitError(message.isEmpty ? "Git kết thúc với mã \(output.status)." : String(message.prefix(4000)))
    }
}
