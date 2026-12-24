import Darwin
import Foundation

/// The app's side of the connection to the terminal host.
public final class TerminalHostClient: @unchecked Sendable {
    public enum Event: Sendable {
        case created(UUID, pid: Int32)
        case failed(UUID, reason: String)
        /// Output, or with `isReplay` what was printed before attaching.
        case output(UUID, Data, isReplay: Bool)
        case exited(UUID)
        case disconnected
    }

    private let descriptor: Int32
    private let writing = DispatchQueue(label: "macpulse.terminal-client.write")
    private var incoming = Data()

    /// Returns nil when nothing is listening.
    public init?(path: String) {
        guard let descriptor = TerminalWire.connect(path) else { return nil }
        self.descriptor = descriptor
    }

    deinit { _ = Darwin.close(descriptor) }

    /// The host's terminals, oldest first. Only call before `start`.
    public func list(timeout: Int = 3) throws -> [TerminalInfo] {
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        defer {
            var none = timeval()
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
        }
        send(TerminalWire.frame(.list))
        while true {
            while let frame = try TerminalWire.next(from: &incoming) {
                if frame.kind == .control,
                   case .sessions(_, let infos) = try? JSONDecoder().decode(TerminalMessage.self, from: frame.payload) {
                    return infos
                }
            }
            guard receive() else { throw TerminalHostError.unreachable }
        }
    }

    /// Delivers events in order on a background thread.
    public func start(_ handle: @escaping @Sendable (Event) -> Void) {
        Thread.detachNewThread { [self] in
            repeat {
                do {
                    while let frame = try TerminalWire.next(from: &incoming) {
                        if let event = Self.event(frame.kind, frame.payload) { handle(event) }
                    }
                } catch {
                    break
                }
            } while receive()
            handle(.disconnected)
        }
    }

    public func create(_ spec: TerminalSpec) { send(TerminalWire.frame(.create(spec))) }
    public func attach(_ id: UUID) { send(TerminalWire.frame(.attach(id: id))) }
    /// Forgets the output kept for replay.
    public func clear(_ id: UUID) { send(TerminalWire.frame(.clear(id: id))) }
    public func close(_ id: UUID) { send(TerminalWire.frame(.close(id: id))) }

    public func resize(_ id: UUID, columns: Int, rows: Int) {
        send(TerminalWire.frame(.resize(id: id, columns: columns, rows: rows)))
    }

    public func input(_ id: UUID, _ bytes: Data) {
        // Large pastes go in pieces, each well under the frame limit.
        var rest = bytes[...]
        while !rest.isEmpty {
            send(TerminalWire.frame(.input, id: id, Data(rest.prefix(65536))))
            rest = rest.dropFirst(65536)
        }
    }

    /// Ends the connection; the shells keep running.
    public func disconnect() {
        writing.sync {}
        shutdown(descriptor, SHUT_RDWR)
    }

    private static func event(_ kind: TerminalWire.Kind, _ payload: Data) -> Event? {
        switch kind {
        case .output, .replay:
            return TerminalWire.split(payload).map { .output($0.id, $0.bytes, isReplay: kind == .replay) }
        case .control:
            switch try? JSONDecoder().decode(TerminalMessage.self, from: payload) {
            case .created(let id, let pid): return .created(id, pid: pid)
            case .failed(let id, let reason): return .failed(id, reason: reason)
            case .exited(let id): return .exited(id)
            default: return nil
            }
        case .input:
            return nil
        }
    }

    private func receive() -> Bool {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            incoming.append(contentsOf: buffer[0..<count])
            return true
        }
    }

    private func send(_ data: Data) {
        writing.async { [descriptor] in
            data.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                    if count > 0 { sent += count } else if errno != EINTR { return }
                }
            }
        }
    }
}
