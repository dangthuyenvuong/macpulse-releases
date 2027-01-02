import Foundation

/// GitHub users as the signed-in GitHub CLI (`gh`) sees them. MacPulse never
/// reads or keeps the token.
public enum GitHubAccount {
    public enum Failure: Error, LocalizedError {
        case missing, signedOut, notFound

        public var errorDescription: String? {
            switch self {
            case .missing: "Chưa cài GitHub CLI (brew install gh)."
            case .signedOut: "GitHub CLI chưa đăng nhập. Chạy “gh auth login” trong terminal."
            case .notFound: "Không tìm thấy tài khoản GitHub này."
            }
        }
    }

    private static let places = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh", "/usr/bin/gh"]

    private static var tool: String? {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MACPULSE_GH"] { return path }
        #endif
        return places.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The account `gh` is signed in to. Blocks, so call it off the main actor.
    public static func current() throws -> ProjectMember { try fetch("user", failure: .signedOut) }

    /// Blocks, like `current`.
    public static func user(_ login: String) throws -> ProjectMember {
        guard ProjectMember.isValid(login: login) else { throw Failure.notFound }
        return try fetch("users/\(login)", failure: .notFound)
    }

    private static func fetch(_ path: String, failure: Failure) throws -> ProjectMember {
        guard let tool, FileManager.default.isExecutableFile(atPath: tool) else { throw Failure.missing }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["api", "--hostname", "github.com", path]
        var environment = ProcessInfo.processInfo.environment
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timeout)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0, let member = parse(data) else { throw failure }
        return member
    }

    static func parse(_ data: Data) -> ProjectMember? {
        struct User: Decodable {
            var login: String
            var id: Int?
            var name: String?
            var avatar_url: String?
        }
        guard data.count <= 64 * 1024, let user = try? JSONDecoder().decode(User.self, from: data),
              ProjectMember.isValid(login: user.login) else { return nil }
        return ProjectMember(
            login: user.login, name: String((user.name ?? "").unicodeScalars.prefix(200)),
            avatarUrl: user.avatar_url ?? "", githubId: user.id
        )
    }
}
