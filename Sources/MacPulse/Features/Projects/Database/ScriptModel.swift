import AppKit
import MacPulseCore
import MacPulseDatabase
import Observation

/// The SQL scripts of all projects and what running them returned. Text is
/// written to its file as it is typed.
@MainActor
@Observable
final class ScriptModel {
    struct Run {
        var isRunning = false
        /// What the last run did, in a line.
        var summary: String?
    }

    private(set) var errorMessage: String?
    private(set) var files: [UUID: [URL]] = [:]
    private var active: [UUID: URL] = [:]
    private var texts: [URL: String] = [:]
    var runs: [URL: Run] = [:]

    @ObservationIgnored private var tasks: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    private func store(_ project: UUID) -> ScriptStore {
        ScriptStore(folder: folder.appendingPathComponent(project.uuidString))
    }

    /// Lists the project's scripts, starting with one.
    func prepare(_ project: UUID) {
        let store = store(project)
        files[project] = store.list()
        if files[project]?.isEmpty == true { create(in: project) }
    }

    func activeFile(of project: UUID) -> URL? {
        let list = files[project] ?? []
        return active[project].flatMap { list.contains($0) ? $0 : nil } ?? list.first
    }

    func select(_ url: URL, in project: UUID) {
        active[project] = url
    }

    /// Nil when the file cannot be shown, and must then not be written.
    func text(_ url: URL, in project: UUID) -> String? {
        texts[url] ?? store(project).read(url)
    }

    func edit(_ url: URL, in project: UUID, text: String) {
        texts[url] = text
        attempt("Không lưu được script") { try store(project).write(text, to: url) }
    }

    func create(in project: UUID) {
        attempt("Không tạo được script") {
            let url = try store(project).create()
            files[project] = store(project).list()
            active[project] = url
        }
    }

    func rename(_ url: URL, to name: String, in project: UUID) {
        attempt("Không đổi được tên") {
            let target = try store(project).rename(url, to: name)
            guard target != url else { return }
            texts[target] = texts.removeValue(forKey: url)
            runs[target] = runs.removeValue(forKey: url)
            tasks[target] = tasks.removeValue(forKey: url)
            files[project] = store(project).list()
            if active[project] == url { active[project] = target }
        }
    }

    func trash(_ url: URL, in project: UUID) {
        attempt("Không xóa được script") {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            stop(url)
            texts[url] = nil
            runs[url] = nil
            files[project] = store(project).list()
        }
    }

    /// The scripts of a removed project go to the Trash.
    func removeAll(of project: UUID) {
        let folder = store(project).folder
        for url in files.removeValue(forKey: project) ?? store(project).list() {
            stop(url)
            texts[url] = nil
            runs[url] = nil
        }
        try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
    }

    /// Runs a script; `url` names the run, so it can be stopped.
    func run(
        _ url: URL, script: String, connection: DatabaseConnection, password: String?,
        database: String, finished: @escaping @MainActor (Result<[StatementResult], Error>) -> Void
    ) {
        tasks[url]?.cancel()
        runs[url] = Run(isRunning: true)
        tasks[url] = Task {
            let outcome: Result<[StatementResult], Error>
            do {
                outcome = .success(try await PostgresBrowser.run(
                    connection, password: password, database: database, script: script
                ))
            } catch {
                outcome = .failure(error)
            }
            // A stopped or replaced run keeps what `stop` or the newer one set.
            guard !Task.isCancelled else { return }
            runs[url] = Run(summary: Self.summary(outcome))
            finished(outcome)
        }
    }

    private static func summary(_ outcome: Result<[StatementResult], Error>) -> String {
        guard case .success(let results) = outcome else { return "Không chạy được" }
        guard let last = results.last else { return "Không có câu lệnh nào" }
        if last.error != nil { return "Lỗi ở câu lệnh \(results.count)" }
        let count = last.count.map { ": \($0) dòng" } ?? ""
        let done = results.count > 1 ? "Đã chạy \(results.count) câu lệnh · " : ""
        return done + (last.command == "SELECT" ? "SELECT: \(last.rows.count) dòng" : last.command + count)
    }

    func stop(_ url: URL) {
        tasks.removeValue(forKey: url)?.cancel()
        if runs[url]?.isRunning == true {
            runs[url] = Run(summary: "Đã dừng; câu lệnh đã gửi vẫn có thể hoàn tất trên server")
        }
    }

    private func attempt(_ what: String, _ work: () throws -> Void) {
        do {
            try work()
            errorMessage = nil
        } catch {
            errorMessage = "\(what): \(error.localizedDescription)"
        }
    }
}
