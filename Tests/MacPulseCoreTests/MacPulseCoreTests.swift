import Foundation
import Testing
@testable import MacPulseCore

@Suite("Memory math")
struct MemoryMathTests {
    @Test("Used memory groups app, wired, and compressed pages")
    func usedMemoryGroupsComponents() {
        let counts = VMPageCounts(
            free: 10,
            speculative: 5,
            wired: 50,
            compressed: 20,
            purgeable: 10,
            external: 30,
            internalPages: 100
        )

        let snapshot = MemoryMath.snapshot(
            from: counts,
            pageSize: 16_384,
            physicalBytes: 200 * 16_384,
            swapUsedBytes: 2_000,
            swapTotalBytes: 4_000,
            pressure: .normal,
            timestamp: Date(timeIntervalSince1970: 100)
        )

        #expect(snapshot.appBytes == 90 * 16_384)
        #expect(snapshot.wiredBytes == 50 * 16_384)
        #expect(snapshot.compressedBytes == 20 * 16_384)
        #expect(snapshot.usedBytes == 160 * 16_384)
        #expect(snapshot.cachedBytes == 40 * 16_384)
        #expect(snapshot.freeBytes == 15 * 16_384)
        #expect(snapshot.swapUsedBytes == 2_000)
    }

    @Test("Used memory is clamped to physical memory")
    func usedMemoryIsClamped() {
        let counts = VMPageCounts(
            wired: 100,
            internalPages: 100
        )

        let snapshot = MemoryMath.snapshot(
            from: counts,
            pageSize: 16_384,
            physicalBytes: 1_000_000,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            pressure: .normal
        )

        #expect(snapshot.usedBytes == 1_000_000)
        #expect(snapshot.usedFraction == 1)
        #expect(snapshot.usedPercent == 100)
    }

    @Test("Purgeable pages never make app memory negative")
    func purgeablePagesStayNonNegative() {
        let counts = VMPageCounts(
            purgeable: 50,
            internalPages: 10
        )

        let snapshot = MemoryMath.snapshot(
            from: counts,
            pageSize: 4_096,
            physicalBytes: 1_000_000,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            pressure: .normal
        )

        #expect(snapshot.appBytes == 0)
    }
}

@Suite("Memory history")
struct MemoryHistoryTests {
    @Test("History keeps only the newest samples")
    func historyIsBounded() {
        var history = MemoryHistory(capacity: 3)
        for index in 0..<5 {
            history.append(Self.sample(second: index))
        }

        #expect(history.samples.count == 3)
        #expect(history.samples.map(\.timestamp) == [
            Self.sample(second: 2).timestamp,
            Self.sample(second: 3).timestamp,
            Self.sample(second: 4).timestamp,
        ])
        #expect(history.latest?.timestamp == Self.sample(second: 4).timestamp)
    }

    @Test("Capacity is always at least one")
    func capacityIsClamped() {
        let history = MemoryHistory(capacity: 0)
        #expect(history.capacity == 1)
    }

    private static func sample(second: Int) -> MemorySnapshot {
        MemoryMath.snapshot(
            from: VMPageCounts(wired: 1),
            pageSize: 16_384,
            physicalBytes: 1_000_000,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            pressure: .normal,
            timestamp: Date(timeIntervalSince1970: TimeInterval(second))
        )
    }
}

@Suite("Process list parsing")
struct ProcessListParserTests {
    @Test("Parses parent PID, CPU, user, RSS, and paths")
    func parsesProcessLines() {
        let output = """
          123    1 dangthuyenvuong 10240 1.5 /Applications/Safari.app/Contents/MacOS/Safari
          456    1 root              2048 0.0 com.apple.WebKit.WebContent
          789    0 dangthuyenvuong      0 0.0 /usr/libexec/zero-memory
          321  123 dangthuyenvuong   1024 2.5 /Applications/My App.app/Contents/MacOS/My App
        """

        let processes = ProcessListParser.parse(output)

        #expect(processes.count == 3)
        #expect(processes[0].pid == 123)
        #expect(processes[0].parentPID == 1)
        #expect(processes[0].name == "Safari")
        #expect(processes[0].user == "dangthuyenvuong")
        #expect(processes[0].cpuPercent == 1.5)
        #expect(processes[0].residentBytes == 10240 * 1024)
        #expect(processes[0].executablePath == "/Applications/Safari.app/Contents/MacOS/Safari")
        #expect(processes[1].name == "com.apple.WebKit.WebContent")
        #expect(processes[1].executablePath == nil)
        #expect(processes[2].name == "My App")
        #expect(processes[2].parentPID == 123)
    }

    @Test("Ignores malformed lines")
    func ignoresMalformedLines() {
        let output = """
        not a process line
          123 1 dangthuyenvuong not-a-number 0.5 /bin/test
          456 1 dangthuyenvuong 1024
        """

        #expect(ProcessListParser.parse(output).isEmpty)
    }
}

@Suite("CPU math")
struct CPUUsageMathTests {
    @Test("Computes percentages from tick deltas")
    func computesPercentages() throws {
        let previous = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let current = CPUTicks(user: 150, system: 100, idle: 1_750, nice: 0)

        let percentages = try #require(
            CPUUsageMath.percentages(previous: previous, current: current)
        )

        #expect(abs(percentages.user - 5) < 0.001)
        #expect(abs(percentages.system - 5) < 0.001)
        #expect(abs(percentages.idle - 90) < 0.001)
    }

    @Test("Returns nil when no ticks elapsed")
    func noElapsedTicks() {
        let ticks = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        #expect(CPUUsageMath.percentages(previous: ticks, current: ticks) == nil)
    }
}

@Suite("CPU history")
struct CPUHistoryTests {
    @Test("CPU history is bounded")
    func historyIsBounded() {
        var history = CPUHistory(capacity: 2)
        for index in 0..<4 {
            history.append(Self.sample(second: index))
        }

        #expect(history.samples.count == 2)
        #expect(history.latest?.timestamp == Self.sample(second: 3).timestamp)
    }

    private static func sample(second: Int) -> CPUSnapshot {
        CPUSnapshot(
            timestamp: Date(timeIntervalSince1970: TimeInterval(second)),
            userPercent: 10,
            systemPercent: 5,
            idlePercent: 85,
            loadAverage1: 1,
            loadAverage5: 2,
            loadAverage15: 3
        )
    }
}

@Suite("Process termination")
struct ProcessTerminationTests {
    @Test("Collects descendants using parent PIDs")
    func collectsDescendants() {
        let processes = [
            ProcessMemory(pid: 10, parentPID: 1, name: "App", residentBytes: 100),
            ProcessMemory(pid: 20, parentPID: 10, name: "Helper", residentBytes: 50),
            ProcessMemory(pid: 30, parentPID: 20, name: "Child", residentBytes: 25),
            ProcessMemory(pid: 40, parentPID: 1, name: "Other", residentBytes: 10),
        ]

        #expect(
            ProcessTerminator.targetPIDs(roots: [10], in: processes)
                == [10, 20, 30]
        )
        #expect(
            ProcessTerminator.targetPIDs(
                roots: [20],
                in: processes,
                includeDescendants: false
            ) == [20]
        )
    }

    @Test("Protects PID 0 and PID 1")
    func protectsSystemPIDs() {
        let result = ProcessTerminator.terminate(
            pids: [0, 1],
            signal: .force
        )

        #expect(result.terminated.isEmpty)
        #expect(result.failed == [0, 1])
    }

    @Test("Terminates a disposable process")
    func terminatesDisposableProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
            }
        }

        let result = ProcessTerminator.terminate(
            pids: [process.processIdentifier],
            signal: .terminate
        )

        #expect(result.terminated == [process.processIdentifier])
        #expect(result.failed.isEmpty)
        process.waitUntilExit()
        #expect(!process.isRunning)
    }
}

@Suite("Process grouping")
struct ProcessGroupingTests {
    @Test("Groups helpers under the outermost application bundle")
    func groupsApplicationHelpers() {
        let main = ProcessMemory(
            pid: 10,
            name: "Google Chrome",
            residentBytes: 200,
            cpuPercent: 3.5,
            user: "me",
            threadCount: 10,
            physicalFootprintBytes: 150,
            executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        )
        let helper = ProcessMemory(
            pid: 5,
            name: "Google Chrome Helper",
            residentBytes: 50,
            cpuPercent: 0.5,
            user: "me",
            threadCount: 5,
            physicalFootprintBytes: 30,
            executablePath: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1.0/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        )

        let groups = ProcessGrouping.group([helper, main])

        #expect(groups.count == 1)
        #expect(groups[0].name == "Google Chrome")
        #expect(groups[0].appBundlePath == "/Applications/Google Chrome.app")
        #expect(groups[0].totalResidentBytes == 250)
        #expect(groups[0].totalCPUPercent == 4.0)
        #expect(groups[0].totalThreads == 15)
        #expect(groups[0].totalPhysicalFootprintBytes == 180)
        #expect(groups[0].mainProcess.pid == 10)
        #expect(groups[0].isExpandable)
    }

    @Test("Nested helper bundles resolve to the outer application")
    func nestedHelperBundleResolvesToOuterApp() {
        let helperPath = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1.0/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"

        #expect(
            AppBundlePath.outermostBundlePath(for: helperPath)
                == "/Applications/Google Chrome.app"
        )
    }

    @Test("Command-line processes without an app bundle stay separate")
    func commandLineProcessesStaySeparate() {
        let java = ProcessMemory(
            pid: 1,
            name: "java",
            residentBytes: 100,
            executablePath: "/usr/bin/java"
        )
        let node = ProcessMemory(
            pid: 2,
            name: "node",
            residentBytes: 200,
            executablePath: "/opt/homebrew/bin/node"
        )

        let groups = ProcessGrouping.group([java, node])

        #expect(groups.count == 2)
        #expect(groups.allSatisfy { !$0.isExpandable })
        #expect(groups[0].name == "node")
    }

    @Test("Group totals require every child to provide the value")
    func totalsRequireAllChildren() {
        let main = ProcessMemory(
            pid: 1,
            name: "App",
            residentBytes: 100,
            threadCount: 10,
            physicalFootprintBytes: 50,
            executablePath: "/Applications/App.app/Contents/MacOS/App"
        )
        let helper = ProcessMemory(
            pid: 2,
            name: "App Helper",
            residentBytes: 50,
            threadCount: nil,
            physicalFootprintBytes: nil,
            executablePath: "/Applications/App.app/Contents/Frameworks/App Helper.app/Contents/MacOS/App Helper"
        )

        let group = ProcessGrouping.group([main, helper])[0]

        #expect(group.totalThreads == nil)
        #expect(group.totalPhysicalFootprintBytes == nil)
    }
}

@Suite("Live sampler")
struct LiveSamplerTests {
    @Test("Mach sampler returns plausible system memory")
    func samplesSystemMemory() {
        let snapshot = MachMemorySampler().sampleSystem()

        #expect(snapshot.physicalBytes > 0)
        #expect(snapshot.usedBytes <= snapshot.physicalBytes)
        #expect(snapshot.usedFraction >= 0)
        #expect(snapshot.usedFraction <= 1)
    }

    @Test("Process sampler returns process data")
    func samplesProcesses() {
        let processes = PSProcessSampler().sampleProcesses()

        #expect(!processes.isEmpty)
        #expect(processes.allSatisfy { $0.pid > 0 })
        #expect(processes.allSatisfy { $0.residentBytes > 0 })
    }
}
