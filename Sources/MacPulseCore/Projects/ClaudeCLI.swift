import Darwin
import Foundation

/// How a task's chat is to run in the background.
public struct BackgroundOptions: Codable, Hashable, Sendable {
    /// Nil leaves it to the user's own Claude Code settings.
    public var model: String?
    public var effort: String?
    public var permission: String

    public static let models = ["fable", "opus", "sonnet", "haiku"]
    public static let efforts = ["low", "medium", "high", "xhigh", "max"]
    public static let permissions = ["auto", "acceptEdits", "plan", "manual", "bypassPermissions"]

    public init(model: String? = nil, effort: String? = nil, permission: String = "auto") {
        self.model = model
        self.effort = effort
        self.permission = permission
    }

    /// Only known values are passed on, whatever a file says.
    public func arguments(name: String, prompt: String) -> [String] {
        // Remote Control is what lets the desktop app show it while it works.
        var result = ["--bg", "--remote-control", "--name", name]
        if let model, Self.models.contains(model) { result += ["--model", model] }
        if let effort, Self.efforts.contains(effort) { result += ["--effort", effort] }
        result += ["--permission-mode", Self.permissions.contains(permission) ? permission : "auto"]
        return result + [prompt]
    }
}

/// The `claude` command: found on this machine and run without a terminal.
public struct ClaudeCLI: Sendable {
    public let path: String

    public init(path: String) {
        self.path = path
    }

    public struct Output: Sendable {
        public let status: Int32
        public let text: String
    }

    /// Where it may be installed. The desktop app carries a copy of its own,
    /// which is often newer than one installed long ago.
    public static func candidates(home: URL) -> [String] {
        let files = FileManager.default
        var found = [".local/bin/claude", ".claude/local/claude"].map { home.appendingPathComponent($0).path }
        found += ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        let bundled = home.appendingPathComponent("Library/Application Support/Claude/claude-code")
        func children(_ url: URL) -> [URL] {
            Array(((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).prefix(20))
        }
        for version in children(bundled) {
            for folder in [version] + children(version) {
                found.append(folder.appendingPathComponent("claude.app/Contents/MacOS/claude").path)
            }
        }
        return found.filter { files.isExecutableFile(atPath: $0) }
    }

    /// The newest one that can run chats in the background. Blocks.
    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ClaudeCLI? {
        candidates(home: home)
            .map { path -> (ClaudeCLI, [Int]) in
                let cli = ClaudeCLI(path: path)
                return (cli, version(in: (try? cli.run(["--version"], timeout: 20))?.text ?? ""))
            }
            .sorted { $1.1.lexicographicallyPrecedes($0.1) }
            .first { (try? $0.0.run(["--help"], timeout: 20))?.text.contains("--bg") == true }?.0
    }

    /// The command for a person to run.
    public func commandLine(_ arguments: [String]) -> String {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return ([quoted] + arguments).joined(separator: " ")
    }

    /// Through a login shell, so that what the AI runs finds the user's tools.
    public func process(_ arguments: [String], directory: String? = nil) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-l", "-c", "exec \"$0\" \"$@\"", path] + arguments
        process.environment = Self.environment(ProcessInfo.processInfo.environment)
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true) }
        return process
    }

    /// Blocks. The output goes to a file: the background service it may start
    /// would hold a pipe open for good.
    public func run(_ arguments: [String], directory: String? = nil, timeout: TimeInterval = 60) throws -> Output {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-claude-\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let process = process(arguments, directory: directory)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { usleep(50_000) }
        if process.isRunning {
            process.terminate()
            usleep(500_000)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        let data = (try? reader.read(upToCount: 2_000_000)) ?? Data()
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }

    /// Without what a Claude session adds, which the app has when started from one.
    static func environment(_ base: [String: String]) -> [String: String] {
        let nested = base["CLAUDECODE"] != nil
        var result = base.filter { key, _ in
            key == "CLAUDE_CONFIG_DIR"
                || !(key.hasPrefix("CLAUDE") || (nested && key.hasPrefix("ANTHROPIC_")))
        }
        let path = result["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        result["PATH"] = path + ":/opt/homebrew/bin:/usr/local/bin"
        return result
    }

    // MARK: - Reading what it prints

    static func version(in text: String) -> [Int] {
        let match = text.firstMatch(of: /(\d+)\.(\d+)\.(\d+)/)
        return match.map { [Int($0.1) ?? 0, Int($0.2) ?? 0, Int($0.3) ?? 0] } ?? []
    }

    /// From `auth status`; nil when it says nothing about it. A shell profile may
    /// print around it.
    public static func isLoggedIn(_ output: String) -> Bool? {
        output.firstMatch(of: /"loggedIn"\s*:\s*(true|false)/).map { $0.1 == "true" }
    }

    /// From "backgrounded · 1a2b3c4d · name".
    public static func backgroundID(_ output: String) -> String? {
        output.firstMatch(of: /backgrounded\s*·\s*([0-9a-f]{8})/).map { String($0.1) }
    }

    /// The session of a background job, from `agents --json --all`.
    public static func sessionID(ofJob job: String, in output: String) -> String? {
        guard let start = output.range(of: "[\n") ?? output.range(of: "[{"),
              let end = output.lastIndex(of: "]"), start.lowerBound < end,
              let list = try? JSONSerialization.jsonObject(with: Data(output[start.lowerBound...end].utf8))
                  as? [[String: Any]]
        else { return nil }
        return list.first { $0["id"] as? String == job }?["sessionId"] as? String
    }

    /// The sign-in page `auth login` prints. Only Anthropic's own will be opened.
    public static func signInURL(in output: String) -> URL? {
        for match in output.matches(of: /https:\/\/\S+/) {
            guard let url = URL(string: String(match.0)), let host = url.host()?.lowercased() else { continue }
            if ["claude.ai", "claude.com", "anthropic.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                return url
            }
        }
        return nil
    }
}
