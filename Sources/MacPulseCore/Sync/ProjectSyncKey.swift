import CryptoKit
import Foundation

public enum ProjectSyncKey {
    /// Reads local Git configuration. This does not contact the remote.
    public static func read(in directory: String) -> String? {
        guard let output = try? GitProcess.run(
            ["--no-optional-locks", "config", "--get", "remote.origin.url"], in: directory, limit: 4096
        ), output.status == 0, !output.isTruncated else { return nil }
        return from(remote: output.text)
    }

    /// The remote as "host/owner/name", to show: no scheme, user or credentials.
    public static func repository(in directory: String) -> String? {
        guard let output = try? GitProcess.run(
            ["--no-optional-locks", "config", "--get", "remote.origin.url"], in: directory, limit: 4096
        ), output.status == 0, !output.isTruncated else { return nil }
        return parts(remote: output.text).map { "\($0.host)\($0.port.map { ":\($0)" } ?? "")/\($0.repository)" }
    }

    public static func from(remote: String) -> String? {
        guard let (host, port, repository) = parts(remote: remote) else { return nil }
        // Host and path are separate so IPv6 or a custom port cannot collide.
        let canonical = "\(host)\n\(port.map(String.init) ?? "")\n\(repository)"
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func parts(remote: String) -> (host: String, port: Int?, repository: String)? {
        let remote = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remote.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let host: String
        let path: String
        let port: Int?
        if remote.contains("://"), let url = URLComponents(string: remote),
           let scheme = url.scheme?.lowercased(), ["http", "https", "ssh", "git"].contains(scheme),
           let hostname = url.host, url.query == nil, url.fragment == nil {
            host = hostname.lowercased()
            path = url.path
            let defaultPort = ["http": 80, "https": 443, "ssh": 22, "git": 9418][scheme]
            port = url.port == defaultPort ? nil : url.port
        } else {
            guard !remote.contains("://"), !remote.hasPrefix("/"), let colon = remote.firstIndex(of: ":"),
                  let hostname = remote[..<colon].split(separator: "@").last,
                  !hostname.contains("/"), !hostname.contains(" ") else { return nil }
            host = hostname.lowercased()
            path = String(remote[remote.index(after: colon)...])
            port = nil
        }
        var repository = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if repository.hasSuffix(".git") { repository.removeLast(4) }
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        guard !host.isEmpty, parts.count >= 2,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return (host, port, repository)
    }
}
