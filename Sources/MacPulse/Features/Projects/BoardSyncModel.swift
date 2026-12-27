import Foundation
import MacPulseCore
import Observation

/// Keeps every linked board of the open projects in step with space-erp, whether
/// or not the board is on screen.
@MainActor
@Observable
final class BoardSyncModel {
    enum Status: Equatable {
        case syncing
        case synced(Date)
        case offline
        /// A link that came with the project to an unusual server: asked first.
        case needsConsent(host: String)
        case failed(String)

        var text: String {
            switch self {
            case .syncing: "Đang đồng bộ…"
            case .synced(let date): "Đã đồng bộ lúc \(date.formatted(date: .omitted, time: .shortened))"
            case .offline: "Ngoại tuyến, sẽ đồng bộ khi có mạng"
            case .needsConsent(let host): "Chưa bật đồng bộ với \(host)"
            case .failed(let message): message
            }
        }

        var icon: String {
            switch self {
            case .syncing: "arrow.triangle.2.circlepath"
            case .synced: "checkmark.icloud"
            case .offline: "icloud.slash"
            case .needsConsent, .failed: "exclamationmark.icloud"
            }
        }

        var needsAttention: Bool {
            switch self {
            case .needsConsent, .failed: true
            case .syncing, .synced, .offline: false
            }
        }
    }

    /// By board id; a board that is not linked has none.
    private(set) var statuses: [UUID: Status] = [:]

    private struct Target: Equatable {
        var project: UUID
        var store: WorkBoardStore
        var link: BoardLink
    }

    private struct Worker {
        var target: Target
        var task: Task<Void, Never>
    }

    @ObservationIgnored private var workers: [UUID: Worker] = [:]
    /// Boards with a change to send or to fetch.
    @ObservationIgnored private var dirty: Set<UUID> = []
    @ObservationIgnored private var consented: Set<UUID> = []
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private weak var model: ProjectsViewModel?

    func start(_ model: ProjectsViewModel) {
        guard watcher == nil else { return }
        self.model = model
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.watch()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        #if DEBUG
        linkFromEnvironment()
        #endif
    }

    #if DEBUG
    private func linkFromEnvironment() {
        let environment = ProcessInfo.processInfo.environment
        guard let code = environment["MACPULSE_BOARD_LINK"],
              let server = environment["MACPULSE_BOARD_SERVER"].flatMap(URL.init(string:)),
              let project = model?.selectedProject?.id else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            do {
                try await link(code: code, server: server, project: project)
                AppStateController.shared.state.syncServer = server
                print("board linked")
            } catch {
                print("board link failed: \(error.localizedDescription)")
            }
        }
    }
    #endif

    func isLinked(_ board: UUID) -> Bool { statuses[board] != nil }

    /// Something changed here; `nil` for any board.
    func poke(_ board: UUID? = nil) {
        if let board { dirty.insert(board) } else { dirty.formUnion(workers.keys) }
    }

    func allow(_ board: UUID) {
        consented.insert(board)
        stop(board)
        watch()
    }

    /// Looks for boards that became linked or stopped being, also by git.
    func watch() {
        guard let model else { return }
        var found: [UUID: Target] = [:]
        for project in model.projects {
            guard let store = model.boardStore(of: project.id) else { continue }
            for board in store.linkedBoards() where found[board] == nil {
                if let link = store.link(board: board) {
                    found[board] = Target(project: project.id, store: store, link: link)
                }
            }
        }
        for (board, worker) in workers where found[board] != worker.target { stop(board) }
        for (board, target) in found where workers[board] == nil {
            guard target.link.isDefaultServer || consented.contains(board)
                    || target.store.hasSynced(board: board, link: target.link) else {
                statuses[board] = .needsConsent(host: target.link.server.host() ?? target.link.server.absoluteString)
                continue
            }
            workers[board] = Worker(target: target, task: Task { [weak self] in await self?.run(board, target) })
        }
        for board in statuses.keys where found[board] == nil { statuses[board] = nil }
    }

    private func stop(_ board: UUID) {
        workers.removeValue(forKey: board)?.task.cancel()
        statuses[board] = nil
    }

    private func run(_ board: UUID, _ target: Target) async {
        let client: SyncClient
        do {
            client = try SyncClient(link: target.link)
        } catch {
            statuses[board] = .failed(error.localizedDescription)
            return
        }
        statuses[board] = .syncing
        dirty.insert(board)

        let changed: @Sendable () async -> Void = { [weak self] in await self?.poke(board) }
        let live = Task {
            while !Task.isCancelled {
                try? await client.listen(changed: changed)
                try? await Task.sleep(for: .seconds(10))
            }
        }
        defer { live.cancel() }

        let sync = BoardSync(store: target.store, board: board, link: target.link, server: client)
        var waited = 0
        while !Task.isCancelled {
            // Changes made outside the app are only found by looking.
            if dirty.contains(board) || waited >= 30 {
                // Edits arrive one keystroke at a time.
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                dirty.remove(board)
                waited = 0
                do {
                    let outcome = try await sync.run()
                    if Task.isCancelled { return }
                    statuses[board] = outcome.problems.isEmpty
                        ? .synced(Date()) : .failed("Chưa gửi được: \(outcome.problems.joined(separator: "; "))")
                    if outcome.changedLocally { model?.boardsChanged(of: target.project) }
                } catch SyncError.unreachable {
                    statuses[board] = .offline
                } catch SyncError.unauthorized {
                    statuses[board] = .failed("Khóa liên kết không còn hiệu lực. Hủy liên kết rồi liên kết lại.")
                    return
                } catch is CancellationError {
                    return
                } catch {
                    statuses[board] = .failed(error.localizedDescription)
                }
            }
            try? await Task.sleep(for: .seconds(1))
            waited += 1
        }
    }

    // MARK: - Linking

    /// Trades a code for a key and adds the board it opens to the project.
    func link(code: String, server: URL, project: UUID) async throws {
        guard let model, let store = model.boardStore(of: project) else { throw CocoaError(.fileNoSuchFile) }
        let name = Host.current().localizedName ?? "MacPulse"
        let link = try await SyncClient.exchange(code: code, server: server, name: name)
        let board = SyncID.local(link.boardID)
        _ = try store.addLinkedBoard(link, fallback: model.loadedBoards(of: project) ?? WorkBoards())
        consented.insert(board)
        model.boardsChanged(of: project)
        watch()
    }

    func unlink(_ board: UUID, project: UUID) async {
        guard let model, let store = model.boardStore(of: project), let link = store.link(board: board) else { return }
        stop(board)
        // Unlinking works offline too; the key can still be revoked on the web.
        try? await SyncClient(link: link).revoke()
        do {
            try store.removeLink(board: board)
        } catch {
            model.errorMessage = "Không hủy được liên kết: \(error.localizedDescription)"
        }
        model.boardsChanged(of: project)
        watch()
    }
}
