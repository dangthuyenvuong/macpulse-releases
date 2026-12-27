import Foundation

public struct ComposeService: Identifiable, Equatable, Sendable {
    public var name: String
    /// Docker's word for it, such as `running` or `exited`; nil when it has no container.
    public var state: String?
    /// Docker's description, such as "Up 2 hours".
    public var status = ""
    /// Ports published on this computer.
    public var ports: [Int] = []
    public var id: String { name }
    public var isRunning: Bool { state == "running" || state == "restarting" }

    public enum Condition: Sendable {
        case running, starting, paused, failed, stopped, notCreated
    }

    /// What the state, health check and exit code add up to.
    public var condition: Condition {
        switch state {
        case nil: .notCreated
        case "running":
            status.contains("(unhealthy)") ? .failed
                : status.contains("(health: starting)") ? .starting : .running
        case "restarting": .starting
        case "paused": .paused
        case "dead": .failed
        // 130, 137 and 143 are what stopping a container leaves behind.
        case "exited":
            ["(0)", "(130)", "(137)", "(143)"].contains { status.contains($0) }
                || !status.hasPrefix("Exited") ? .stopped : .failed
        default: .stopped
        }
    }

    public init(name: String, state: String? = nil, status: String = "", ports: [Int] = []) {
        self.name = name
        self.state = state
        self.status = status
        self.ports = ports
    }
}

public struct DockerError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}

/// The services of the Compose files the user picked, through the `docker` command. Compose is run
/// in the file's folder, without `-f` when it would pick that file anyway, so override files and
/// `.env` count as they do in a terminal.
/// `start`, `stop` and `restart` run in the background; the log and the shell are for a terminal.
public enum DockerCompose {
    static let fileNames = ["compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml"]

    /// The `-f` a file needs: none when Compose would pick it in its folder by itself.
    static func fileArguments(_ file: String) -> [String] {
        let url = URL(fileURLWithPath: file)
        let folder = url.deletingLastPathComponent().path
        let picked = fileNames.first { FileManager.default.fileExists(atPath: folder + "/" + $0) }
        return picked == url.lastPathComponent ? [] : ["-f", url.lastPathComponent]
    }

    /// An app opened from Finder has no shell `PATH`, so the usual places are tried.
    public static func executable() -> String? {
        let environment = ProcessInfo.processInfo.environment
        #if DEBUG
        if let path = environment["MACPULSE_DOCKER"] { return path }
        #endif
        let home = NSHomeDirectory()
        let folders = [
            "/usr/local/bin", "/opt/homebrew/bin", "\(home)/.docker/bin", "\(home)/.orbstack/bin",
            "/Applications/Docker.app/Contents/Resources/bin",
        ] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return folders.map { $0 + "/docker" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Reads the file only, so it works while Docker is not running.
    public static func serviceNames(of file: String) throws -> [String] {
        try run(["config", "--services"], file: file)
            .split(whereSeparator: \.isNewline).map(String.init)
            .filter(isValidName).sorted()
    }

    public static func containers(of file: String) throws -> [ComposeService] {
        parse(try run(["ps", "--all", "--format", "json"], file: file))
    }

    /// Creates the container when needed; pulling or building its image can take a long while.
    public static func start(_ service: String, of file: String) throws {
        _ = try run(["up", "--detach", "--", service], file: file, timeout: 1800)
    }

    /// Every service of the file.
    public static func startAll(of file: String) throws {
        _ = try run(["up", "--detach"], file: file, timeout: 1800)
    }

    public static func stop(_ service: String, of file: String) throws {
        _ = try run(["stop", "--", service], file: file, timeout: 120)
    }

    public static func restart(_ service: String, of file: String) throws {
        _ = try run(["restart", "--", service], file: file, timeout: 300)
    }

    /// `docker compose ps` prints one object per line, older versions one array. A service with
    /// several containers is one entry, running when any of them is.
    public static func parse(_ output: String) -> [ComposeService] {
        func object(_ text: some StringProtocol) -> Any? {
            try? JSONSerialization.jsonObject(with: Data(text.utf8))
        }
        let entries = object(output) as? [[String: Any]]
            ?? output.split(whereSeparator: \.isNewline).compactMap { object($0) as? [String: Any] }
        var services: [String: ComposeService] = [:]
        for entry in entries {
            guard let name = entry["Service"] as? String, isValidName(name) else { continue }
            var next = ComposeService(
                name: name, state: entry["State"] as? String, status: entry["Status"] as? String ?? ""
            )
            next.ports = (entry["Publishers"] as? [[String: Any]] ?? [])
                .compactMap { $0["PublishedPort"] as? Int }.filter { $0 > 0 }
            if let old = services[name] {
                let ports = old.ports + next.ports
                if old.isRunning { next = old }
                next.ports = ports
            }
            next.ports = Set(next.ports).sorted()
            services[name] = next
        }
        return services.values.sorted { $0.name < $1.name }
    }

    /// Every service the file declares, with its container's state when it has one. Containers of
    /// other files in the same folder are left out.
    public static func merge(names: [String], containers: [ComposeService]) -> [ComposeService] {
        let known = Dictionary(containers.map { ($0.name, $0) }) { first, _ in first }
        return Set(names).sorted().map { known[$0] ?? ComposeService(name: $0) }
    }

    /// Compose's own rule for service names; anything else never reaches a shell.
    public static func isValidName(_ name: String) -> Bool {
        name.first.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } == true
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }

    public static func logs(_ service: String, of file: String, docker: String) -> RunCommand {
        command("log", of: service, file: file, docker: docker, arguments: "logs --follow --tail 200 \(service)")
    }

    public static func shell(_ service: String, of file: String, docker: String) -> RunCommand {
        command(
            "shell", of: service, file: file, docker: docker,
            arguments: "exec \(service) sh -c 'command -v bash >/dev/null && exec bash || exec sh'"
        )
    }

    private static func command(
        _ kind: String, of service: String, file: String, docker: String, arguments: String
    ) -> RunCommand {
        let url = URL(fileURLWithPath: file)
        let options = fileArguments(file)
        return RunCommand(
            name: "\(service) · \(kind)" + (options.isEmpty ? "" : " · \(url.lastPathComponent)"),
            script: ([quoted(docker), "compose"] + options.map { $0 == "-f" ? $0 : quoted($0) } + [arguments])
                .joined(separator: " "),
            directory: url.deletingLastPathComponent().path, environment: [:]
        )
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Output goes to files, so a chatty command cannot block on a full pipe.
    private static func run(_ arguments: [String], file: String, timeout: TimeInterval = 20) throws -> String {
        guard FileManager.default.fileExists(atPath: file) else {
            throw DockerError(message: "File không còn ở đó.")
        }
        let folder = URL(fileURLWithPath: file).deletingLastPathComponent().path
        guard let docker = executable() else {
            throw DockerError(message: "Không tìm thấy lệnh docker. Hãy cài Docker Desktop hoặc OrbStack.")
        }
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appendingPathComponent("macpulse-docker-\(UUID().uuidString)")
        let out = base.appendingPathExtension("out"), err = base.appendingPathExtension("err")
        defer {
            try? manager.removeItem(at: out)
            try? manager.removeItem(at: err)
        }
        for url in [out, err] {
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: docker)
        process.arguments = ["compose"] + fileArguments(file) + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        var environment = ProcessInfo.processInfo.environment
        // Credential helpers and plugins sit beside docker; Docker Desktop keeps its own in the app,
        // and `config.json` may still name one after switching to another engine.
        environment["PATH"] = (environment["PATH"] ?? "/usr/bin:/bin") + ":/usr/local/bin:/opt/homebrew/bin:"
            + URL(fileURLWithPath: docker).deletingLastPathComponent().path
            + ":/Applications/Docker.app/Contents/Resources/bin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: err)
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        if ended.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            throw DockerError(message: "Docker không trả lời sau \(Int(timeout)) giây.")
        }
        func read(_ url: URL) -> String {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
            defer { try? handle.close() }
            return String(decoding: (try? handle.read(upToCount: 1_000_000)) ?? Data(), as: UTF8.self)
        }
        guard process.terminationStatus == 0 else {
            let text = read(err).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.contains("Cannot connect to the Docker daemon") || text.contains("failed to connect to the docker API") {
                throw DockerError(message: "Docker chưa chạy.")
            }
            throw DockerError(message: text.isEmpty ? "docker trả về lỗi \(process.terminationStatus)." : String(text.suffix(600)))
        }
        return read(out)
    }
}
