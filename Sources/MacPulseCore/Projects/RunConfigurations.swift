import Foundation

/// How a task asks to be shown: VS Code's `icon` and `presentation.group`.
public struct TaskAppearance: Equatable, Sendable {
    /// A codicon name, such as `server`.
    public var icon: String?
    /// A theme color name, such as `terminal.ansiRed`.
    public var color: String?
    /// Terminals of one group are shown side by side.
    public var group: String?

    public init(icon: String? = nil, color: String? = nil, group: String? = nil) {
        self.icon = icon
        self.color = color
        self.group = group
    }
}

/// A button: one task of `.vscode/tasks.json`, or one configuration of `launch.json`.
public struct RunItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case task, launch }
    public let kind: Kind
    public let name: String
    /// The root folder it came from, set only when a project has several.
    public var folder: String?
    public var id: String { (folder.map { "\($0)|" } ?? "") + "\(kind.rawValue):\(name)" }
}

/// A task with `"toolbarButton"` (MacPulse's own, `true` or the button's name):
/// run only by its own button, which shows its progress.
public struct ToolbarButton: Equatable, Sendable {
    public let task: String
    public let title: String
    /// The task's codicon name.
    public var icon: String?
    /// `presentation.close`: the terminal goes once the command succeeds.
    public var closesTerminal = false
}

/// What one new terminal runs.
public struct RunCommand: Equatable, Sendable {
    public let name: String
    public let script: String
    public let directory: String
    public let environment: [String: String]
    public var appearance = TaskAppearance()
    public var isFlutter = false
}

public enum RunConfigurationError: Error, LocalizedError, Equatable {
    case unsupported(String)
    case invalidLaunch, invalidFile
    case variable(String)
    case missingTask(String)
    case cycle(String)

    public var errorDescription: String? {
        switch self {
        case .invalidLaunch: "Không đọc được cấu hình chạy trong .vscode/launch.json."
        case .invalidFile: "Hãy mở một file có thể chạy trong dự án."
        case .unsupported(let what): "Chưa hỗ trợ \(what)."
        case .variable(let name): "Chưa thay được biến ${\(name)} (biến theo file cần mở file trước)."
        case .missingTask(let name): "Không tìm thấy task “\(name)”."
        case .cycle(let name): "Task “\(name)” phụ thuộc vòng vào chính nó."
        }
    }
}

/// Turns VS Code's task and launch files into shell commands. Nothing runs here,
/// and launch configurations run without a debugger.
public struct RunConfigurations: Equatable, Sendable {
    private var root = ""
    /// Folder paths by name, for `${workspaceFolder:name}`.
    private var folders: [String: String] = [:]
    private var tasksText = Data()
    private var launchText = Data()
    public private(set) var items: [RunItem] = []
    /// `runAllLabel` of `tasks.json`: what its "run all" button is called.
    public private(set) var runAllLabel: String?
    public private(set) var buttons: [ToolbarButton] = []
    /// Files that exist but could not be read.
    public private(set) var problems: [String] = []

    public init() {}

    public static func load(root: String, folders: [String: String] = [:]) -> RunConfigurations {
        var result = RunConfigurations()
        result.root = root
        result.folders = folders
        result.tasksText = result.read("tasks.json")
        result.launchText = result.read("launch.json")

        let title = (result.object(result.tasksText)["runAllLabel"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        result.runAllLabel = title?.isEmpty == false ? title : nil

        var items: [RunItem] = []
        for task in result.tasks where task["hide"] as? Bool != true {
            if let name = label(of: task) { items.append(RunItem(kind: .task, name: name)) }
        }
        var seenButtons = Set<String>()
        result.buttons = result.tasks.compactMap { task -> ToolbarButton? in
            guard task["hide"] as? Bool != true, let name = label(of: task),
                  let value = task["toolbarButton"] else { return nil }
            let custom = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard custom?.isEmpty == false || value as? Bool == true,
                  seenButtons.insert(name).inserted else { return nil }
            let close = (task["presentation"] as? [String: Any])?["close"] as? Bool
            return ToolbarButton(
                task: name, title: custom ?? name, icon: appearance(of: task).icon,
                closesTerminal: close == true
            )
        }
        let launch = result.object(result.launchText)
        for entry in dictionaries(launch["configurations"]) + dictionaries(launch["compounds"]) {
            if let name = entry["name"] as? String { items.append(RunItem(kind: .launch, name: name)) }
        }
        var seen = Set<String>()
        result.items = items.filter { seen.insert($0.id).inserted }
        return result
    }

    private mutating func read(_ file: String) -> Data {
        let url = URL(fileURLWithPath: root).appendingPathComponent(".vscode/\(file)")
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return Data() }
        guard size <= 1_000_000, let data = try? Data(contentsOf: url), Self.parse(data) != nil else {
            problems.append("Không đọc được .vscode/\(file)")
            return Data()
        }
        return data
    }

    // MARK: - JSON with comments

    static func parse(_ data: Data) -> [String: Any]? {
        let input = Array(data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...])
        var output: [UInt8] = []
        var index = 0
        var inString = false
        var comma: Int?
        while index < input.count {
            let byte = input[index]
            let next = index + 1 < input.count ? input[index + 1] : 0
            if inString {
                output.append(byte)
                if byte == UInt8(ascii: "\\"), index + 1 < input.count {
                    output.append(next)
                    index += 1
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
            } else if byte == UInt8(ascii: "/"), next == UInt8(ascii: "/") {
                while index < input.count, input[index] != UInt8(ascii: "\n") { index += 1 }
                continue
            } else if byte == UInt8(ascii: "/"), next == UInt8(ascii: "*") {
                index += 2
                while index + 1 < input.count,
                      !(input[index] == UInt8(ascii: "*") && input[index + 1] == UInt8(ascii: "/")) {
                    index += 1
                }
                index += 2
                continue
            } else {
                // A comma right before a closing bracket is allowed here, not in JSON.
                if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]"), let at = comma {
                    output[at] = UInt8(ascii: " ")
                }
                if byte == UInt8(ascii: ",") {
                    comma = output.count
                } else if ![9, 10, 13, 32].contains(byte) {
                    comma = nil
                }
                if byte == UInt8(ascii: "\"") { inString = true }
                output.append(byte)
            }
            index += 1
        }
        return (try? JSONSerialization.jsonObject(with: Data(output))) as? [String: Any]
    }

    private func object(_ data: Data) -> [String: Any] {
        Self.parse(data) ?? [:]
    }

    private static func dictionaries(_ value: Any?) -> [[String: Any]] {
        value as? [[String: Any]] ?? []
    }

    /// Tasks with the file's shared and macOS settings merged in.
    private var tasks: [[String: Any]] {
        let file = object(tasksText)
        var shared = file
        shared["tasks"] = nil
        shared = Self.merged(shared)
        return Self.dictionaries(file["tasks"]).map { task in
            var result = Self.merged(task)
            if let options = shared["options"] as? [String: Any] {
                result["options"] = options.merging(result["options"] as? [String: Any] ?? [:]) { $1 }
            }
            return result
        }
    }

    private static func merged(_ entry: [String: Any]) -> [String: Any] {
        guard let mac = entry["osx"] as? [String: Any] else { return entry }
        return entry.merging(mac) { $1 }
    }

    private static func appearance(of task: [String: Any]) -> TaskAppearance {
        let icon = task["icon"] as? [String: Any]
        return TaskAppearance(
            icon: icon?["id"] as? String,
            color: icon?["color"] as? String,
            group: (task["presentation"] as? [String: Any])?["group"] as? String
        )
    }

    /// How the task of this name is shown, or nil when the file has none.
    public func appearance(ofTask name: String) -> TaskAppearance? {
        tasks.first { Self.label(of: $0) == name }.map(Self.appearance)
    }

    private static func label(of task: [String: Any]) -> String? {
        if let label = task["label"] as? String ?? task["taskName"] as? String { return label }
        guard task["type"] as? String == "npm", let script = task["script"] as? String else { return nil }
        let path = (task["path"] as? String).map { " - \($0)" } ?? ""
        return "npm: \(script)\(path)"
    }

    // MARK: - Commands

    private struct Step {
        var name: String
        var command: String
        var directory: String
        var environment: [String: String] = [:]
        var isBackground = false
        var appearance = TaskAppearance()
        var isFlutter = false
    }

    /// One entry per terminal to open.
    public func commands(for item: RunItem, activeFile: String? = nil) throws -> [RunCommand] {
        let context = Context(root: root, folders: folders, activeFile: activeFile)
        switch item.kind {
        case .task:
            return try commands(task: item.name, context, [])
        case .launch:
            let launch = object(launchText)
            let configurations = Self.dictionaries(launch["configurations"]).map(Self.merged)
            func run(_ name: String) throws -> [RunCommand] {
                guard let entry = configurations.first(where: { $0["name"] as? String == name }) else {
                    throw RunConfigurationError.unsupported("cấu hình “\(name)”")
                }
                return terminals(try steps(launch: entry, name: name, context), named: name)
            }
            if configurations.contains(where: { $0["name"] as? String == item.name }) {
                return try run(item.name)
            }
            let compound = Self.dictionaries(launch["compounds"]).first { $0["name"] as? String == item.name }
            var before: [RunCommand] = []
            if let task = compound?["preLaunchTask"] as? String {
                before = try commands(task: task, context, [])
            }
            return try before + (compound?["configurations"] as? [String] ?? []).flatMap(run)
        }
    }

    /// Every task of `tasks.json`, one entry per terminal. Tasks that another
    /// task depends on are left to it, so nothing is started twice.
    public func commandsForAllTasks(activeFile: String? = nil) throws -> [RunCommand] {
        let needed = Set(tasks.flatMap(Self.dependencies))
        let alone = Set(buttons.map(\.task))
        let names = items.filter { $0.kind == .task && !needed.contains($0.name) && !alone.contains($0.name) }
        var seen = Set<String>()
        return try names
            .flatMap { try commands(for: $0, activeFile: activeFile) }
            .filter { seen.insert($0.name).inserted }
    }

    /// A task that only groups others with `"dependsOrder": "parallel"` gives each
    /// of them its own terminal. A task with its own command waits for its
    /// dependencies, so those stay chained.
    private func commands(task name: String, _ context: Context, _ visited: Set<String>) throws -> [RunCommand] {
        guard let task = tasks.first(where: { Self.label(of: $0) == name }),
              task["dependsOrder"] as? String == "parallel",
              task["command"] == nil, task["script"] == nil
        else { return terminals(try steps(task: name, context, visited), named: name) }
        guard !visited.contains(name) else { throw RunConfigurationError.cycle(name) }

        var seen = Set<String>()
        return try Self.dependencies(of: task)
            .flatMap { try commands(task: $0, context, visited.union([name])) }
            .filter { seen.insert($0.name).inserted }
    }

    private static func dependencies(of task: [String: Any]) -> [String] {
        (task["dependsOn"] as? String).map { [$0] } ?? task["dependsOn"] as? [String] ?? []
    }

    /// Steps run one after another in one terminal. Ones that never end, such as
    /// watchers, get their own terminal so the rest is not left waiting.
    private func terminals(_ steps: [Step], named name: String) -> [RunCommand] {
        var result = steps.dropLast().filter(\.isBackground).map {
            RunCommand(
                name: $0.name, script: $0.command, directory: $0.directory,
                environment: $0.environment, appearance: $0.appearance
            )
        }
        let chain = steps.enumerated()
            .filter { !$0.element.isBackground || $0.offset == steps.count - 1 }
            .map(\.element)
        guard let first = chain.first else { return result }
        if chain.count == 1 {
            result.append(RunCommand(
                name: name, script: first.command,
                directory: first.directory, environment: first.environment, appearance: first.appearance, isFlutter: first.isFlutter
            ))
        } else {
            let script = chain.map { step in
                var parts = ["cd \(Self.quote(step.directory))"]
                parts += step.environment.sorted { $0.key < $1.key }
                    .map { "export \($0.key)=\(Self.quote($0.value))" }
                parts.append(step.command)
                return "(\(parts.joined(separator: " && ")))"
            }.joined(separator: " && ")
            result.append(RunCommand(
                name: name, script: script, directory: root, environment: [:],
                appearance: chain[chain.count - 1].appearance, isFlutter: chain.last?.isFlutter == true
            ))
        }
        return result
    }

    private func steps(task name: String, _ context: Context, _ visited: Set<String>) throws -> [Step] {
        guard let task = tasks.first(where: { Self.label(of: $0) == name }) else {
            throw RunConfigurationError.missingTask(name)
        }
        guard !visited.contains(name) else { throw RunConfigurationError.cycle(name) }

        let dependencies = Self.dependencies(of: task)
        var steps = try dependencies.flatMap { try self.steps(task: $0, context, visited.union([name])) }

        let options = task["options"] as? [String: Any] ?? [:]
        var directory = try (options["cwd"] as? String).map { try context.path($0) } ?? root
        let environment = try context.environment(options["env"])
        let type = task["type"] as? String ?? "process"
        var command: String?

        if type == "npm", let script = task["script"] as? String {
            if let path = task["path"] as? String { directory = try context.path(path) }
            command = "\(packageManager(directory)) run \(Self.quote(script))"
        } else if let program = try Self.value(task["command"], context) {
            let arguments = try (task["args"] as? [Any] ?? []).compactMap { try Self.value($0, context) }
            if type == "process" {
                command = ([program] + arguments).map(Self.quote).joined(separator: " ")
            } else {
                // A shell task's command line is shell text; only spaced arguments are quoted.
                command = ([program] + arguments.map {
                    $0.contains(where: { $0.isWhitespace }) ? Self.quote($0) : $0
                }).joined(separator: " ")
            }
        }

        if let command {
            var step = Step(name: name, command: command, directory: directory, environment: environment)
            step.isBackground = task["isBackground"] as? Bool ?? false
            step.appearance = Self.appearance(of: task)
            steps.append(step)
        } else if dependencies.isEmpty {
            throw RunConfigurationError.unsupported("task loại “\(type)”")
        }
        return steps
    }

    private func steps(launch entry: [String: Any], name: String, _ context: Context) throws -> [Step] {
        guard entry["request"] as? String != "attach" else {
            throw RunConfigurationError.unsupported("cấu hình kiểu attach")
        }
        let type = entry["type"] as? String ?? ""
        var directory = try (entry["cwd"] as? String).map { try context.path($0) } ?? root
        let program = try (entry["program"] as? String).map { try context.expand($0) }
        let runtime = try (entry["runtimeExecutable"] as? String).map { try context.expand($0) }
        func list(_ key: String) throws -> [String] {
            if let text = entry[key] as? String { return [try context.expand(text)] }
            return try (entry[key] as? [String] ?? []).map { try context.expand($0) }
        }
        let arguments = try list("args")
        var words: [String] = []
        var line: String?
        var isFlutter = false

        switch type {
        case "node-terminal":
            line = try (entry["command"] as? String).map { try context.expand($0) }
        case "node", "pwa-node":
            words = try [runtime ?? "node"] + list("runtimeArgs") + [program].compactMap { $0 } + arguments
        case "python", "debugpy":
            let python = try (entry["python"] as? String).map { try context.expand($0) } ?? "python3"
            if let module = entry["module"] as? String {
                words = [python, "-m", module] + arguments
            } else if let program {
                words = [python, program] + arguments
            }
        case "go":
            words = ["go", "run", program ?? "."] + arguments
        case "dart", "flutter":
            if entry["cwd"] == nil, let program {
                let path = program.hasPrefix("/") ? program : root + "/" + program
                directory = dartPackage(for: path) ?? directory
            }
            let target = program.map { path in
                directory != root && entry["cwd"] == nil && !path.hasPrefix("/") ? root + "/" + path : path
            }
            if type == "flutter" || Self.isFlutterPackage(directory) {
                isFlutter = true
                words = ["flutter", "run"]
                if let mode = entry["flutterMode"] as? String, mode != "debug" { words.append("--\(mode)") }
                if let device = entry["deviceId"] as? String { words += ["-d", device] }
                words += try list("toolArgs")
                if let target { words += ["-t", target] }
            } else {
                words = try ["dart", "run"] + list("toolArgs") + [target].compactMap { $0 } + arguments
            }
        case "swift":
            if let target = entry["target"] as? String {
                words = ["swift", "run", target] + arguments
            } else if let program {
                words = [program] + arguments
            }
        case "lldb", "codelldb", "cppdbg":
            if let program { words = [program] + arguments }
        default:
            if let runtime {
                words = try [runtime] + list("runtimeArgs") + [program].compactMap { $0 } + arguments
            }
        }
        if line == nil, !words.isEmpty { line = words.map(Self.quote).joined(separator: " ") }
        guard let line else { throw RunConfigurationError.unsupported("cấu hình loại “\(type)”") }

        var environment: [String: String] = [:]
        if let file = entry["envFile"] as? String {
            environment = Self.environmentFile(try context.path(file))
        }
        environment.merge(try context.environment(entry["env"])) { $1 }
        if !directory.hasPrefix("/") { directory = root }

        var result: [Step] = []
        if let task = entry["preLaunchTask"] as? String {
            result = try steps(task: task, context, [])
        }
        result.append(Step(name: name, command: line, directory: directory, environment: environment,
                           isFlutter: isFlutter))
        return result
    }

    private func packageManager(_ directory: String) -> String {
        let manager = FileManager.default
        if manager.fileExists(atPath: directory + "/pnpm-lock.yaml") { return "pnpm" }
        if manager.fileExists(atPath: directory + "/yarn.lock") { return "yarn" }
        return "npm"
    }

    private static func environmentFile(_ path: String) -> [String: String] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].hasPrefix("#") else { continue }
            result[parts[0]] = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return result
    }

    /// A command or argument is text, or `{ "value": …, "quoting": … }`.
    private static func value(_ raw: Any?, _ context: Context) throws -> String? {
        let text = raw as? String ?? (raw as? [String: Any])?["value"] as? String
        return try text.map { try context.expand($0) }
    }

    static func quote(_ word: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./:=@+,")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(safe.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private struct Context {
        let root: String
        let folders: [String: String]
        let activeFile: String?

        /// An expanded path; relative ones start at the project folder.
        func path(_ text: String) throws -> String {
            let path = try expand(text)
            return path.hasPrefix("/") ? path : root + "/" + path
        }

        func environment(_ raw: Any?) throws -> [String: String] {
            var result: [String: String] = [:]
            for (key, value) in raw as? [String: Any] ?? [:] {
                // Keys end up in a shell line, so only real variable names pass.
                guard key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
                      let text = value as? String ?? (value as? NSNumber)?.stringValue
                else { continue }
                result[key] = try expand(text)
            }
            return result
        }

        func expand(_ text: String) throws -> String {
            var rest = text[...]
            var result = ""
            while let start = rest.range(of: "${"),
                  let end = rest.range(of: "}", range: start.upperBound..<rest.endIndex) {
                result += rest[..<start.lowerBound]
                result += try value(of: String(rest[start.upperBound..<end.lowerBound]))
                rest = rest[end.upperBound...]
            }
            return result + rest
        }

        /// Names VS Code fills in itself. One that cannot be filled here is an
        /// error rather than an empty string in a command.
        private static let editorVariables: Set<String> = [
            "file", "relativeFile", "relativeFileDirname", "fileBasename", "fileBasenameNoExtension",
            "fileDirname", "fileDirnameBasename", "fileExtname", "fileWorkspaceFolder",
            "lineNumber", "columnNumber", "selectedText", "execPath", "defaultBuildTask",
        ]

        private func value(of name: String) throws -> String {
            let environment = ProcessInfo.processInfo.environment
            switch name {
            case "workspaceFolder", "workspaceRoot", "cwd": return root
            case "workspaceFolderBasename": return URL(fileURLWithPath: root).lastPathComponent
            case "userHome": return NSHomeDirectory()
            case "pathSeparator", "/": return "/"
            default: break
            }
            if name.hasPrefix("workspaceFolder:"),
               let folder = folders[String(name.dropFirst("workspaceFolder:".count))] { return folder }
            // Not a VS Code name, such as ${SHELL} or ${PORT}: VS Code leaves it
            // for the shell to expand.
            if !name.contains(":"), !Self.editorVariables.contains(name) { return "${\(name)}" }
            if name.hasPrefix("env:") { return environment[String(name.dropFirst(4))] ?? "" }
            if let activeFile {
                let url = URL(fileURLWithPath: activeFile)
                switch name {
                case "file": return activeFile
                case "relativeFile":
                    return activeFile.hasPrefix(root + "/") ? String(activeFile.dropFirst(root.count + 1)) : activeFile
                case "fileBasename": return url.lastPathComponent
                case "fileBasenameNoExtension": return url.deletingPathExtension().lastPathComponent
                case "fileDirname": return url.deletingLastPathComponent().path
                case "fileDirnameBasename": return url.deletingLastPathComponent().lastPathComponent
                case "relativeFileDirname":
                    let directory = url.deletingLastPathComponent().path
                    if directory == root { return "." }
                    return directory.hasPrefix(root + "/") ? String(directory.dropFirst(root.count + 1)) : directory
                case "fileWorkspaceFolder":
                    return folders.values.filter { activeFile.hasPrefix($0 + "/") }
                        .max { $0.count < $1.count } ?? root
                case "fileExtname": return url.pathExtension.isEmpty ? "" : "." + url.pathExtension
                default: break
                }
            }
            throw RunConfigurationError.variable(name)
        }
    }
}

extension RunConfigurations {
    /// No launch.json means the editor can supply the target. A broken or
    /// empty launch file must never silently run something else.
    public func launchItems() throws -> [RunItem] {
        let launches = items.filter { $0.kind == .launch }
        if launches.isEmpty, FileManager.default.fileExists(atPath: root + "/.vscode/launch.json") {
            throw RunConfigurationError.invalidLaunch
        }
        return launches
    }

    private static func isFlutterPackage(_ directory: String) -> Bool {
        let manifest = URL(fileURLWithPath: directory).appendingPathComponent("pubspec.yaml")
        guard case .text(let yaml) = ProjectFiles.read(manifest, maxBytes: 256_000) else { return false }
        return yaml.split(whereSeparator: \.isNewline).contains { line in
            let content = line.prefix { $0 != "#" }.split(separator: ":", maxSplits: 1)
            return content.count == 2 && content[0].trimmingCharacters(in: .whitespaces) == "sdk"
                && content[1].trimmingCharacters(in: .whitespaces) == "flutter"
        }
    }

    /// The nearest pubspec owns a Dart file, including in a monorepo.
    private func dartPackage(for path: String) -> String? {
        var folder = URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent()
        while folder.path == root || folder.path.hasPrefix(root + "/") {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("pubspec.yaml").path) {
                return folder.path
            }
            if folder.path == root { break }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    public func fileCommand(_ path: String) throws -> RunCommand {
        let url = URL(fileURLWithPath: path)
        guard path.hasPrefix(root + "/"), !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw RunConfigurationError.invalidFile
        }
        let runner: String
        let language: String
        switch url.pathExtension.lowercased() {
        case "py", "pyw": (language, runner) = ("Python", "python3")
        case "js", "mjs", "cjs": (language, runner) = ("JavaScript", "node")
        case "ts", "mts", "cts": (language, runner) = ("TypeScript", "node")
        case "swift": (language, runner) = ("Swift", "swift")
        case "sh": (language, runner) = ("Shell", "/bin/sh")
        case "bash": (language, runner) = ("Bash", "/bin/bash")
        case "zsh": (language, runner) = ("Zsh", "/bin/zsh")
        case "rb": (language, runner) = ("Ruby", "ruby")
        case "php": (language, runner) = ("PHP", "php")
        case "go": (language, runner) = ("Go", "go run")
        case "dart":
            if let package = dartPackage(for: path), Self.isFlutterPackage(package) {
                return RunCommand(name: "Flutter", script: "flutter run -t " + Self.quote(path),
                                  directory: package, environment: [:], isFlutter: true)
            }
            (language, runner) = ("Dart", "dart run")
        case "java": (language, runner) = ("Java", "java")
        default: throw RunConfigurationError.unsupported("chạy trực tiếp “\(url.lastPathComponent)”")
        }
        return RunCommand(name: language, script: runner + " " + Self.quote(path),
                          directory: root, environment: [:])
    }
}

/// Flutter's interactive runner consumes one byte without a trailing newline.
public enum FlutterAction: String, Sendable {
    case reload = "r"
    case restart = "R"

    public var input: Data { Data(rawValue.utf8) }

    public func advertised(in output: Data) -> Bool {
        output.range(of: Data((self == .restart ? "Hot restart." : "Hot reload.").utf8)) != nil
    }
}
