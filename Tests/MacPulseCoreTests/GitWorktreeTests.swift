import Foundation
import Testing
@testable import MacPulseCore

/// Real git: a repository with a bare remote beside it.
@Suite("Task worktrees")
struct GitWorktreeTests {
    @Test("A task is merged into the latest main and pushed")
    func merge() throws {
        let (repository, other, root) = try makeRepositories()
        defer { try? FileManager.default.removeItem(at: root) }
        let task = UUID()
        let worktree = try repository.addTaskWorktree(title: "Đăng nhập / OAuth", task: task)
        #expect(worktree.branch == "task/dang-nhap-oauth-\(task.uuidString.prefix(4).lowercased())")
        #expect(worktree.base == "main")
        #expect(TaskWorktree.isTaskWorktree(worktree.path))
        #expect(try repository.snapshot().state.changeCount == 0)
        #expect(throws: GitError.self) { try repository.merge(worktree) }
        #expect(repository.state(of: worktree)?.merged == false)

        let inTask = GitRepository(root: worktree.path)
        try write("task\n", to: "task.txt", in: inTask)
        #expect(throws: GitError.self) { try repository.merge(worktree) }
        try inTask.stageAll()
        try inTask.commit(message: "task")
        #expect(throws: GitError.self) { try repository.remove(worktree) }
        #expect(repository.state(of: worktree)?.merged == false)

        // Someone else pushes meanwhile.
        try write("theirs\n", to: "theirs.txt", in: other)
        try other.stageAll()
        try other.commit(message: "theirs")
        try other.push()

        #expect(try repository.merge(worktree) == .merged(pushed: true, pushError: nil))
        #expect(repository.state(of: worktree)?.merged == true)
        #expect(repository.state(of: worktree)?.unpushed == false)
        try other.pull()
        #expect(FileManager.default.fileExists(atPath: other.root + "/task.txt"))

        try repository.remove(worktree)
        #expect(!FileManager.default.fileExists(atPath: worktree.path))
        #expect(try !repository.snapshot().localBranches.contains(worktree.branch))
    }

    @Test("A branch merged by hand counts as merged, and still needs the push")
    func mergedByHand() throws {
        let (repository, _, root) = try makeRepositories()
        defer { try? FileManager.default.removeItem(at: root) }
        let worktree = try repository.addTaskWorktree(title: "a", task: UUID())
        let inTask = GitRepository(root: worktree.path)
        try write("task\n", to: "task.txt", in: inTask)
        try inTask.stageAll()
        try inTask.commit(message: "task")
        _ = try GitProcess.run(["merge", "--ff-only", worktree.branch], in: repository.root)
        #expect(repository.state(of: worktree)?.merged == true)
        #expect(repository.state(of: worktree)?.unpushed == true)
        #expect(try repository.merge(worktree) == .merged(pushed: true, pushError: nil))
        #expect(repository.state(of: worktree)?.unpushed == false)
    }

    @Test("A conflict stops the merge and leaves main as it was")
    func conflict() throws {
        let (repository, _, root) = try makeRepositories()
        defer { try? FileManager.default.removeItem(at: root) }
        let worktree = try repository.addTaskWorktree(title: "a", task: UUID())
        for (folder, text) in [(worktree.path, "task\n"), (repository.root, "main\n")] {
            let checkout = GitRepository(root: folder)
            try write(text, to: "a.txt", in: checkout)
            try checkout.stageAll()
            try checkout.commit(message: text)
        }
        let head = try repository.snapshot().state.head
        #expect(try repository.merge(worktree) == .conflicts(branch: worktree.branch, files: ["a.txt"]))
        let state = try repository.snapshot()
        #expect(state.state.head == head)
        #expect(state.operation == nil)
        #expect(state.state.changeCount == 0)
    }

    @Test("A commit on main is pushed after taking in the remote's")
    func pushBase() throws {
        let (repository, other, root) = try makeRepositories()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try repository.checkedOutBase() == ("main", true))
        try write("theirs\n", to: "theirs.txt", in: other)
        try other.stageAll()
        try other.commit(message: "theirs")
        try other.push()
        try write("mine\n", to: "mine.txt", in: repository)
        try repository.stageAll()
        try repository.commit(message: "mine")
        #expect(try repository.pushBase("main") == .merged(pushed: true, pushError: nil))
        try other.pull()
        #expect(FileManager.default.fileExists(atPath: other.root + "/mine.txt"))

        try repository.createBranch("feature")
        #expect(try repository.checkedOutBase() == ("main", false))
    }

    @Test("A conflict with the remote stops the push and keeps the commit")
    func pushBaseConflict() throws {
        let (repository, other, root) = try makeRepositories()
        defer { try? FileManager.default.removeItem(at: root) }
        for (checkout, text) in [(other, "theirs\n"), (repository, "mine\n")] {
            try write(text, to: "a.txt", in: checkout)
            try checkout.stageAll()
            try checkout.commit(message: text)
        }
        try other.push()
        let head = try repository.snapshot().state.head
        #expect(try repository.pushBase("main") == .conflicts(branch: "origin/main", files: ["a.txt"]))
        let after = try repository.snapshot()
        #expect(after.state.head == head)
        #expect(after.operation == nil)
        #expect(after.state.changeCount == 0)
    }

    private func makeRepositories() throws -> (GitRepository, GitRepository, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mp-worktree-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try GitProcess.run(["init", "--bare", "--initial-branch=main", "remote.git"], in: root.path)
        var clones: [GitRepository] = []
        for name in ["mine", "theirs"] {
            _ = try GitProcess.run(["clone", "remote.git", name], in: root.path)
            let clone = GitRepository(root: root.appendingPathComponent(name).path)
            for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"),
                                 ("commit.gpgsign", "false"), ("core.hooksPath", "/dev/null")] {
                _ = try GitProcess.run(["config", key, value], in: clone.root)
            }
            if clones.isEmpty {
                _ = try GitProcess.run(["switch", "-c", "main"], in: clone.root)
                try write("one\n", to: "a.txt", in: clone)
                try clone.stageAll()
                try clone.commit(message: "first")
                try clone.publish(branch: "main", to: "origin")
            }
            clones.append(clone)
        }
        return (clones[0], clones[1], root)
    }

    private func write(_ text: String, to name: String, in repository: GitRepository) throws {
        try text.write(toFile: repository.root + "/" + name, atomically: true, encoding: .utf8)
    }
}
