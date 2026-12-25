import Foundation
@testable import MacPulseCore
import Testing

/// Runs a real host on a temporary socket with real processes.
struct TerminalHostTests {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [TerminalHostClient.Event] = []

        func add(_ event: TerminalHostClient.Event) { lock.withLock { events.append(event) } }

        func text(of id: UUID, replay: Bool) -> String {
            let data = lock.withLock {
                events.reduce(into: Data()) { result, event in
                    if case .output(id, let bytes, replay) = event { result.append(bytes) }
                }
            }
            return String(decoding: data, as: UTF8.self)
        }
    }

    private func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    @Test func aShellOutlivesItsClientUntilClosed() async throws {
        let path = "/tmp/mp-test-\(UUID().uuidString.prefix(8)).sock"
        let server = TerminalHostServer(path: path) {}
        #expect(server.start())
        defer {
            server.stop()
            try? FileManager.default.removeItem(atPath: path + ".lock")
        }
        #expect(!TerminalHostServer(path: path) {}.start())

        let id = UUID()
        let metadata = TerminalMetadata(projectID: UUID(), number: 3, taskName: "cat")
        let first = try #require(TerminalHostClient(path: path))
        let firstLog = Log()
        first.start { firstLog.add($0) }
        first.create(TerminalSpec(
            id: id, metadata: metadata, executable: "/bin/cat", arguments: ["cat"],
            environment: [:], directory: "/tmp", columns: 80, rows: 24
        ))
        first.input(id, Data("truoc\n".utf8))
        #expect(await wait { firstLog.text(of: id, replay: false).contains("truoc") })
        first.disconnect()

        let second = try #require(TerminalHostClient(path: path))
        let found = try second.list()
        #expect(found.map(\.id) == [id])
        #expect(found.first?.metadata == metadata)
        #expect(found.first?.isExited == false)
        let pid = try #require(found.first?.pid)

        let secondLog = Log()
        second.start { secondLog.add($0) }
        second.attach(id)
        #expect(await wait { secondLog.text(of: id, replay: true).contains("truoc") })
        second.input(id, Data("sau\n".utf8))
        #expect(await wait { secondLog.text(of: id, replay: false).contains("sau") })

        second.close(id)
        #expect(await wait { kill(pid, 0) != 0 })
        second.disconnect()
    }

    @Test func theRunningProgramNamesTheTerminal() async throws {
        let path = "/tmp/mp-test-\(UUID().uuidString.prefix(8)).sock"
        let server = TerminalHostServer(path: path) {}
        #expect(server.start())
        defer {
            server.stop()
            try? FileManager.default.removeItem(atPath: path + ".lock")
        }
        let id = UUID()
        let client = try #require(TerminalHostClient(path: path))
        client.create(TerminalSpec(
            id: id, metadata: TerminalMetadata(projectID: UUID(), number: 1),
            executable: "/bin/bash", arguments: ["bash", "--norc", "--noprofile", "-i"],
            environment: [:], directory: "/tmp", columns: 80, rows: 24
        ))
        let pid = try #require(try client.list().first?.pid)
        client.start { _ in }
        client.input(id, Data("sleep 3\n".utf8))
        #expect(await wait { ForegroundProgram.name(ofShell: pid) == "sleep" })
        #expect(await wait { ForegroundProgram.name(ofShell: pid) == nil })
        client.close(id)
        #expect(await wait { kill(pid, 0) != 0 })
        client.disconnect()
    }

    @Test func namesRuntimesByTheirScriptWithoutOtherArguments() {
        #expect(ForegroundProgram.name(arguments: ["/usr/bin/python3", "-u", "app/manage.py", "--key=1"]) == "python3 manage.py")
        #expect(ForegroundProgram.name(arguments: ["npm run dev", ""]) == "npm run dev")
        #expect(ForegroundProgram.name(arguments: ["mysql", "-psecret"]) == "mysql")
        #expect(ForegroundProgram.name(arguments: ["node", "-e", "token()"]) == "node")
        #expect(ForegroundProgram.name(arguments: []) == nil)
    }
}
