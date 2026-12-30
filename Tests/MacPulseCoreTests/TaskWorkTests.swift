import Foundation
import Testing
@testable import MacPulseCore

@Suite("Tasks handed to an AI chat")
struct TaskWorkTests {
    @Test("The prompt is recognised again and keeps a title to one line")
    func prompt() throws {
        var card = WorkCard(columnID: UUID())
        card.title = "/clear\n\nđăng   nhập"
        let text = TaskPrompt.text(for: card, taskFile: "/w/a b/t.json", rules: "/w/AGENTS.md")
        #expect(text.hasPrefix(#"Làm task "/clear đăng nhập"."#))
        #expect(TaskPrompt.taskID(in: text) == card.id)
        #expect(text.contains(TaskPrompt.planRule))
        #expect(FeatureReviewPrompt.text(file: "/p/tinh-nang.md").contains("/p/tinh-nang.md"))
        var featured = card
        featured.features = ["Thông báo\nkhi xong"]
        let asked = TaskPrompt.text(for: featured, taskFile: "/t.json", rules: "/AGENTS.md")
        #expect(asked.contains("Tính năng của task: Thông báo khi xong"))
        #expect(TaskPrompt.taskID(in: "[macpulse-task:nope]") == nil)
        #expect(TaskPrompt.taskID(in: "hello") == nil)

        let url = try #require(ChatApp.claude.newChatURL(folder: "/w/a b", prompt: "a&b=c\n+d"))
        #expect(url.absoluteString == "claude://code/new?folder=/w/a%20b&q=a%26b%3Dc%0A%2Bd")
        #expect(ChatApp.codex.newChatURL(folder: "/w", prompt: "x")?.absoluteString
            == "codex://threads/new?path=/w&prompt=x")
    }

    @Test("Only a task handed over is linked, and an unlinked chat stays off")
    func links() throws {
        let task = UUID(), other = UUID()
        let chat = TaskChat(app: .claude, id: UUID().uuidString)
        var links = TaskLinks()
        let unasked = links.adopt(chat, to: task)
        links.expect(task)
        let first = links.adopt(chat, to: task), again = links.adopt(chat, to: task)
        links.unlink(chat)
        let afterUnlink = links.adopt(chat, to: task)
        #expect([unasked, first, again, afterUnlink] == [false, true, false, false])
        links.link(chat, to: task)
        links.link(chat, to: other)
        #expect(links.chats(of: task).isEmpty)
        #expect(links.task(of: chat) == other)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-links-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = TaskLinks.file(projectsFile: root.appendingPathComponent("projects.json"), project: UUID())
        #expect(try TaskLinks.load(file) == TaskLinks())
        try links.save(file)
        #expect(try TaskLinks.load(file) == links)
    }

    @Test("A chosen AI is kept until it is run or taken off")
    func assignment() throws {
        let task = UUID()
        var links = TaskLinks()
        links.setAssignment(TaskAssignment(app: .codex, inWorktree: true), of: task)
        let saved = try JSONDecoder().decode(TaskLinks.self, from: JSONEncoder().encode(links))
        #expect(saved.assignment(of: task)?.chatApp == .codex)
        #expect(saved.assignment(of: task)?.inWorktree == true)
        links.setAssignment(nil, of: task)
        #expect(links == TaskLinks())
    }

    @Test("Starting a task moves it out of the to-do column only")
    func start() {
        var board = WorkBoard("B")
        let todo = board.columns[0].id, doing = board.columns[1].id, done = board.columns[2].id
        let card = WorkCard(columnID: todo), finished = WorkCard(columnID: done)
        board.cards = [card, finished]
        board.start(card.id)
        board.start(finished.id)
        #expect(board.cards.first { $0.id == card.id }?.columnID == doing)
        #expect(board.cards.first { $0.id == finished.id }?.columnID == done)
    }

    @Test("Only tasks waiting for a check are offered for a commit")
    func commitTargets() {
        var board = WorkBoard("B")
        board.columns.insert(WorkBoard.Column("Kiểm tra lại"), at: 2)
        let cards = board.columns.map { WorkCard(columnID: $0.id) }
        var archived = WorkCard(columnID: board.columns[2].id)
        archived.archived = Date()
        board.cards = cards + [archived]
        #expect(board.commitTargets.map(\.id) == [cards[2].id])
        #expect(board.namedCards.map(\.id) == cards.map(\.id))
    }

    @Test("A committed task goes to the column that finishes cards")
    func finish() {
        var board = WorkBoard("B")
        let todo = board.columns[0].id, done = board.columns[2].id
        var card = WorkCard(columnID: todo)
        card.notes = "- [ ] a"
        var archived = WorkCard(columnID: todo)
        archived.archived = Date()
        board.cards = [card, archived]
        board.finish(card.id)
        board.finish(archived.id)
        #expect(board.cards.first { $0.id == card.id }?.columnID == done)
        #expect(board.cards.first { $0.id == card.id }?.percent == 100)
        #expect(board.cards.first { $0.id == archived.id }?.columnID == todo)

        board.columns.removeLast()
        let other = WorkCard(columnID: todo)
        board.cards.append(other)
        board.finish(other.id)
        #expect(board.cards.first { $0.id == other.id }?.columnID == todo)
    }

    @Test("A commit made for a task is found again, amended or on another branch")
    func commits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-task-git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func git(_ arguments: String...) throws {
            #expect(try GitProcess.run(arguments, in: root.path).status == 0)
        }
        try git("init", "--initial-branch=main")
        try git("config", "user.name", "T")
        try git("config", "user.email", "t@example.com")
        try git("config", "commit.gpgsign", "false")
        try git("config", "core.hooksPath", "/dev/null")
        let repository = GitRepository(root: root.path), task = UUID(), second = UUID()
        #expect(repository.commits(task: task).isEmpty)
        func change(_ text: String) throws {
            try Data(text.utf8).write(to: root.appendingPathComponent("a.txt"))
            try repository.stageAll()
        }
        try change("1")
        try repository.commit(message: "other")
        try git("switch", "--create", "side")
        try change("2")
        try repository.commit(message: "for the task", tasks: [task, second])
        try repository.commit(message: "", amend: true, tasks: [task, second])
        try git("switch", "main")
        #expect(repository.commits(task: task).map(\.subject) == ["for the task"])
        #expect(repository.commits(task: second).map(\.subject) == ["for the task"])
        #expect(repository.commits(task: UUID()).isEmpty)
        let message = try GitProcess.run(["log", "-1", "--format=%B", "side"], in: root.path).text
        let split = TaskCommitMessage.split(message.trimmingCharacters(in: .newlines))
        #expect(split.text == "for the task")
        #expect(split.tasks == [task, second])
        for id in [task, second] {
            #expect(message.components(separatedBy: TaskPrompt.trailer(id)).count == 2)
        }
    }

    @Test("Commits not pushed are undone back to the one picked, keeping changes staged")
    func undo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-undo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func git(_ arguments: String...) throws {
            #expect(try GitProcess.run(arguments, in: root.path).status == 0)
        }
        try git("init", "--initial-branch=main")
        try git("config", "user.name", "T")
        try git("config", "user.email", "t@example.com")
        try git("config", "commit.gpgsign", "false")
        try git("config", "core.hooksPath", "/dev/null")
        let repository = GitRepository(root: root.path)
        for name in ["one", "two\n\n- list", "three"] {
            try Data(name.utf8).write(to: root.appendingPathComponent("\(name.prefix(3)).txt"))
            try repository.stageAll()
            try repository.commit(message: name)
        }
        let history = try repository.snapshot().history
        #expect(throws: GitError.self) { try repository.undoCommits(from: history[2].id) }
        #expect(try repository.undoCommits(from: history[1].id) == "two\n\n- list")
        let after = try repository.snapshot()
        #expect(after.history.map(\.subject) == ["one"])
        #expect(after.state.staged.count == 2)
    }

    @Test("The picked tasks are listed in the message, around what the user wrote")
    func message() {
        let update = TaskCommitMessage.update
        #expect(update("", [], ["A"]) == "- A")
        #expect(update("- A", ["A"], ["A", "B"]) == "- A\n- B")
        #expect(update("Sửa lỗi", [], ["A"]) == "Sửa lỗi\n\n- A")
        #expect(update("Đầu\n\n- A\n- B\n\nCuối", ["A", "B"], ["B"]) == "Đầu\n\n- B\n\nCuối")
        #expect(update("Đầu\n\n- A", ["A"], []) == "Đầu")
        #expect(update("- A", ["A"], []) == "")
    }

    @Test("Claude's first message names the task")
    func claudeMark() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mp-mark-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("projects/-w")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let card = WorkCard(columnID: UUID()), session = UUID().uuidString.lowercased()
        let text = TaskPrompt.text(for: card, taskFile: "/w/t.json", rules: "/w/AGENTS.md")
        let line = try JSONSerialization.data(withJSONObject: ["type": "user", "cwd": "/w", "message": ["content": text]])
        try line.write(to: folder.appendingPathComponent("\(session).jsonl"))
        let catalog = ClaudeCatalog(
            transcripts: root.appendingPathComponent("projects"), desktop: root.appendingPathComponent("desktop"),
            live: root.appendingPathComponent("sessions")
        )
        #expect(await catalog.taskChats() == [session: card.id])
    }
}

@Test func taskMadeFromAChatStartsInHand() throws {
    var board = WorkBoard("Công việc")
    let first = board.addTaskInHand(title: "  Sửa lỗi\n đăng nhập ")
    let card = try #require(first)
    #expect(card.title == "Sửa lỗi đăng nhập")
    #expect(card.columnID == board.columns[1].id)
    #expect(board.cards == [card])

    board.columns = [WorkBoard.Column("Hoàn thành"), WorkBoard.Column("Việc")]
    let second = board.addTaskInHand(title: "Khác")
    let other = try #require(second)
    #expect(other.columnID == board.columns[1].id)
}

@Test func firstMessageKeepsOnlyWhatTheUserWrote() {
    let text = FirstMessage.text(of: [
        "<system-reminder>\nx\n</system-reminder>",
        "<pasted_content id=\"1\">\nSửa lỗi đăng nhập\n</pasted_content id=\"1\">",
    ])
    #expect(text == "Sửa lỗi đăng nhập")
    #expect(FirstMessage.text(of: ["<command-name>/clear</command-name>"]) == nil)
}

@Test func chatsOfADeletedTaskAreFreeAgain() {
    var links = TaskLinks()
    let task = UUID(), other = UUID()
    let chat = TaskChat(app: .claude, id: "a")
    links.expect(task)
    links.link(chat, to: task)
    links.forget(task)
    #expect(links.chats(of: task).isEmpty)
    let readopted = links.adopt(chat, to: task)
    #expect(!readopted)
    links.link(chat, to: other)
    #expect(links.task(of: chat) == other)
}
