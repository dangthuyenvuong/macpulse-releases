import Foundation
import Testing
@testable import MacPulseCore

@Suite("Git parsing")
struct GitParsingTests {
    @Test("reads branch, renames, conflicts and untracked files")
    func status() {
        let porcelain = [
            "# branch.oid 1234", "# branch.head main", "# branch.upstream origin/main",
            "# branch.ab +2 -3", "# stash 1",
            "1 MM N... 100644 100644 100644 a b both sides.txt",
            "2 R. N... 100644 100644 100644 a b R100 new.txt", "old.txt",
            "u UU N... 100644 100644 100644 100644 a b c clash.txt",
            "? dir/fresh.txt",
        ].joined(separator: "\0") + "\0"
        let state = GitWorkingState(porcelain: porcelain)

        #expect(state.branch == "main")
        #expect(state.upstream == "origin/main")
        #expect(state.ahead == 2)
        #expect(state.behind == 3)
        #expect(state.stashCount == 1)
        #expect(state.staged.map(\.path) == ["both sides.txt", "new.txt"])
        #expect(state.staged.last?.originalPath == "old.txt")
        #expect(state.unstaged.map(\.path) == ["both sides.txt", "dir/fresh.txt"])
        #expect(state.conflicts.map(\.path) == ["clash.txt"])
    }

    @Test("numbers the lines of a diff, including lines that look like headers")
    func diff() {
        let diff = GitDiff(unified: """
        diff --git a/a b/a
        --- a/a
        +++ b/a
        @@ -3,2 +3,2 @@ title
         same
        --- removed dashes
        +++ added pluses
        """)

        #expect(diff.lines.map(\.kind) == [.hunk, .context, .removed, .added])
        #expect(diff.lines[2].text == "-- removed dashes")
        #expect(diff.lines[2].oldNumber == 4)
        #expect(diff.lines[3].newNumber == 4)
    }
}

/// Runs real git in temporary repositories.
@Suite("Git repository")
struct GitRepositoryTests {
    @Test("stages, unstages, commits and discards")
    func changes() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repository.root) }
        try write("one\n", to: "a b.txt", in: repository)
        try write("x\n", to: "*.txt", in: repository)

        var state = try repository.snapshot().state
        #expect(state.head == nil)
        #expect(Set(state.unstaged.map(\.path)) == ["a b.txt", "*.txt"])

        // A file named like a pattern must stage only itself.
        try repository.stage(state.unstaged.filter { $0.path == "*.txt" })
        state = try repository.snapshot().state
        #expect(state.staged.map(\.path) == ["*.txt"])

        // Before the first commit there is no HEAD to reset to.
        try repository.unstage(state.staged, hasCommits: false)
        #expect(try repository.snapshot().state.staged.isEmpty)

        try repository.stageAll()
        try repository.commit(message: "first\n\n# kept")
        state = try repository.snapshot().state
        #expect(state.changeCount == 0)
        #expect(try repository.snapshot().history.map(\.subject) == ["first"])

        try write("two\n", to: "a b.txt", in: repository)
        state = try repository.snapshot().state
        let diff = try repository.diff(of: #require(state.unstaged.first))
        #expect(diff.lines.filter { $0.kind == .added }.map(\.text) == ["two"])

        try repository.discard(state.unstaged)
        #expect(try read("a b.txt", in: repository) == "one\n")

        // Unstaging a rename brings both paths out of the index.
        try FileManager.default.moveItem(atPath: repository.root + "/a b.txt", toPath: repository.root + "/c.txt")
        try repository.stageAll()
        state = try repository.snapshot().state
        #expect(state.staged.map(\.kind) == [.renamed])
        try repository.unstage(state.staged, hasCommits: true)
        #expect(try repository.snapshot().state.staged.isEmpty)
    }

    @Test("shows an untracked file and finds the root from a subfolder")
    func untracked() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repository.root) }
        try write("hello\n", to: "sub/new.txt", in: repository)

        #expect(GitRepository.find(from: repository.root + "/sub")?.root == repository.root)
        let change = try #require(try repository.snapshot().state.unstaged.first)
        #expect(try repository.diff(of: change).lines.last?.text == "hello")
    }

    @Test("publishes, pulls diverged work, and reports conflicts")
    func remotes() throws {
        let remote = try makeFolder()
        _ = try GitProcess.run(["init", "--bare", "--initial-branch=main"], in: remote)
        let first = try makeRepository()
        let second = try makeRepository()
        defer {
            for path in [remote, first.root, second.root] { try? FileManager.default.removeItem(atPath: path) }
        }

        try commit("a.txt", "base\n", in: first)
        _ = try GitProcess.run(["remote", "add", "origin", remote], in: first.root)
        #expect(first.defaultRemote(among: ["origin"]) == "origin")
        try first.publish(branch: "main", to: "origin")
        #expect(try first.snapshot().state.upstream == "origin/main")

        _ = try GitProcess.run(["remote", "add", "origin", remote], in: second.root)
        try second.fetch()
        _ = try GitProcess.run(["reset", "--hard", "origin/main"], in: second.root)
        _ = try GitProcess.run(["branch", "--set-upstream-to=origin/main"], in: second.root)

        try commit("a.txt", "from first\n", in: first)
        try first.push()
        try commit("a.txt", "from second\n", in: second)
        #expect(throws: GitError.self) { try second.push() }
        #expect(throws: GitError.self) { try second.pull() }

        var snapshot = try second.snapshot()
        #expect(snapshot.operation == .merge)
        #expect(snapshot.state.conflicts.map(\.path) == ["a.txt"])
        #expect(try !second.diff(of: #require(snapshot.state.conflicts.first)).lines.isEmpty)

        try write("joined\n", to: "a.txt", in: second)
        try second.stage(snapshot.state.conflicts)
        try second.commit(message: "")
        try second.push()
        snapshot = try second.snapshot()
        #expect(snapshot.operation == nil)
        #expect(snapshot.state.ahead == 0)
        #expect(snapshot.state.behind == 0)
    }

    @Test("switches branches and refuses names that look like options")
    func branches() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repository.root) }
        try commit("a.txt", "a\n", in: repository)

        try repository.createBranch("feature/x")
        #expect(try repository.snapshot().state.branch == "feature/x")
        try repository.switchBranch("main")
        #expect(try repository.snapshot().localBranches.sorted() == ["feature/x", "main"])
        #expect(throws: GitError.self) { try repository.switchBranch("--force") }

        try write("b\n", to: "a.txt", in: repository)
        try repository.stash()
        #expect(try repository.snapshot().state.stashCount == 1)
        try repository.popStash()
        #expect(try read("a.txt", in: repository) == "b\n")
    }

    private func makeFolder() throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-git-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    /// Settings of the user running the tests must not change the results.
    private func makeRepository() throws -> GitRepository {
        let path = try makeFolder()
        for arguments in [
            ["init", "--initial-branch=main"],
            ["config", "user.name", "Test"],
            ["config", "user.email", "test@example.com"],
            ["config", "commit.gpgsign", "false"],
            ["config", "core.hooksPath", "/dev/null"],
        ] {
            _ = try GitProcess.run(arguments, in: path)
        }
        return GitRepository(root: path)
    }

    private func write(_ text: String, to name: String, in repository: GitRepository) throws {
        let url = URL(fileURLWithPath: repository.root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ name: String, in repository: GitRepository) throws -> String {
        try String(contentsOfFile: repository.root + "/" + name, encoding: .utf8)
    }

    private func commit(_ name: String, _ text: String, in repository: GitRepository) throws {
        try write(text, to: name, in: repository)
        try repository.stageAll()
        try repository.commit(message: "change \(name)")
    }
}
