import Foundation

public enum SyncError: Error, Equatable, LocalizedError {
    case unreachable
    /// The server refused access.
    case unauthorized
    case notFound
    case conflict
    case gone
    case rejected(String)
    case badServer

    public var errorDescription: String? {
        switch self {
        case .unreachable: "Không kết nối được máy chủ"
        case .unauthorized: "Máy chủ từ chối truy cập"
        case .notFound: "Không tìm thấy"
        case .conflict: "Vừa được sửa ở nơi khác"
        case .gone: "Đã bị xóa trên space-erp"
        case .rejected(let message): message
        case .badServer: "Địa chỉ máy chủ phải dùng https"
        }
    }
}

/// What a sync pass needs from the server.
public protocol SyncServer: Sendable {
    func snapshot() async throws -> SyncSnapshot
    func put(_ id: String, baseVersion: String?, fields: SyncFields) async throws -> SyncTask
    func delete(_ id: String, baseVersion: String) async throws
    func reorder(column: String, ids: [String]) async throws
    /// Renames a column, or with `create` makes it when it is not there.
    func putColumn(_ id: String, title: String, create: Bool) async throws
    /// Refused with `conflict` while the column holds cards.
    func deleteColumn(_ id: String) async throws
    func orderColumns(_ ids: [String]) async throws
    func upload(_ name: String, data: Data) async throws
    func download(_ name: String) async throws -> Data
}

/// Keeps sync requests on the configured server.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

public struct SyncClient: SyncServer {
    private static let responseLimit = 32 * 1024 * 1024
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public let link: BoardLink
    private let observer: UUID?

    public init(link: BoardLink, observer: UUID? = nil) throws {
        guard BoardLink.allows(link.server), link.projectKey != nil else { throw SyncError.badServer }
        self.link = link
        self.observer = observer
    }

    public enum Change: Sendable {
        case ready
        case board(UUID)
        case team
    }

    /// One SSE connection. Only complete, bounded events can trigger a refresh.
    public func observeChanges(_ receive: @Sendable (Change) async -> Void) async throws {
        var request = projectRequest("GET", "events")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await Self.session.bytes(for: request)
        try Self.check(response, Data())
        guard response.mimeType == "text/event-stream" else {
            throw SyncError.rejected("Máy chủ không hỗ trợ đồng bộ trực tiếp")
        }

        var line: [UInt8] = []
        var event: Change?
        for try await byte in bytes {
            guard line.count < 256 else { throw SyncError.rejected("Sự kiện quá lớn") }
            if byte != 10 {
                line.append(byte)
                continue
            }
            if line.last == 13 { line.removeLast() }
            if line.isEmpty {
                if let event { await receive(event) }
                event = nil
            } else {
                let field = String(decoding: line, as: UTF8.self)
                if field == "data: ready" {
                    event = .ready
                } else if field == "data: team" {
                    event = .team
                } else if field.hasPrefix("data: "), let id = UUID(uuidString: String(field.dropFirst(6))) {
                    event = .board(id)
                }
            }
            line.removeAll(keepingCapacity: true)
        }
    }

    private struct Envelope<T: Decodable>: Decodable {
        var data: T
    }

    private struct Failure: Decodable {
        struct Detail: Decodable { var message: String }
        var error: Detail
    }

    private static func url(_ server: URL, _ path: [String], prefix: [String], query: [URLQueryItem] = []) -> URL {
        var url = server
        // An id from the server must stay one path component.
        for part in ["api", "public", "v1"] + prefix + path {
            url.appendPathComponent(part.replacingOccurrences(of: "/", with: "_"))
        }
        return query.isEmpty ? url : url.appending(queryItems: query)
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SyncError.unreachable
        }
        guard data.count <= responseLimit else { throw SyncError.rejected("Phản hồi quá lớn") }
        try check(response, data)
        return data
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return
        case 401: throw SyncError.unauthorized
        case 404: throw SyncError.notFound
        case 409: throw SyncError.conflict
        case 410: throw SyncError.gone
        case 429, 500...: throw SyncError.unreachable
        default:
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error.message
            throw SyncError.rejected(message ?? "Máy chủ từ chối (\(status))")
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(Envelope<T>.self, from: data).data
        } catch {
            throw SyncError.rejected("Máy chủ trả lời không đọc được")
        }
    }

    private func request(_ method: String, _ path: [String], query: [URLQueryItem] = []) -> URLRequest {
        let boardPath = path == ["board"] ? [] : path
        let url = Self.url(link.server, ["boards", link.boardID] + boardPath,
                           prefix: ["macpulse", "projects", link.projectKey ?? ""], query: query)
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(observer?.uuidString.lowercased(), forHTTPHeaderField: "X-MacPulse-Observer")
        return request
    }

    private func request(_ method: String, _ path: [String], json: some Encodable) throws -> URLRequest {
        var request = request(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(json)
        return request
    }

    private func projectRequest(_ method: String, _ resource: String = "boards") -> URLRequest {
        var request = URLRequest(url: Self.url(link.server, [resource],
                                              prefix: ["macpulse", "projects", link.projectKey ?? ""]), timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(observer?.uuidString.lowercased(), forHTTPHeaderField: "X-MacPulse-Observer")
        return request
    }

    public func boards() async throws -> [SyncSnapshot.Board] {
        try Self.decode([SyncSnapshot.Board].self, try await Self.send(projectRequest("GET")))
    }

    /// Sends what is here and returns the merged project details and members.
    public func team(_ local: ProjectTeam) async throws -> ProjectTeam {
        var request = projectRequest("PUT", "team")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(local)
        return try Self.decode(ProjectTeam.self, try await Self.send(request))
    }

    public func createBoard(_ board: WorkBoard) async throws {
        struct Body: Encodable {
            var board: SyncSnapshot.Board
            var columns: [SyncSnapshot.Column]
        }
        var request = projectRequest("POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(board: Self.metadata(board), columns: board.columns.map {
            .init(id: $0.id.uuidString.lowercased(), title: $0.name, autoComplete: $0.finishesCards)
        }))
        _ = try await Self.send(request)
    }

    public static func metadata(_ board: WorkBoard) -> SyncSnapshot.Board {
        .init(id: board.id.uuidString.lowercased(), name: board.name, instructions: board.instructions, deleted: false)
    }

    public func updateBoard(from before: SyncSnapshot.Board, to after: SyncSnapshot.Board) async throws {
        struct Body: Encodable { var before, after: SyncSnapshot.Board }
        _ = try await Self.send(request("PATCH", ["board"], json: Body(before: before, after: after)))
    }

    public func deleteBoard() async throws {
        _ = try await Self.send(request("DELETE", ["board"]))
    }

    public func snapshot() async throws -> SyncSnapshot {
        try Self.decode(SyncSnapshot.self, try await Self.send(request("GET", ["board"])))
    }

    public func put(_ id: String, baseVersion: String?, fields: SyncFields) async throws -> SyncTask {
        struct Body: Encodable {
            var baseVersion: String?
            var title, markdown, columnId, priority: String
            var progress: Int
            var archived: Bool
            var checklist: [WorkCard.ChecklistItem]?
        }
        let body = Body(
            baseVersion: baseVersion, title: fields.title, markdown: fields.markdown, columnId: fields.columnId,
            priority: fields.priority, progress: fields.progress, archived: fields.archived, checklist: fields.checklist
        )
        return try Self.decode(SyncTask.self, try await Self.send(request("PUT", ["tasks", id], json: body)))
    }

    public func delete(_ id: String, baseVersion: String) async throws {
        let query = [URLQueryItem(name: "baseVersion", value: baseVersion)]
        _ = try await Self.send(request("DELETE", ["tasks", id], query: query))
    }

    public func reorder(column: String, ids: [String]) async throws {
        _ = try await Self.send(request("PUT", ["columns", column, "order"], json: ["ids": ids]))
    }

    public func putColumn(_ id: String, title: String, create: Bool) async throws {
        struct Body: Encodable {
            var title: String
            var create: Bool
        }
        _ = try await Self.send(request("PUT", ["columns", id], json: Body(title: title, create: create)))
    }

    public func deleteColumn(_ id: String) async throws {
        _ = try await Self.send(request("DELETE", ["columns", id]))
    }

    public func orderColumns(_ ids: [String]) async throws {
        _ = try await Self.send(request("PUT", ["columns", "order"], json: ["ids": ids]))
    }

    public func upload(_ name: String, data: Data) async throws {
        var request = request("PUT", ["images", name])
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        _ = try await Self.send(request)
    }

    public func download(_ name: String) async throws -> Data {
        try await Self.send(request("GET", ["images", name]))
    }

}
