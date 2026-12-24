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

    @Test("Members of a group are listed together")
    func clusters() {
        let items = [("a", "x"), ("b", nil), ("c", "x"), ("d", nil)] as [(String, String?)]
        let clusters = TerminalGrouping.clusters(items) { $0.1 }
        #expect(clusters.map { $0.map(\.0) } == [["a", "c"], ["b"], ["d"]])
    }
}
