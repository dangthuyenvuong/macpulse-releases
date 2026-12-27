import Foundation

public enum SyncError: Error, Equatable, LocalizedError {
    case unreachable
    /// The key was revoked, or no longer may edit the board.
    case unauthorized
    case notFound
    case conflict
    case gone
    case rejected(String)
    case badServer

    public var errorDescription: String? {
        switch self {
        case .unreachable: "Không kết nối được máy chủ"
        case .unauthorized: "Khóa liên kết không còn hiệu lực"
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
    func upload(_ name: String, data: Data) async throws
    func download(_ name: String) async throws -> Data
}

/// Stays on the server it was given: a redirect would carry the key elsewhere.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

public struct SyncClient: SyncServer {
    private static let responseLimit = 32 * 1024 * 1024
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    public let link: BoardLink

    public init(link: BoardLink) throws {
        guard BoardLink.allows(link.server) else { throw SyncError.badServer }
        self.link = link
    }

    private struct Envelope<T: Decodable>: Decodable {
        var data: T
    }

    private struct Failure: Decodable {
        struct Detail: Decodable { var message: String }
        var error: Detail
    }

    private static func url(_ server: URL, _ path: [String], query: [URLQueryItem] = []) -> URL {
        var url = server
        // An id from the server must stay one path component.
        for part in ["api", "public", "v1", "sync"] + path {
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
        var request = URLRequest(url: Self.url(link.server, path, query: query), timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer \(link.key)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func request(_ method: String, _ path: [String], json: some Encodable) throws -> URLRequest {
        var request = request(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(json)
        return request
    }

    /// Trades a code made on space-erp for a key to its board.
    public static func exchange(code: String, server: URL, name: String) async throws -> BoardLink {
        guard BoardLink.allows(server) else { throw SyncError.badServer }
        var request = URLRequest(url: url(server, ["exchange"]), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["code": code, "name": name])
        struct Answer: Decodable {
            var key: String
            var boardId: String
            var boardName: String
        }
        let answer = try decode(Answer.self, try await send(request))
        return BoardLink(server: server, key: answer.key, boardID: answer.boardId, name: answer.boardName)
    }

    public func revoke() async throws {
        _ = try await Self.send(request("DELETE", ["link"]))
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
        }
        let body = Body(
            baseVersion: baseVersion, title: fields.title, markdown: fields.markdown, columnId: fields.columnId,
            priority: fields.priority, progress: fields.progress, archived: fields.archived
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

    public func upload(_ name: String, data: Data) async throws {
        var request = request("PUT", ["images", name])
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        _ = try await Self.send(request)
    }

    public func download(_ name: String) async throws -> Data {
        try await Self.send(request("GET", ["images", name]))
    }

    /// Calls `changed` each time the board may have changed, until the connection ends.
    public func listen(changed: @Sendable () async -> Void) async throws {
        var request = request("GET", ["events"])
        // The server writes at least every 25 seconds.
        request.timeoutInterval = 70
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await Self.session.bytes(for: request)
        try Self.check(response, Data())
        // Whatever changed while there was no connection.
        await changed()
        for try await line in bytes.lines where line.hasPrefix("event:") {
            await changed()
        }
    }
}
