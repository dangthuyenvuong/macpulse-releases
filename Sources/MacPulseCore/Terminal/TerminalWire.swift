import Darwin
import Foundation

/// The protocol between the app and the terminal host. The host outlives the
/// app, so a newer app may talk to an older host: only add to these types, and
/// keep new fields optional.
public enum TerminalWire {
    public static let version = 1
    static let maxFrame = 8 * 1024 * 1024

    enum Kind: UInt8 {
        case control = 0, output = 1, input = 2, replay = 3
    }

    /// Length (4 bytes, big endian), kind, payload.
    static func frame(_ kind: Kind, _ payload: Data) -> Data {
        var length = UInt32(payload.count + 1).bigEndian
        var data = withUnsafeBytes(of: &length) { Data($0) }
        data.append(kind.rawValue)
        data.append(payload)
        return data
    }

    static func frame(_ message: TerminalMessage) -> Data {
        frame(.control, (try? JSONEncoder().encode(message)) ?? Data())
    }

    static func frame(_ kind: Kind, id: UUID, _ bytes: Data) -> Data {
        var payload = withUnsafeBytes(of: id.uuid) { Data($0) }
        payload.append(bytes)
        return frame(kind, payload)
    }

    static func split(_ payload: Data) -> (id: UUID, bytes: Data)? {
        guard payload.count >= 16 else { return nil }
        let id = payload.prefix(16).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        return (id, Data(payload.dropFirst(16)))
    }

    /// Takes the next whole frame off the front of `buffer`. Throws when the
    /// stream is not this protocol.
    static func next(from buffer: inout Data) throws -> (kind: Kind, payload: Data)? {
        guard buffer.count >= 4 else { return nil }
        let length = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= maxFrame else { throw TerminalHostError.badFrame }
        guard buffer.count >= 4 + length else { return nil }
        let body = buffer.dropFirst(4).prefix(length)
        guard let kind = Kind(rawValue: body[body.startIndex]) else { throw TerminalHostError.badFrame }
        let payload = Data(body.dropFirst())
        buffer = Data(buffer.dropFirst(4 + length))
        return (kind, payload)
    }

    /// The socket address, or nil when the path does not fit in one.
    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func connect(_ path: String) -> Int32? {
        guard var address = address(path) else { return nil }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(descriptor)
            return nil
        }
        configure(descriptor)
        return descriptor
    }

    /// Spawned shells must not inherit the descriptor, and a closed peer must
    /// not raise SIGPIPE.
    static func configure(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Where the host of one project list listens. A path too long for a socket
    /// falls back to the temporary folder.
    public static func socketPath(forProjectsFile file: URL) -> String {
        let path = file.deletingPathExtension().appendingPathExtension("sock").path
        if address(path) != nil { return path }
        let hash = path.utf8.reduce(UInt64(14_695_981_039_346_656_037)) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        }
        return NSTemporaryDirectory() + "macpulse-\(String(hash, radix: 16)).sock"
    }
}

public enum TerminalHostError: Error {
    case badFrame, unreachable
}

/// What the app needs to show a terminal again.
public struct TerminalMetadata: Codable, Equatable, Sendable {
    public var projectID: UUID
    public var number: Int
    /// Set for a terminal that ran a task.
    public var taskName: String?
    public var runItemID: String?
    /// The task's icon, color and group. An older host drops them.
    public var icon: String?
    public var color: String?
    public var group: String?

    public init(
        projectID: UUID, number: Int, taskName: String? = nil, runItemID: String? = nil,
        icon: String? = nil, color: String? = nil, group: String? = nil
    ) {
        self.icon = icon
        self.color = color
        self.group = group
        self.projectID = projectID
        self.number = number
        self.taskName = taskName
        self.runItemID = runItemID
    }
}

public struct TerminalSpec: Codable, Sendable {
    public var id: UUID
    public var metadata: TerminalMetadata
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    public var directory: String
    public var columns: Int
    public var rows: Int

    public init(
        id: UUID, metadata: TerminalMetadata, executable: String, arguments: [String],
        environment: [String: String], directory: String, columns: Int, rows: Int
    ) {
        self.id = id
        self.metadata = metadata
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.directory = directory
        self.columns = columns
        self.rows = rows
    }
}

public struct TerminalInfo: Codable, Sendable {
    public var id: UUID
    public var metadata: TerminalMetadata
    public var pid: Int32
    public var directory: String
    public var isExited: Bool
    /// The size its recent output was printed for.
    public var columns: Int?
    public var rows: Int?
}

enum TerminalMessage: Codable {
    case list
    case sessions(version: Int, [TerminalInfo])
    case create(TerminalSpec)
    case created(id: UUID, pid: Int32)
    case failed(id: UUID, reason: String)
    case attach(id: UUID)
    case resize(id: UUID, columns: Int, rows: Int)
    case close(id: UUID)
    case clear(id: UUID)
    case exited(id: UUID)
}
