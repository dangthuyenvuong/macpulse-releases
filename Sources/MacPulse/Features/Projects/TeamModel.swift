import Foundation
import MacPulseCore
import Observation

/// Project details and members of the open projects.
@MainActor
@Observable
final class TeamModel {
    private(set) var teams: [UUID: ProjectTeam] = [:]
    /// The GitHub user at this computer.
    private(set) var account: ProjectMember?
    private(set) var problems: [UUID: String] = [:]
    /// Why the GitHub account could not be read.
    private(set) var accountProblem: String?

    @ObservationIgnored private var lookup: Task<Result<ProjectMember, any Error>, Never>?
    @ObservationIgnored weak var model: ProjectsViewModel?

    func store(of project: UUID) -> ProjectTeamStore? {
        guard let boards = model?.boardStore(of: project) else { return nil }
        return ProjectTeamStore(root: boards.folder.deletingLastPathComponent().deletingLastPathComponent())
    }

    /// Reads the members again. In a project that already uses `.macpulse`, the
    /// person at this computer is added to them.
    func load(_ project: UUID, retry: Bool = false) async {
        guard let store = store(of: project) else { return }
        let macpulse = store.folder.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: macpulse.path) {
            let account = await currentAccount(retry: retry)
            let root = macpulse.deletingLastPathComponent()
            let info = await Task.detached(priority: .utility) { Self.defaultInfo(root) }.value
            attempt(project) { try store.register(account, project: info) }
        }
        reload(project)
    }

    func reload(_ project: UUID) {
        guard let store = store(of: project) else { return }
        do { teams[project] = try store.load() }
        catch { problems[project] = error.localizedDescription }
    }

    nonisolated private static func defaultInfo(_ root: URL) -> ProjectInfo {
        ProjectInfo(name: root.lastPathComponent, repository: ProjectSyncKey.repository(in: root.path) ?? "")
    }

    /// Asked for once a run, and again only on request.
    private func currentAccount(retry: Bool) async -> ProjectMember? {
        if retry, account == nil { lookup = nil }
        let task = lookup ?? Task.detached(priority: .utility) { Result { try GitHubAccount.current() } }
        lookup = task
        switch await task.value {
        case .success(let found):
            account = found
            accountProblem = nil
        case .failure(let error):
            accountProblem = error.localizedDescription
        }
        return account
    }

    func add(_ login: String, to project: UUID) async -> Bool {
        var login = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if login.hasPrefix("@") { login.removeFirst() }
        guard ProjectMember.isValid(login: login) else {
            problems[project] = "Tên đăng nhập GitHub chỉ gồm chữ, số và dấu gạch nối."
            return false
        }
        let name = login
        let result = await Task.detached(priority: .userInitiated) { Result { try GitHubAccount.user(name) } }.value
        var member = ProjectMember(login: login)
        var note: String?
        switch result {
        case .success(let found): member = found
        case .failure(let error as GitHubAccount.Failure) where error == .notFound:
            problems[project] = error.localizedDescription
            return false
        // Without `gh` the login alone is still a member.
        case .failure(let error): note = "Đã thêm, nhưng chưa lấy được hồ sơ: \(error.localizedDescription)"
        }
        guard edit(project, { try $0.add(member) }) else { return false }
        problems[project] = note
        return true
    }

    func setRole(_ role: String, of login: String, in project: UUID) {
        edit(project) { try $0.setRole(role, of: login) }
    }

    func remove(_ login: String, from project: UUID) {
        edit(project) { try $0.remove(login) }
    }

    func rename(_ name: String, in project: UUID) {
        guard let store = store(of: project) else { return }
        let info = Self.defaultInfo(store.folder.deletingLastPathComponent().deletingLastPathComponent())
        edit(project) { try $0.rename(name, fallback: info) }
    }

    @discardableResult
    private func edit(_ project: UUID, _ change: (ProjectTeamStore) throws -> Void) -> Bool {
        guard let store = store(of: project) else { return false }
        let done = attempt(project) { try change(store) }
        reload(project)
        if done { model?.boardSync.pokeTeam(project: project) }
        return done
    }

    @discardableResult
    private func attempt(_ project: UUID, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            problems[project] = nil
            return true
        } catch {
            problems[project] = error.localizedDescription
            return false
        }
    }
}
