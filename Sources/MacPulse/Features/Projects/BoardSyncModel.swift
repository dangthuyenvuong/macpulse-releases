import Foundation
import MacPulseCore
import Observation

/// Discovers and syncs MacPulse boards using the first workspace folder's origin.
@MainActor
@Observable
final class BoardSyncModel {
    enum Status: Equatable {
        case syncing, synced(Date), offline, failed(String)

        var text: String {
            switch self {
            case .syncing: "Đang đồng bộ…"
            case .synced(let date): "Đã đồng bộ lúc \(date.formatted(date: .omitted, time: .shortened))"
            case .offline: "Ngoại tuyến, sẽ đồng bộ khi có mạng"
            case .failed(let message): message
            }
        }

        var icon: String {
            switch self {
            case .syncing: "arrow.triangle.2.circlepath"
            case .synced: "checkmark.icloud"
            case .offline: "icloud.slash"
            case .failed: "exclamationmark.icloud"
            }
        }

        var needsAttention: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    private(set) var statuses: [UUID: Status] = [:]
    private(set) var projectStatuses: [UUID: Status] = [:]
    @MainActor
    private final class Session {
        let store: WorkBoardStore
        let observer = UUID()
        let (requests, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        var initialRequested = false
        var full = false
        var team = false
        var boards = Set<UUID>()
        var worker: Task<Void, Never>?
        var events: Task<Void, Never>?

        init(store: WorkBoardStore) { self.store = store }

        func request() {
            initialRequested = true
            full = true
            wake.yield()
        }

        func request(_ ids: Set<UUID>) {
            guard !ids.isEmpty else { return }
            boards.formUnion(ids)
            if initialRequested { wake.yield() }
        }

        func requestTeam() {
            team = true
            if initialRequested { wake.yield() }
        }

        func stop() {
            worker?.cancel()
            events?.cancel()
            wake.finish()
        }
    }

    @ObservationIgnored private var sessions: [UUID: Session] = [:]
    @ObservationIgnored private weak var model: ProjectsViewModel?

    private var server: URL {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["MACPULSE_BOARD_SERVER"],
           ProcessInfo.processInfo.environment["MACPULSE_PROJECTS_FILE"] != nil,
           let url = URL(string: raw), BoardLink.allows(url) { return url }
        #endif
        return BoardLink.defaultServer
    }

    func start(_ model: ProjectsViewModel, project: UUID) {
        guard let store = model.boardStore(of: project) else {
            stop(project)
            return
        }
        if sessions[project]?.store == store { return }
        stop(project)
        self.model = model
        let session = Session(store: store)
        sessions[project] = session
        session.worker = Task { [weak self, weak session] in
            guard let session, !Task.isCancelled else { return }
            do {
                try store.retireERPLinks()
            } catch {
                self?.projectStatuses[project] = .failed(error.localizedDescription)
                return
            }
            let root = store.folder.deletingLastPathComponent().deletingLastPathComponent().path
            let key = await Task.detached(priority: .utility) { ProjectSyncKey.read(in: root) }.value
            guard !Task.isCancelled else { return }
            guard let key, let catalog = self?.client(projectKey: key, session: session) else {
                self?.stop(project)
                return
            }
            self?.observe(catalog, session: session)
            for await _ in session.requests {
                guard let self, !Task.isCancelled else { return }
                let full = session.full
                let boards = session.boards
                session.full = false
                let team = session.team || full
                session.team = false
                session.boards.removeAll()
                do {
                    try check(project, store)
                    if full {
                        try await syncProject(project, session: session, key: key, catalog: catalog, pending: boards)
                    } else {
                        for id in boards { try await syncBoard(id, project: project, session: session, key: key) }
                    }
                    if team { try await syncTeam(project, session: session, catalog: catalog) }
                    projectStatuses[project] = .synced(Date())
                } catch is CancellationError {
                    return
                } catch SyncError.unreachable {
                    projectStatuses[project] = .offline
                    for id in boards { statuses[id] = .offline }
                    if full { session.request() }
                    if team { session.requestTeam() }
                    session.request(boards)
                    try? await Task.sleep(for: .seconds(5))
                } catch {
                    projectStatuses[project] = .failed(error.localizedDescription)
                }
            }
        }
    }

    func stop(_ project: UUID) {
        sessions.removeValue(forKey: project)?.stop()
        projectStatuses[project] = nil
    }

    func poke(project: UUID, boards: Set<UUID>) {
        sessions[project]?.request(boards)
    }

    func pokeTeam(project: UUID) {
        sessions[project]?.requestTeam()
    }

    private func syncTeam(_ project: UUID, session: Session, catalog: SyncClient) async throws {
        guard let model else { return }
        try check(project, session.store)
        await model.team.load(project)
        guard let store = model.team.store(of: project) else { return }
        let local = try store.load()
        let remote: ProjectTeam
        do {
            remote = try await catalog.team(local)
        } catch SyncError.notFound {
            // Older servers keep boards only.
            return
        }
        try check(project, session.store)
        if try store.merge(remote) { model.team.reload(project) }
    }

    private func observe(_ catalog: SyncClient, session: Session) {
        session.events = Task { [weak session] in
            while !Task.isCancelled {
                let delay: Int
                do {
                    try await catalog.observeChanges { [weak session] change in
                        await MainActor.run {
                            switch change {
                            case .ready: session?.request()
                            case .board(let id): session?.request([id])
                            case .team: session?.requestTeam()
                            }
                        }
                    }
                    delay = 2
                } catch SyncError.notFound {
                    // Older servers still accept local edits and the initial load.
                    delay = 30
                } catch {
                    delay = 5
                }
                guard !Task.isCancelled, let session else { return }
                if !session.initialRequested { session.request() }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func check(_ project: UUID, _ store: WorkBoardStore) throws {
        try Task.checkCancellation()
        guard let model, model.isOpen(project), model.boardStore(of: project) == store else {
            throw CancellationError()
        }
    }

    private func client(projectKey: String, board: UUID = UUID(), session: Session) -> SyncClient? {
        try? SyncClient(link: BoardLink(server: server, projectKey: projectKey, board: board),
                        observer: session.observer)
    }

    private func syncProject(
        _ project: UUID, session: Session, key: String, catalog: SyncClient, pending: Set<UUID>
    ) async throws {
        let remote = try await catalog.boards()
        let store = session.store
        try check(project, store)
        var ids = Set(remote.filter { $0.deleted != true }.compactMap { UUID(uuidString: $0.id) })
        ids.formUnion(pending)
        ids.formUnion(try store.boardDeletions().keys)
        ids.formUnion(try store.load()?.boards.map(\.id) ?? [])
        for id in ids { try await syncBoard(id, project: project, session: session, key: key) }
    }

    private func syncBoard(_ id: UUID, project: UUID, session: Session, key: String) async throws {
        let store = session.store
        try check(project, store)
        guard !store.isLegacyERPBoard(id),
              store.syncProjectKey(board: id).map({ $0 == key }) ?? true,
              let client = client(projectKey: key, board: id, session: session) else { return }
        if statuses[id] == nil { statuses[id] = .syncing }
        do {
            if try store.boardDeletions()[id] == key {
                try await client.deleteBoard()
                try check(project, store)
                try removeBoard(id, project: project, store: store)
                try store.recordBoardDeletion(id, key: nil)
                return
            }

            let snapshot: SyncSnapshot
            do {
                snapshot = try await client.snapshot()
            } catch SyncError.notFound {
                try check(project, store)
                guard let board = try store.load()?.boards.first(where: { $0.id == id }) else {
                    statuses[id] = nil
                    return
                }
                try store.setSyncProjectKey(key, board: id)
                try await client.createBoard(board)
                snapshot = try await client.snapshot()
            }
            try check(project, store)
            if try store.load()?.boards.contains(where: { $0.id == id }) != true {
                try store.addRemoteBoard(snapshot, key: key)
                model?.boardsChanged(of: project)
            } else {
                try store.setSyncProjectKey(key, board: id)
            }
            let metadata = snapshot.board
            let link = client.link
            let state = store.syncState(board: id, link: link)
            if let local = try store.load()?.boards.first(where: { $0.id == id }) {
                let mine = SyncClient.metadata(local)
                if let base = state.metadata, mine != base, metadata == base {
                    try await client.updateBoard(from: base, to: mine)
                    try check(project, store)
                    try saveMetadata(mine, store: store, link: link, id: id)
                } else {
                    _ = try store.update(fallback: WorkBoards()) { data in
                        guard let index = data.boards.firstIndex(where: { $0.id == id }) else { return }
                        data.boards[index].name = metadata.name
                        data.boards[index].instructions = metadata.instructions
                    }
                    try saveMetadata(metadata, store: store, link: link, id: id)
                    if mine != metadata { model?.boardsChanged(of: project) }
                }
            }
            let outcome = try await BoardSync(store: store, board: id, link: link, server: client).run(snapshot: snapshot)
            try check(project, store)
            statuses[id] = outcome.problems.isEmpty ? .synced(Date()) : .failed(outcome.problems.joined(separator: "; "))
            if outcome.changedLocally { model?.boardsChanged(of: project) }
            if outcome.needsFollowUp { session.request([id]) }
        } catch SyncError.gone {
            try check(project, store)
            if store.syncProjectKey(board: id) == key {
                try removeBoard(id, project: project, store: store)
            } else {
                statuses[id] = nil
            }
        } catch SyncError.unreachable {
            statuses[id] = .offline
            throw SyncError.unreachable
        } catch SyncError.conflict {
            session.request([id])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            statuses[id] = .failed(error.localizedDescription)
        }
    }

    private func removeBoard(_ id: UUID, project: UUID, store: WorkBoardStore) throws {
        if try store.load()?.boards.contains(where: { $0.id == id }) == true {
            _ = try store.update(fallback: WorkBoards()) { $0.remove(id) }
            model?.boardsChanged(of: project)
        }
        statuses[id] = nil
    }

    private func saveMetadata(_ metadata: SyncSnapshot.Board, store: WorkBoardStore, link: BoardLink, id: UUID) throws {
        var state = store.syncState(board: id, link: link)
        guard state.metadata != metadata else { return }
        state.metadata = metadata
        try store.saveSyncState(state, board: id)
    }
}
