import Foundation
import Testing
@testable import MacPulseCore

@Suite("Child processes")
struct ChildProcessesTests {
    @Test("A shell has a child only while it runs a command")
    func detectsRunningCommand() throws {
        let idle = Process()
        idle.executableURL = URL(fileURLWithPath: "/bin/sleep")
        idle.arguments = ["30"]
        try idle.run()
        defer { idle.terminate() }
        #expect(!ChildProcesses.exist(of: idle.processIdentifier))

        let busy = Process()
        busy.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The second command keeps sh from replacing itself with sleep.
        busy.arguments = ["-c", "sleep 2; true"]
        try busy.run()
        defer { busy.terminate() }
        var found = false
        for _ in 0..<100 where !found {
            found = ChildProcesses.exist(of: busy.processIdentifier)
            if !found { usleep(10_000) }
        }
        #expect(found)
    }
}
