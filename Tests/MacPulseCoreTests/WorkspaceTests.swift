import Foundation
import Testing
@testable import MacPulseCore

private func makeFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("macpulse-workspace-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.standardizedFileURL
}

private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

@Suite("VS Code workspace")
struct VSCodeWorkspaceTests {
    @Test("Reads folders relative to the file, with comments, names and duplicates")
    func folders() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("ws/shop.code-workspace")
        try write("""
        {
          // comment
          "folders": [
            { "path": "../api/" },
            { "path": "web", "name": "Frontend" },
            { "path": "/tmp/elsewhere" },
            { "path": "./web" },
            { "uri": "ssh://host/app" },
          ],
          "settings": {}
        }
        """, to: file)

        let folders = try VSCodeWorkspace.folders(at: file.path)
        #expect(folders.map(\.name) == ["api", "Frontend", "elsewhere"])
        #expect(folders.map(\.path) == [root.path + "/api", root.path + "/ws/web", "/tmp/elsewhere"])

        let project = DevProject(path: file.path)
        #expect(project.isWorkspace)
        #expect(project.name == "shop")
        #expect(try project.loadFolders() == folders)
    }

    @Test("Rejects a broken file and one without folders, and leaves folders alone")
    func failures() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.code-workspace")
        #expect(throws: VSCodeWorkspaceError.unreadable) { try VSCodeWorkspace.folders(at: file.path) }
        try write("not json", to: file)
        #expect(throws: VSCodeWorkspaceError.unreadable) { try VSCodeWorkspace.folders(at: file.path) }
        try write("{\"folders\": []}", to: file)
        #expect(throws: VSCodeWorkspaceError.noFolders) { try VSCodeWorkspace.folders(at: file.path) }

        let folder = DevProject(path: root.path)
        #expect(!folder.isWorkspace)
        #expect(try folder.loadFolders() == [WorkspaceFolder(path: root.path)])
    }

    @Test("Tasks can point at another folder of the workspace")
    func folderVariable() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("""
        { "tasks": [ { "label": "go", "type": "shell",
          "command": "ls", "options": { "cwd": "${workspaceFolder:web}" } } ] }
        """, to: root.appendingPathComponent(".vscode/tasks.json"))

        let configurations = RunConfigurations.load(root: root.path, folders: ["web": "/tmp/web"])
        let item = try #require(configurations.items.first)
        #expect(try configurations.commands(for: item).first?.directory == "/tmp/web")
    }
}

@Suite("Task variables")
struct TaskVariableTests {
    private func command(_ line: String, activeFile: String? = nil, in root: URL) throws -> String? {
        try write("""
        { "tasks": [ { "label": "t", "type": "shell", "command": "\(line)" } ] }
        """, to: root.appendingPathComponent(".vscode/tasks.json"))
        let configurations = RunConfigurations.load(root: root.path)
        let item = try #require(configurations.items.first)
        return try configurations.commands(for: item, activeFile: activeFile).first?.script
    }

    @Test("Shell variables are left to the shell; unknown editor ones fail")
    func variables() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(try command("cd ${workspaceFolder} && exec ${SHELL}", in: root)
            == "cd \(root.path) && exec ${SHELL}")
        #expect(try command("echo ${relativeFileDirname}", activeFile: root.path + "/a/b.txt", in: root) == "echo a")
        #expect(throws: RunConfigurationError.variable("file")) { try command("echo ${file}", in: root) }
        #expect(throws: RunConfigurationError.variable("input:x")) { try command("echo ${input:x}", in: root) }
    }
}

@Suite("Task terminals")
struct TaskTerminalGroupingTests {
    @Test("Run all leaves dependencies to their parent and keeps icons and groups")
    func runAll() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("""
        { "tasks": [
          { "label": "all", "dependsOn": ["a", "b"], "dependsOrder": "parallel" },
          { "label": "a", "type": "shell", "command": "ls",
            "icon": { "id": "server", "color": "terminal.ansiRed" },
            "presentation": { "group": "dev" } },
          { "label": "b", "type": "shell", "command": "ls" },
          { "label": "alone", "type": "shell", "command": "ls" }
        ] }
        """, to: root.appendingPathComponent(".vscode/tasks.json"))

        let commands = try RunConfigurations.load(root: root.path).commandsForAllTasks()
        #expect(commands.map(\.name) == ["a", "b", "alone"])
        #expect(commands[0].appearance == TaskAppearance(icon: "server", color: "terminal.ansiRed", group: "dev"))
    }

    @Test("tasks.json may name the run all button")
    func runAllLabel() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(".vscode/tasks.json")

        try write(#"{ "runAllLabel": " Khởi động dev ", "tasks": [] }"#, to: file)
        #expect(RunConfigurations.load(root: root.path).runAllLabel == "Khởi động dev")
        try write(#"{ "runAllLabel": "  ", "tasks": [] }"#, to: file)
        #expect(RunConfigurations.load(root: root.path).runAllLabel == nil)
    }

    @Test("A toolbar button's task is left out of run all")
    func toolbarButtons() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("""
        { "tasks": [
          { "label": "build", "type": "shell", "command": "make", "toolbarButton": "Build",
            "icon": { "id": "tools" }, "presentation": { "close": true } },
          { "label": "lint", "type": "shell", "command": "ls", "toolbarButton": true },
          { "label": "off", "type": "shell", "command": "ls", "toolbarButton": false },
          { "label": "server", "type": "shell", "command": "ls" }
        ] }
        """, to: root.appendingPathComponent(".vscode/tasks.json"))

        let loaded = RunConfigurations.load(root: root.path)
        #expect(loaded.buttons == [
            ToolbarButton(task: "build", title: "Build", icon: "tools", closesTerminal: true),
            ToolbarButton(task: "lint", title: "lint"),
        ])
        #expect(try loaded.commandsForAllTasks().map(\.name) == ["off", "server"])
    }

    @Test("A button run survives a restart and records how its command ended")
    func buttonRuns() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ButtonRunStore(directory: root.appendingPathComponent("it's runs"))
        let run = ButtonRun(terminalID: UUID(), projectID: UUID(), itemID: "button:x:build", title: "Build")
        try store.save(run)
        #expect(store.load() == [run])
        #expect(store.exitStatus(of: run.terminalID) == nil)

        for shell in ["/bin/zsh", "/bin/bash"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-c", store.wrap("(exit 3)", terminalID: run.terminalID)]
            try process.run()
            process.waitUntilExit()
            #expect(store.exitStatus(of: run.terminalID) == 3)
        }
        store.remove(run.terminalID)
        #expect(store.load().isEmpty)

        // The wish to close outlives a restart, and records saved before it still load.
        let closing = ButtonRun(
            terminalID: UUID(), projectID: UUID(), itemID: "button:x:build", title: "Build", closesTerminal: true
        )
        try store.save(closing)
        #expect(store.load() == [closing])
        let old = #"{"terminalID":"\#(UUID())","projectID":"\#(UUID())","itemID":"i","title":"t"}"#
        #expect(try JSONDecoder().decode(ButtonRun.self, from: Data(old.utf8)).closesTerminal == nil)
    }

    @Test("Members of a group are listed together")
    func clusters() {
        let items = [("a", "x"), ("b", nil), ("c", "x"), ("d", nil)] as [(String, String?)]
        let clusters = TerminalGrouping.clusters(items) { $0.1 }
        #expect(clusters.map { $0.map(\.0) } == [["a", "c"], ["b"], ["d"]])
    }
}

@Suite("Editing a VS Code workspace")
struct VSCodeWorkspaceEditingTests {
    private let original = """
    {
      // keep me
      "settings": { "folders": [], "a": "[/*" },
      "folders": [
        { "path": "api" }, // the server
        { "path": "web", "name": "Frontend" }
      ],
      "tasks": { "version": "2.0.0" }
    }
    """

    private func workspace(_ text: String) throws -> (root: URL, file: URL) {
        let root = try makeFolder()
        let file = root.appendingPathComponent("shop.code-workspace")
        try write(text, to: file)
        return (root, file)
    }

    private func names(_ file: URL) throws -> [String] {
        try VSCodeWorkspace.folders(at: file.path).map(\.name)
    }

    @Test("Adds relative to the file, once, and leaves the rest as written")
    func add() throws {
        let (root, file) = try workspace(original)
        defer { try? FileManager.default.removeItem(at: root) }
        let mobile = root.appendingPathComponent("mobile").path
        try VSCodeWorkspace.add([mobile, root.appendingPathComponent("api").path, mobile], toFileAt: file.path)

        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text == original.replacingOccurrences(
            of: "\"Frontend\" }", with: "\"Frontend\" },\n    { \"path\": \"mobile\" }"
        ))
        #expect(try names(file) == ["api", "Frontend", "mobile"])
    }

    @Test("Removes the first, middle or last folder and keeps comments")
    func remove() throws {
        for folder in ["api", "web", "mobile"] {
            let (root, file) = try workspace(original)
            defer { try? FileManager.default.removeItem(at: root) }
            try VSCodeWorkspace.add([root.appendingPathComponent("mobile").path], toFileAt: file.path)
            try VSCodeWorkspace.remove(root.appendingPathComponent(folder).path, fromFileAt: file.path)

            let expected = ["api": ["Frontend", "mobile"], "web": ["api", "mobile"], "mobile": ["api", "Frontend"]]
            #expect(try names(file) == expected[folder])
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.contains("// keep me") && text.contains("// the server") && text.contains("\"version\""))
        }
    }

    @Test("Keeps the last folder, and handles trailing commas and empty lists")
    func edges() throws {
        let (root, file) = try workspace(#"{ "folders": [ { "path": "a" }, ] }"#)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: VSCodeWorkspaceError.noFolders) {
            try VSCodeWorkspace.remove(root.appendingPathComponent("a").path, fromFileAt: file.path)
        }
        try VSCodeWorkspace.add([root.appendingPathComponent("b").path], toFileAt: file.path)
        #expect(try names(file) == ["a", "b"])

        try write(#"{ "folders": [] }"#, to: file)
        try VSCodeWorkspace.add([root.appendingPathComponent("c").path], toFileAt: file.path)
        #expect(try names(file) == ["c"])
    }

    @Test("Creates a workspace with paths VS Code understands")
    func create() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("ws/new.code-workspace")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let folders = [root.appendingPathComponent("api").path, file.deletingLastPathComponent().path]
        try VSCodeWorkspace.create(at: file.path, folders: folders)

        #expect(try VSCodeWorkspace.folders(at: file.path).map(\.path) == folders)
        #expect(try String(contentsOf: file, encoding: .utf8).contains("\"../api\""))
    }
}
