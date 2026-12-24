import Foundation
import Testing
@testable import MacPulseCore

@Suite("VS Code run configurations")
struct RunConfigurationsTests {
    private func project(tasks: String, launch: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent(".vscode")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try tasks.write(to: folder.appendingPathComponent("tasks.json"), atomically: true, encoding: .utf8)
        try launch.write(to: folder.appendingPathComponent("launch.json"), atomically: true, encoding: .utf8)
        return root
    }

    @Test("Comments, trailing commas, dependencies and variables")
    func commands() throws {
        let root = try project(tasks: """
        {
          // comment
          "version": "2.0.0",
          "tasks": [
            { "label": "watch", "type": "shell", "command": "tsc -w", "isBackground": true },
            { "label": "build", "type": "shell", "command": "make", "args": ["a b", "// not a comment"], },
            { "label": "all", "dependsOn": ["watch", "build"] },
            { "type": "npm", "script": "dev" }, /* block */
          ],
        }
        """, launch: """
        { "configurations": [
            { "name": "Server", "type": "node", "request": "launch",
              "program": "${workspaceFolder}/s.js", "env": { "PORT": "1" }, "preLaunchTask": "build" },
            { "name": "Attach", "type": "node", "request": "attach" },
            { "name": "File", "type": "python", "request": "launch", "program": "${file}" }
        ] }
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        let loaded = RunConfigurations.load(root: root.path)
        #expect(loaded.problems.isEmpty)
        #expect(loaded.items.map(\.name) == ["watch", "build", "all", "npm: dev", "Server", "Attach", "File"])

        let all = try loaded.commands(for: loaded.items[2])
        #expect(all.map(\.name) == ["watch", "all"])
        #expect(all[1].script == "make 'a b' '// not a comment'")

        let server = try loaded.commands(for: loaded.items[4])
        #expect(server.count == 1)
        #expect(server[0].script.contains("make 'a b'"))
        #expect(server[0].script.hasSuffix("export PORT=1 && node \(root.path)/s.js)"))

        #expect(throws: RunConfigurationError.self) { try loaded.commands(for: loaded.items[5]) }
        #expect(throws: RunConfigurationError.variable("file")) {
            try loaded.commands(for: loaded.items[6])
        }
        #expect(try loaded.commands(for: loaded.items[6], activeFile: "/x/it's.py")[0].script
            == "python3 '/x/it'\\''s.py'")
    }

    @Test("Parallel dependencies get a terminal each")
    func parallel() throws {
        let root = try project(tasks: """
        { "tasks": [
            { "label": "api", "type": "shell", "command": "serve" },
            { "label": "app", "type": "shell", "command": "run" },
            { "label": "both", "dependsOn": ["api", "app"], "dependsOrder": "parallel" },
            { "label": "all", "dependsOn": ["both", "api"], "dependsOrder": "parallel" }
        ] }
        """, launch: "{}")
        defer { try? FileManager.default.removeItem(at: root) }
        let loaded = RunConfigurations.load(root: root.path)

        for item in loaded.items.suffix(2) {
            let commands = try loaded.commands(for: item)
            #expect(commands.map(\.name) == ["api", "app"])
            #expect(commands.map(\.script) == ["serve", "run"])
        }
    }

    @Test("A broken file is reported, a missing one is not")
    func problems() throws {
        let root = try project(tasks: "{ nope", launch: "{}")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(RunConfigurations.load(root: root.path).problems.count == 1)
        #expect(RunConfigurations.load(root: root.path + "/none").problems.isEmpty)
    }
}
