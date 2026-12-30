import AppKit
import MacPulseCore
import Observation

/// Why a task's background run did not start, and what the user can do about it.
enum BackgroundProblem: Equatable {
    case noCLI
    case signedOut(ClaudeCLI)
    /// Claude Code asks about a folder once, in a terminal.
    case untrusted(ClaudeCLI, folder: String)
    case failed(String)

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.noCLI, .noCLI): true
        case (.signedOut(let a), .signedOut(let b)): a.path == b.path
        case (.untrusted(let a, let x), .untrusted(let b, let y)): a.path == b.path && x == y
        case (.failed(let a), .failed(let b)): a == b
        default: false
        }
    }
}

/// `claude auth login`, run here: it opens the browser itself and, when that
/// cannot call back, takes a code the page shows.
@MainActor @Observable
final class ClaudeLogin {
    private(set) var isRunning = false
    private(set) var url: URL?
    private(set) var error: String?
    /// The task it was started from.
    private(set) var task: UUID?

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var output = ""

    func start(_ cli: ClaudeCLI, task: UUID, succeeded: @escaping @MainActor () -> Void) {
        cancel()
        let process = cli.process(["auth", "login"])
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stdout
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.read(text, from: process) }
        }
        process.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus
            Task { @MainActor in self?.end(ended, status: status, succeeded: succeeded) }
        }
        self.task = task
        url = nil
        error = nil
        output = ""
        do {
            try process.run()
        } catch {
            self.error = error.localizedDescription
            return
        }
        // It may be gone by the time the code is typed; that must not raise SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        self.process = process
        input = stdin.fileHandleForWriting
        isRunning = true
    }

    func submit(code: String) {
        let line = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRunning, !line.isEmpty else { return }
        error = nil
        try? input?.write(contentsOf: Data((line + "\n").utf8))
    }

    func cancel() {
        process?.terminate()
        process = nil
        input = nil
        isRunning = false
    }

    private func read(_ text: String, from source: Process) {
        guard source === process else { return }
        output = String((output + text).suffix(4_000))
        url = url ?? ClaudeCLI.signInURL(in: output)
        if text.contains("doesn't look like the full code") {
            error = "Mã chưa đủ. Sao chép cả mã, gồm cả dấu # ở giữa."
        }
    }

    private func end(_ ended: Process, status: Int32, succeeded: () -> Void) {
        guard ended === process else { return }
        process = nil
        input = nil
        isRunning = false
        if status == 0 { return succeeded() }
        error = "Đăng nhập chưa xong. " + (output.split(separator: "\n").last.map(String.init) ?? "")
    }
}

extension ProjectsViewModel {
    /// Starts a task's chat as a background job of Claude Code and links it.
    func runInBackground(
        _ card: WorkCard, board: UUID, project id: UUID, options: BackgroundOptions, inWorktree: Bool
    ) {
        let task = card.id
        guard let project = list.known.first(where: { $0.id == id }),
              let storage = boardStore(of: id),
              let folder = taskChatFolder(.claude, of: project),
              !busyTasks.contains(task) else { return }
        if options.permission == "bypassPermissions", !confirmTask(
            "Chạy nền mà bỏ qua mọi quyền?",
            "AI chạy mọi lệnh và sửa mọi file không hỏi. Nội dung task có thể đến từ người khác (đồng bộ, repo).",
            action: "Vẫn chạy"
        ) { return }
        busyTasks.insert(task)
        backgroundProblems[task] = nil
        let title = card.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        Task {
            defer { busyTasks.remove(task) }
            // Checked before a worktree is made for nothing.
            let ready = await Task.detached { () -> (ClaudeCLI, Bool)? in
                guard let cli = ClaudeCLI.find() else { return nil }
                let status = try? cli.run(["auth", "status"], directory: folder)
                return (cli, ClaudeCLI.isLoggedIn(status?.text ?? "") != false)
            }.value
            guard let (cli, signedIn) = ready else { return backgroundProblems[task] = .noCLI }
            guard signedIn else { return backgroundProblems[task] = .signedOut(cli) }
            var worktree = links(of: id).worktree(of: task)
                .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            if worktree == nil, inWorktree {
                do {
                    let made = try await Task.detached {
                        guard let repository = GitRepository.find(from: folder) else {
                            throw GitError("\(folder) không phải repository git.")
                        }
                        return try repository.addTaskWorktree(title: card.title, task: task)
                    }.value
                    changeLinks(of: id) { $0.setWorktree(made, of: task) }
                    worktree = made
                } catch {
                    return report("Không tạo được worktree", error.localizedDescription)
                }
            }
            let directory = worktree?.path ?? folder
            let arguments = options.arguments(
                name: String(title.prefix(80)),
                prompt: taskPrompt(card, board: board, storage: storage, worktree: worktree)
            )
            // Its mark links the chat even if the id cannot be read back.
            changeLinks(of: id) { $0.expect(task) }
            let started = await Task.detached { () -> (job: String?, session: String?, text: String) in
                do {
                    let output = try cli.run(arguments, directory: directory, timeout: 90)
                    guard output.status == 0, let job = ClaudeCLI.backgroundID(output.text) else {
                        return (nil, nil, output.text)
                    }
                    for _ in 0..<10 {
                        let list = try? cli.run(["agents", "--json", "--all"], directory: directory)
                        if let session = ClaudeCLI.sessionID(ofJob: job, in: list?.text ?? "") {
                            return (job, session, output.text)
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    return (job, nil, output.text)
                } catch {
                    return (nil, nil, error.localizedDescription)
                }
            }.value
            guard started.job != nil else {
                backgroundProblems[task] = started.text.contains("Workspace not trusted")
                    ? .untrusted(cli, folder: directory)
                    : .failed(String(started.text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(600)))
                return
            }
            if project.chatProject(for: .claude) == nil { setChatProject(folder, app: .claude, for: id) }
            changeLinks(of: id) {
                if let session = started.session, UUID(uuidString: session) != nil {
                    $0.link(TaskChat(app: .claude, id: session), to: task)
                }
                $0.setAssignment(nil, of: task)
            }
            if let session = started.session { nameTaskChats([session: task], cards: [card]) }
            startTasks([task], in: id)
        }
    }

    func signInClaude(_ cli: ClaudeCLI, task: UUID) {
        claudeLogin.start(cli, task: task) { [weak self] in
            guard let self else { return }
            backgroundProblems = backgroundProblems.filter {
                if case .signedOut = $0.value { false } else { true }
            }
        }
    }

    /// Opens a terminal in the folder, where Claude Code asks whether to trust it.
    func trustFolder(_ folder: String, cli: ClaudeCLI, task: UUID, project id: UUID) {
        guard let project = list.known.first(where: { $0.id == id }) else { return }
        backgroundProblems[task] = nil
        WorkCardWindow.close(ifFor: id)
        NSApp.windows.first { $0.canBecomeMain && $0.isVisible }?.makeKeyAndOrderFront(nil)
        select(id)
        newTerminal(in: project, directory: folder)
        terminals(for: id).active?.run(cli.commandLine([]))
    }

    /// The desktop app will not resume a chat a background job still holds. One
    /// at work is shown live through Remote Control, which leaves it running; a
    /// finished one is stopped, to be resumed in the app.
    func releaseBackgroundChat(_ sessionID: String) async -> Bool {
        guard let job = await claude.backgroundJob(of: sessionID) else { return true }
        let isUnfinished = job.isBusy || job.isWaiting
        if isUnfinished, let url = job.liveURL, NSWorkspace.shared.open(url) {
            if docksChat { ClaudeDock.shared.placeWhenReady() }
            return false
        }
        if isUnfinished, !confirmTask(
            job.isWaiting ? "AI đang chờ trả lời ở chế độ nền" : "AI đang chạy nền trên chat này",
            "Muốn mở trong app Claude thì phải dừng phiên chạy nền. Nội dung chat được giữ, "
                + "nhưng việc đang làm dở sẽ dừng; bạn nhắn tiếp trong app để AI làm tiếp.",
            action: "Dừng và mở trong app"
        ) { return false }
        let stopped = await Task.detached {
            (try? ClaudeCLI.find()?.run(["stop", job.id]))?.status == 0
        }.value
        for _ in 0..<20 where stopped {
            if await claude.backgroundJob(of: sessionID) == nil { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        report("Chưa mở được chat", "Không dừng được phiên chạy nền \(job.id).")
        return false
    }
}
