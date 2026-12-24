import Darwin
import Foundation

/// Owns the shells, so they keep running while the app is closed. It runs in
/// its own process (`MacPulseTerminalHost`); everything happens on `queue`.
public final class TerminalHostServer: @unchecked Sendable {
    private static let historyLimit = 1024 * 1024
    private static let clientBacklogLimit = 16 * 1024 * 1024

    private final class Client {
        let descriptor: Int32
        var incoming = Data()
        var outgoing = Data()
        var reader: (any DispatchSourceRead)?
        var writer: (any DispatchSourceWrite)?
        var attached: Set<UUID> = []

        init(descriptor: Int32) { self.descriptor = descriptor }
    }

    private final class Session {
        var info: TerminalInfo
        let master: Int32
        /// Recent output, replayed to an app that attaches.
        var history = Data()
        var pendingInput = Data()
        var reader: (any DispatchSourceRead)?
        var writer: (any DispatchSourceWrite)?
        var exit: (any DispatchSourceProcess)?
        /// Full screen programs redraw when told the size again.
        var needsRedraw = false

        init(info: TerminalInfo, master: Int32) {
            self.info = info
            self.master = master
        }
    }

    private let path: String
    private let idleTimeout: TimeInterval
    private let onIdle: @Sendable () -> Void
    private let queue = DispatchQueue(label: "macpulse.terminal-host")
    private var listener: (any DispatchSourceRead)?
    private var lockDescriptor: Int32 = -1
    private var clients: [Int32: Client] = [:]
    private var sessions: [UUID: Session] = [:]
    /// Creation order, which is the order of the tabs.
    private var order: [UUID] = []
    private var idleTimer: (any DispatchSourceTimer)?

    public init(path: String, idleTimeout: TimeInterval = 30, onIdle: @escaping @Sendable () -> Void) {
        self.path = path
        self.idleTimeout = idleTimeout
        self.onIdle = onIdle
    }

    /// Returns false when another host already serves this path.
    public func start() -> Bool {
        queue.sync {
            // The lock settles two hosts started at the same moment.
            lockDescriptor = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard lockDescriptor >= 0, flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0 else { return false }
            unlink(path)
            guard var address = TerminalWire.address(path) else { return false }
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0, chmod(path, 0o600) == 0, listen(descriptor, 8) == 0 else {
                close(descriptor)
                return false
            }
            TerminalWire.configure(descriptor)
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.accept(descriptor) }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            listener = source
            scheduleIdleExit()
            return true
        }
    }

    /// Ends every shell and stops listening.
    public func stop() {
        queue.sync {
            for id in order { end(id) }
            for client in Array(clients.values) { drop(client) }
            listener?.cancel()
            listener = nil
            idleTimer?.cancel()
            unlink(path)
            if lockDescriptor >= 0 { close(lockDescriptor) }
        }
    }

    // MARK: - Clients

    private func accept(_ listening: Int32) {
        let descriptor = Darwin.accept(listening, nil, nil)
        guard descriptor >= 0 else { return }
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(descriptor, &user, &group) == 0, user == getuid() else {
            close(descriptor)
            return
        }
        TerminalWire.configure(descriptor)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)

        let client = Client(descriptor: descriptor)
        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        reader.setEventHandler { [weak self, weak client] in
            if let self, let client { read(client) }
        }
        reader.setCancelHandler { close(descriptor) }
        client.reader = reader
        clients[descriptor] = client
        idleTimer?.cancel()
        reader.resume()
    }

    private func drop(_ client: Client) {
        guard clients[client.descriptor] === client else { return }
        clients[client.descriptor] = nil
        client.writer?.cancel()
        client.writer = nil
        client.reader?.cancel()
        client.reader = nil
        scheduleIdleExit()
    }

    private func read(_ client: Client) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(client.descriptor, &buffer, buffer.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0 else { return drop(client) }
        client.incoming.append(contentsOf: buffer[0..<count])
        do {
            while let frame = try TerminalWire.next(from: &client.incoming) {
                switch frame.kind {
                case .control:
                    // A message from a newer app is skipped.
                    if let message = try? JSONDecoder().decode(TerminalMessage.self, from: frame.payload) {
                        handle(message, from: client)
                    }
                case .input:
                    if let (id, bytes) = TerminalWire.split(frame.payload), let session = sessions[id] {
                        session.pendingInput.append(bytes)
                        writeInput(session)
                    }
                case .output, .replay:
                    break
                }
            }
        } catch {
            drop(client)
        }
    }

    private func send(_ data: Data, to client: Client) {
        guard clients[client.descriptor] === client else { return }
        client.outgoing.append(data)
        // An app that stopped reading is let go; it can attach again.
        guard client.outgoing.count <= Self.clientBacklogLimit else { return drop(client) }
        flush(client)
    }

    private func flush(_ client: Client) {
        guard Self.write(&client.outgoing, to: client.descriptor) else { return drop(client) }
        if client.outgoing.isEmpty {
            client.writer?.cancel()
            client.writer = nil
        } else if client.writer == nil {
            let writer = DispatchSource.makeWriteSource(fileDescriptor: client.descriptor, queue: queue)
            writer.setEventHandler { [weak self, weak client] in
                if let self, let client { flush(client) }
            }
            client.writer = writer
            writer.resume()
        }
    }

    /// Writes what the descriptor takes now. Returns false when it is broken.
    private static func write(_ data: inout Data, to descriptor: Int32) -> Bool {
        while !data.isEmpty {
            let count = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                data = Data(data.dropFirst(count))
            } else if errno == EAGAIN {
                return true
            } else if errno != EINTR {
                return false
            }
        }
        return true
    }

    // MARK: - Messages

    private func handle(_ message: TerminalMessage, from client: Client) {
        switch message {
        case .list:
            let infos = order.compactMap { sessions[$0]?.info }
            send(TerminalWire.frame(.sessions(version: TerminalWire.version, infos)), to: client)
        case .create(let spec):
            create(spec, for: client)
        case .attach(let id):
            guard let session = sessions[id] else {
                send(TerminalWire.frame(.exited(id: id)), to: client)
                return
            }
            client.attached.insert(id)
            session.needsRedraw = true
            send(TerminalWire.frame(.replay, id: id, session.history), to: client)
            if session.info.isExited { send(TerminalWire.frame(.exited(id: id)), to: client) }
        case .resize(let id, let columns, let rows):
            guard let session = sessions[id], !session.info.isExited else { return }
            resize(session, columns: columns, rows: rows)
        case .close(let id):
            end(id)
        case .clear(let id):
            sessions[id]?.history = Data()
        case .sessions, .created, .failed, .exited:
            break
        }
    }

    private func resize(_ session: Session, columns: Int, rows: Int) {
        var size = winsize()
        size.ws_col = UInt16(clamping: max(columns, 2))
        size.ws_row = UInt16(clamping: max(rows, 1))
        _ = ioctl(session.master, TIOCSWINSZ, &size)
        session.info.columns = Int(size.ws_col)
        session.info.rows = Int(size.ws_row)
        if session.needsRedraw {
            session.needsRedraw = false
            let foreground = tcgetpgrp(session.master)
            if foreground > 1 { killpg(foreground, SIGWINCH) }
        }
    }

    // MARK: - Shells

    private func create(_ spec: TerminalSpec, for client: Client) {
        var master: Int32 = -1
        var size = winsize()
        size.ws_col = UInt16(clamping: max(spec.columns, 2))
        size.ws_row = UInt16(clamping: max(spec.rows, 1))

        // Everything the child needs is allocated before the fork.
        let executable = strdup(spec.executable)
        let directory = strdup(spec.directory)
        var arguments: [UnsafeMutablePointer<CChar>?] = spec.arguments.map { strdup($0) } + [nil]
        var environment: [UnsafeMutablePointer<CChar>?] =
            spec.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            free(executable)
            free(directory)
            (arguments + environment).forEach { free($0) }
        }

        let pid = forkpty(&master, nil, nil, &size)
        if pid == 0 {
            signal(SIGPIPE, SIG_DFL)
            signal(SIGHUP, SIG_DFL)
            signal(SIGINT, SIG_DFL)
            signal(SIGTERM, SIG_DFL)
            _ = chdir(directory!)
            _ = execve(executable!, &arguments, &environment)
            _exit(127)
        }
        guard pid > 0 else {
            let reason = String(cString: strerror(errno))
            send(TerminalWire.frame(.failed(id: spec.id, reason: reason)), to: client)
            return
        }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)

        let info = TerminalInfo(
            id: spec.id, metadata: spec.metadata, pid: pid, directory: spec.directory, isExited: false,
            columns: Int(size.ws_col), rows: Int(size.ws_row)
        )
        let session = Session(info: info, master: master)
        sessions[spec.id] = session
        order.append(spec.id)
        client.attached.insert(spec.id)

        let reader = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        reader.setEventHandler { [weak self, id = spec.id] in self?.readOutput(id) }
        reader.setCancelHandler { close(master) }
        session.reader = reader
        reader.resume()

        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        exit.setEventHandler { [weak self, id = spec.id] in self?.exited(id) }
        session.exit = exit
        exit.resume()

        send(TerminalWire.frame(.created(id: spec.id, pid: pid)), to: client)
    }

    private func readOutput(_ id: UUID) {
        guard let session = sessions[id] else { return }
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(session.master, &buffer, buffer.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0 else {
            // Nothing has the terminal open any more.
            session.reader?.cancel()
            session.reader = nil
            return
        }
        let data = Data(buffer[0..<count])
        session.history.append(data)
        if session.history.count > Self.historyLimit * 3 / 2 {
            session.history = Data(session.history.suffix(Self.historyLimit))
        }
        let frame = TerminalWire.frame(.output, id: id, data)
        for client in Array(clients.values) where client.attached.contains(id) {
            send(frame, to: client)
        }
    }

    private func writeInput(_ session: Session) {
        guard !session.info.isExited, Self.write(&session.pendingInput, to: session.master) else {
            session.pendingInput = Data()
            session.writer?.cancel()
            session.writer = nil
            return
        }
        if session.pendingInput.isEmpty {
            session.writer?.cancel()
            session.writer = nil
        } else if session.writer == nil {
            let writer = DispatchSource.makeWriteSource(fileDescriptor: session.master, queue: queue)
            writer.setEventHandler { [weak self, weak session] in
                if let self, let session { writeInput(session) }
            }
            session.writer = writer
            writer.resume()
        }
    }

    private func exited(_ id: UUID) {
        guard let session = sessions[id], !session.info.isExited else { return }
        // The last output may still be waiting.
        if session.reader != nil { readOutput(id) }
        session.info.isExited = true
        var status: Int32 = 0
        waitpid(session.info.pid, &status, WNOHANG)
        session.exit?.cancel()
        session.exit = nil
        for client in Array(clients.values) where client.attached.contains(id) {
            send(TerminalWire.frame(.exited(id: id)), to: client)
        }
        scheduleIdleExit()
    }

    /// Hangs up the shell, which forwards the signal to its jobs. SIGTERM alone
    /// is ignored by interactive shells.
    private func end(_ id: UUID) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        for client in clients.values { client.attached.remove(id) }
        session.writer?.cancel()
        session.exit?.cancel()
        if !session.info.isExited {
            let pid = session.info.pid
            kill(pid, SIGHUP)
            // Reaps the shell, and forces one that ignored the hang up.
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                var status: Int32 = 0
                if waitpid(pid, &status, WNOHANG) == 0 {
                    kill(pid, SIGKILL)
                    waitpid(pid, &status, 0)
                }
            }
        }
        // Closing the terminal hangs up its foreground job.
        session.reader?.cancel()
        session.reader = nil
        scheduleIdleExit()
    }

    /// Leaves once there is no app and no running shell.
    private func scheduleIdleExit() {
        idleTimer?.cancel()
        guard clients.isEmpty, sessions.values.allSatisfy(\.info.isExited) else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + idleTimeout)
        timer.setEventHandler { [weak self] in
            guard let self, clients.isEmpty else { return }
            unlink(path)
            onIdle()
        }
        timer.resume()
        idleTimer = timer
    }
}
