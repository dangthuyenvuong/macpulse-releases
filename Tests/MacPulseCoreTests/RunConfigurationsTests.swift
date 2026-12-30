import Foundation
import Testing
@testable import MacPulseCore

@Suite("VS Code run configurations")
struct RunConfigurationsTests {
    @Test("Flutter hot restart and reload use distinct raw terminal inputs")
    func flutterActions() {
        #expect(FlutterAction.reload.input == Data([114]))
        #expect(FlutterAction.restart.input == Data([82]))
        let output = Data("r Hot reload.".utf8)
        #expect(FlutterAction.reload.advertised(in: output))
        #expect(!FlutterAction.restart.advertised(in: output))
        #expect(FlutterAction.restart.advertised(in: Data("R Hot restart.".utf8)))
    }

    @Test("Flutter launch and editor fallback use the containing package, plain Dart stays Dart")
    func flutterRun() throws {
        let root = try project(tasks: #"{"tasks":[{"label":"prepare","command":"echo"}]}"#, launch: """
        {"configurations":[{"name":"App","type":"dart","program":"mobile/lib/main.dart",
          "deviceId":"macos","preLaunchTask":"prepare"}]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("mobile")
        let lib = app.appendingPathComponent("lib")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        let file = lib.appendingPathComponent("main.dart")
        try Data().write(to: file)
        let config = RunConfigurations.load(root: root.path)
        let manifest = app.appendingPathComponent("pubspec.yaml")
        try "name: demo\n# sdk: flutter".write(to: manifest, atomically: true, encoding: .utf8)
        let dart = try config.fileCommand(file.path)
        #expect(!dart.isFlutter)
        #expect(dart.name == "Dart")
        #expect(dart.script.hasPrefix("dart run "))
        try "dependencies:\n  flutter:\n    sdk: flutter".write(to: manifest, atomically: true, encoding: .utf8)
        let direct = try config.fileCommand(file.path)
        #expect(direct.isFlutter)
        #expect(direct.name == "Flutter")
        #expect(direct.directory == app.path)
        #expect(direct.script == "flutter run -t \(RunConfigurations.quote(file.path))")
        let item = try #require(config.launchItems().first)
        let launch = try #require(config.commands(for: item).last)
        #expect(launch.isFlutter)
        #expect(launch.name == "App")
        #expect(launch.script.contains("flutter run -d macos -t \(RunConfigurations.quote(file.path))"))
    }

    @Test("Run and Debug prefers launch entries, never tasks or a malformed launch file")
    func launchChoices() throws {
        let root = try project(tasks: #"{"tasks":[{"label":"build","command":"make"}]}"#, launch: """
        {"configurations":[{"name":"Python","type":"python","program":"${file}"}],
         "compounds":[{"name":"Both","configurations":["Python"]}]}
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        let config = RunConfigurations.load(root: root.path)
        let choices = try config.launchItems()
        #expect(choices.map(\.name) == ["Python", "Both"])
        let launch = root.appendingPathComponent(".vscode/launch.json")
        for text in ["{", "{}"] {
            try text.write(to: launch, atomically: true, encoding: .utf8)
            #expect(throws: RunConfigurationError.invalidLaunch) {
                try RunConfigurations.load(root: root.path).launchItems()
            }
        }
        try FileManager.default.removeItem(at: launch)
        #expect(try RunConfigurations.load(root: root.path).launchItems().isEmpty)
    }

    @Test("Running an editor file quotes its full path and rejects non-code files")
    func runFile() throws {
        let root = try project(tasks: "{}", launch: "{}")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = RunConfigurations.load(root: root.path)
        let file = root.appendingPathComponent("user's $(echo test).PY")
        try Data().write(to: file)
        let command = try config.fileCommand(file.path)
        #expect(command.directory == root.path)
        #expect(command.name == "Python")
        #expect(command.script == "python3 '\(root.path)/user'\\''s $(echo test).PY'")
        #expect(throws: RunConfigurationError.self) {
            try config.fileCommand(root.appendingPathComponent(".vscode/tasks.json").path)
        }
        #expect(throws: RunConfigurationError.invalidFile) {
            try config.fileCommand(root.path + "/missing.js")
        }
    }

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
