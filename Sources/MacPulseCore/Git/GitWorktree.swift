import Foundation

/// A task's own checkout, so that several AIs do not change the same files.
public struct TaskWorktree: Codable, Hashable, Sendable {
    public let path: String
    public let branch: String
    /// The branch it was started from and is merged back into.
    public let base: String

    public init(path: String, branch: String, base: String) {
        self.path = path
        self.branch = branch
        self.base = base
    }

    /// Where they are made: Claude's chats list these under the repository.
    private static let folder = ".claude/worktrees"

    public static func isTaskWorktree(_ path: String) -> Bool {
        path.contains("/\(folder)/task-")
    }

    /// `task/dang-nhap-bc0e` in `<root>/.claude/worktrees/task-dang-nhap-bc0e`.
    static func named(title: String, task: UUID, root: String, base: String) -> TaskWorktree {
        let plain = title.lowercased().replacingOccurrences(of: "đ", with: "d")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let words = plain.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
        let slug = String(words.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let name = (slug.isEmpty ? "" : slug + "-") + task.uuidString.prefix(4).lowercased()
        return TaskWorktree(path: "\(root)/\(folder)/task-\(name)", branch: "task/\(name)", base: base)
    }
}

public struct TaskWorktreeState: Equatable, Sendable {
    /// Changed or new files not committed yet.
    public let uncommitted: Int
    /// Commits the base branch does not have.
    public let ahead: Int
    /// The work done on the branch is in the base, and nothing has been added since.
    public let merged: Bool
    /// Merged on this machine, but the remote's base does not have it yet.
    public let unpushed: Bool
}

public enum TaskMergeResult: Equatable, Sendable {
    /// `pushError` says why the merge is only on this machine.
    case merged(pushed: Bool, pushError: String?)
    /// Nothing was changed. `branch` is what could not be merged into the base.
    case conflicts(branch: String, files: [String])
}

extension GitRepository {
    /// Makes the worktree of a task, or finds the one it already has.
    public func addTaskWorktree(title: String, task: UUID) throws -> TaskWorktree {
        guard !lines(["rev-parse", "--verify", "--quiet", "HEAD"]).isEmpty else {
            throw GitError("Repository chưa có commit nào nên chưa tạo được worktree.")
        }
        let remote = defaultRemote(among: lines(["remote"]))
        // Offline, it starts from what is here.
        if let remote { try? git(["fetch", remote]) }
        let base = try baseBranch(remote: remote)
        let worktree = TaskWorktree.named(title: title, task: task, root: mainRoot(), base: base)
        if FileManager.default.fileExists(atPath: worktree.path) { return worktree }
        try exclude(".claude/worktrees/")
        try? git(["worktree", "prune"])
        if exists("refs/heads/\(worktree.branch)") {
            try git(["worktree", "add", worktree.path, worktree.branch])
        } else {
            var start = base
            // Ahead of the remote's, the local base has work the task should see.
            if let remote, exists("refs/remotes/\(remote)/\(base)"), isAncestor(base, of: "\(remote)/\(base)") {
                start = "\(remote)/\(base)"
            }
            try git(["worktree", "add", "--no-track", "-b", worktree.branch, worktree.path, start])
        }
        return worktree
    }

    /// Nil when the worktree is gone.
    public func state(of worktree: TaskWorktree) -> TaskWorktreeState? {
        guard FileManager.default.fileExists(atPath: worktree.path) else { return nil }
        let changes = GitRepository(root: worktree.path).lines(["status", "--porcelain", "--untracked-files=all"])
        let ahead = count("\(worktree.base)..\(worktree.branch)")
        let landed = ahead == 0 ? landedCommit(of: worktree) : nil
        var unpushed = false
        if let landed, let remote = defaultRemote(among: lines(["remote"])),
           exists("refs/remotes/\(remote)/\(worktree.base)") {
            unpushed = !isAncestor(landed, of: "\(remote)/\(worktree.base)")
        }
        return TaskWorktreeState(
            uncommitted: changes.count, ahead: ahead,
            merged: changes.isEmpty && landed != nil, unpushed: unpushed
        )
    }

    /// Brings the base branch up to date, merges the task into it and pushes.
    /// It stops before touching anything that would conflict.
    public func merge(_ worktree: TaskWorktree, cancellation: GitCancellation? = nil) throws -> TaskMergeResult {
        try checkName(worktree.branch)
        try checkName(worktree.base)
        let base = worktree.base
        if let state = state(of: worktree), state.uncommitted > 0 {
            throw GitError("Worktree còn \(state.uncommitted) file chưa commit. Commit hoặc bỏ chúng rồi merge lại.")
        }
        guard let checkout = checkout(of: base) else {
            throw GitError("Nhánh \(base) chưa được mở ở thư mục nào. Chuyển thư mục gốc về \(base) rồi merge lại.")
        }
        let target = GitRepository(root: checkout)
        guard target.operation() == nil else {
            throw GitError("Thư mục \(checkout) đang merge hoặc rebase dở. Hoàn tất việc đó trước.")
        }
        let remote = target.defaultRemote(among: target.lines(["remote"]))
        if let remote, let files = try target.pull(base, from: remote, cancellation: cancellation) {
            return .conflicts(branch: "\(remote)/\(base)", files: files)
        }
        if count("\(base)..\(worktree.branch)") > 0 {
            if let files = try target.conflicts(with: worktree.branch) {
                return .conflicts(branch: worktree.branch, files: files)
            }
            try target.join(["--no-ff", "--no-edit", worktree.branch], cancellation: cancellation)
        } else if landedCommit(of: worktree) == nil {
            // Merged before, it may still need the push.
            throw GitError("Nhánh \(worktree.branch) chưa có commit mới để merge.")
        }
        guard let remote else { return .merged(pushed: false, pushError: nil) }
        let result = try target.send(base, to: remote, cancellation: cancellation)
        // The task is merged here by now, so this is only a push that failed.
        if case .conflicts(_, let files) = result {
            return .merged(pushed: false, pushError: "Xung đột với commit mới trên remote: " + files.joined(separator: ", "))
        }
        return result
    }

    /// The branch work ends up in, when it is the one checked out here. Nil for
    /// another branch: nothing is merged across branches on the user's behalf.
    public func checkedOutBase() throws -> (base: String, isCurrent: Bool) {
        let base = try baseBranch(remote: defaultRemote(among: lines(["remote"])))
        return (base, lines(["branch", "--show-current"]).first == base)
    }

    /// Sends the commits of the checked out base branch: takes in the remote's
    /// first and pushes. It stops before touching anything that would conflict.
    public func pushBase(_ base: String, cancellation: GitCancellation? = nil) throws -> TaskMergeResult {
        try checkName(base)
        guard let remote = defaultRemote(among: lines(["remote"])) else {
            return .merged(pushed: false, pushError: nil)
        }
        if let files = try pull(base, from: remote, cancellation: cancellation) {
            return .conflicts(branch: "\(remote)/\(base)", files: files)
        }
        return try send(base, to: remote, cancellation: cancellation)
    }

    private func send(_ base: String, to remote: String, cancellation: GitCancellation?) throws -> TaskMergeResult {
        do {
            try git(["push", remote, base], cancellation: cancellation)
        } catch {
            // Someone pushed in between: take that in and try once more.
            do {
                if let files = try pull(base, from: remote, cancellation: cancellation) {
                    return .conflicts(branch: "\(remote)/\(base)", files: files)
                }
                try git(["push", remote, base], cancellation: cancellation)
            } catch {
                return .merged(pushed: false, pushError: error.localizedDescription)
            }
        }
        return .merged(pushed: true, pushError: nil)
    }

    /// Removes a worktree whose work is all in the base branch. Ignored files
    /// in it, such as build output, go with it.
    public func remove(_ worktree: TaskWorktree) throws {
        try checkName(worktree.branch)
        if let state = state(of: worktree) {
            guard state.uncommitted == 0 else { throw GitError("Worktree còn thay đổi chưa commit.") }
            guard state.ahead == 0 else { throw GitError("Worktree còn commit chưa merge vào \(worktree.base).") }
            try git(["worktree", "remove", worktree.path])
        } else {
            try git(["worktree", "prune"])
        }
        // Refused by git when not merged, and then the branch just stays.
        if let checkout = checkout(of: worktree.base) {
            try? GitRepository(root: checkout).git(["branch", "-d", worktree.branch])
        }
    }

    // MARK: - Helpers

    /// The last commit made on a task's branch, once the base has it. A branch
    /// nothing was committed on is also part of the base, but was never merged.
    private func landedCommit(of worktree: TaskWorktree) -> String? {
        let moves = lines(["log", "--walk-reflogs", "--format=%H %gs", "refs/heads/\(worktree.branch)", "--"])
        guard let made = moves.lazy.map({ $0.split(separator: " ", maxSplits: 1) })
            .first(where: { $0.count == 2 && ($0[1].hasPrefix("commit") || $0[1].hasPrefix("cherry-pick")) })
        else { return nil }
        let commit = String(made[0])
        return isAncestor(commit, of: "refs/heads/\(worktree.base)") ? commit : nil
    }

    /// Nil when merged or already up to date; the files in conflict otherwise.
    private func pull(_ base: String, from remote: String, cancellation: GitCancellation?) throws -> [String]? {
        try git(["fetch", remote], cancellation: cancellation)
        let upstream = "\(remote)/\(base)"
        guard exists("refs/remotes/\(upstream)"), !isAncestor(upstream, of: "HEAD") else { return nil }
        if let files = try conflicts(with: upstream) { return files }
        try join(["--no-edit", upstream], cancellation: cancellation)
        return nil
    }

    /// Asks git what a merge would do, without touching the working tree.
    private func conflicts(with branch: String) throws -> [String]? {
        let output = try GitProcess.run(
            ["merge-tree", "--write-tree", "--name-only", "--no-messages", "HEAD", branch], in: root
        )
        switch output.status {
        case 0: return nil
        case 1: return output.text.split(separator: "\n").dropFirst().map(String.init)
        default: throw failure(output)
        }
    }

    private func join(_ arguments: [String], cancellation: GitCancellation?) throws {
        do {
            try git(["merge"] + arguments, cancellation: cancellation)
        } catch {
            if operation() == .merge { try? git(["merge", "--abort"]) }
            throw error
        }
    }

    private func baseBranch(remote: String?) throws -> String {
        if let remote, let head = lines(["symbolic-ref", "--quiet", "--short", "refs/remotes/\(remote)/HEAD"]).first {
            let name = String(head.dropFirst(remote.count + 1))
            if exists("refs/heads/\(name)") { return name }
        }
        if let name = ["main", "master"].first(where: { exists("refs/heads/\($0)") }) { return name }
        guard let current = lines(["branch", "--show-current"]).first else {
            throw GitError("HEAD đang tách khỏi nhánh, chưa biết merge về đâu.")
        }
        return current
    }

    /// Every checkout of this repository with its branch; the main one first.
    private func checkouts() -> [(path: String, branch: String?)] {
        var found: [(path: String, branch: String?)] = []
        for line in lines(["worktree", "list", "--porcelain"]) {
            if line.hasPrefix("worktree ") {
                found.append((String(line.dropFirst("worktree ".count)), nil))
            } else if line.hasPrefix("branch refs/heads/"), !found.isEmpty {
                found[found.count - 1].branch = String(line.dropFirst("branch refs/heads/".count))
            }
        }
        return found
    }

    private func checkout(of branch: String) -> String? {
        checkouts().first { $0.branch == branch }?.path
    }

    /// A worktree's own root is not where new worktrees go.
    private func mainRoot() -> String {
        checkouts().first?.path ?? root
    }

    private func exists(_ reference: String) -> Bool {
        !lines(["rev-parse", "--verify", "--quiet", reference]).isEmpty
    }

    private func isAncestor(_ commit: String, of other: String) -> Bool {
        (try? git(["merge-base", "--is-ancestor", commit, other])) != nil
    }

    private func count(_ range: String) -> Int {
        lines(["rev-list", "--count", range]).first.flatMap { Int($0) } ?? 0
    }

    /// Kept out of git on this machine only, not in the project's `.gitignore`.
    private func exclude(_ pattern: String) throws {
        guard let common = lines(["rev-parse", "--path-format=absolute", "--git-common-dir"]).first else { return }
        let file = URL(fileURLWithPath: common).appendingPathComponent("info/exclude")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard !text.split(separator: "\n").contains(Substring(pattern)) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let gap = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
        try (text + gap + pattern + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
