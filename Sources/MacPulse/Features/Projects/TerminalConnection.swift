import Darwin
import Foundation
import MacPulseCore

/// The app's one connection to the terminal host, which it starts when needed.
@MainActor
final class TerminalConnection {
    static let shared = TerminalConnection()

    private struct Weak {
        weak var session: TerminalSession?
    }

    private var client: TerminalHostClient?
    private var sessions: [UUID: Weak] = [:]
    /// Terminals the host already had when the app connected.
    private var found: [TerminalInfo] = []
    private var socketPath = ""

    /// Connects to the host of this project list and returns its terminals.
    func connect(projectsFile: URL) -> [TerminalInfo] {
        socketPath = TerminalWire.socketPath(forProjectsFile: projectsFile)
        // Without a host there is nothing to find, so none is started yet.
        guard let client = TerminalHostClient(path: socketPath) else { return [] }
        found = (try? client.list()) ?? []
        start(client)
        return found
    }

    func create(_ spec: TerminalSpec, for session: TerminalSession) throws {
        let client = try client ?? launch()
        sessions[spec.id] = Weak(session: session)
        client.create(spec)
    }

    func attach(_ session: TerminalSession) {
        sessions[session.id] = Weak(session: session)
        client?.attach(session.id)
    }

    func input(_ id: UUID, _ data: Data) { client?.input(id, data) }
    func resize(_ id: UUID, columns: Int, rows: Int) { client?.resize(id, columns: columns, rows: rows) }

    func clear(_ id: UUID) { client?.clear(id) }

    func close(_ id: UUID) {
        sessions[id] = nil
        client?.close(id)
    }

    private func start(_ client: TerminalHostClient) {
        self.client = client
        client.start { [weak client] event in
            // The main queue keeps output in order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { TerminalConnection.shared.handle(event, from: client) }
            }
        }
    }

    private func handle(_ event: TerminalHostClient.Event, from source: TerminalHostClient?) {
        switch event {
        case .created(let id, let pid): sessions[id]?.session?.started(pid: pid)
        case .failed(let id, let reason): sessions[id]?.session?.failed(reason)
        case .output(let id, let data, let isReplay): sessions[id]?.session?.receive(data, isReplay: isReplay)
        case .exited(let id): sessions[id]?.session?.hasExited()
        case .disconnected:
            guard source === client else { return }
            client = nil
            sessions.values.forEach { $0.session?.hasExited() }
            sessions = [:]
        }
    }

    private func launch() throws -> TerminalHostClient {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MacPulseTerminalHost")
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: socketPath).deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Its own session, so it does not go down with the app.
        var attributes: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&actions)
        defer {
            posix_spawnattr_destroy(&attributes)
            posix_spawn_file_actions_destroy(&actions)
        }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        for descriptor in Int32(0)...2 {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_RDWR, 0)
        }
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup(helper.path), strdup(socketPath), nil]
        defer { arguments.forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, helper.path, &actions, &attributes, arguments, environ)
        guard status == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(status))
        }

        for _ in 0..<100 {
            if let client = TerminalHostClient(path: socketPath) {
                start(client)
                return client
            }
            usleep(20_000)
        }
        throw TerminalHostError.unreachable
    }
}
