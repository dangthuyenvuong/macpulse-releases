import Darwin
import Foundation

public enum ProcessKillSignal: Sendable {
    case terminate
    case force

    public var value: Int32 {
        switch self {
        case .terminate: SIGTERM
        case .force: SIGKILL
        }
    }
}

public struct ProcessTerminationResult: Sendable {
    public let terminated: [Int32]
    public let failed: [Int32]

    public init(terminated: [Int32], failed: [Int32]) {
        self.terminated = terminated
        self.failed = failed
    }
}

public enum ProcessTerminator {
    /// Expands root PIDs with their descendants using the latest process sample.
    public static func targetPIDs(
        roots: Set<Int32>,
        in processes: [ProcessMemory],
        includeDescendants: Bool = true
    ) -> Set<Int32> {
        var targets = Set(roots.filter { $0 > 1 })
        guard includeDescendants, !targets.isEmpty else {
            return targets
        }

        var childrenByParent: [Int32: [Int32]] = [:]
        for process in processes where process.pid > 1 {
            childrenByParent[process.parentPID, default: []].append(process.pid)
        }

        var queue = Array(targets)
        while let parent = queue.popLast() {
            for child in childrenByParent[parent] ?? [] where !targets.contains(child) {
                targets.insert(child)
                queue.append(child)
            }
        }

        return targets
    }

    /// Sends a signal to the targets. When an expected path is supplied, the
    /// process is re-checked before signaling to avoid stale-PID reuse.
    public static func terminate(
        pids: Set<Int32>,
        signal: ProcessKillSignal,
        expectedExecutablePaths: [Int32: String] = [:]
    ) -> ProcessTerminationResult {
        var terminated: [Int32] = []
        var failed: [Int32] = []

        for pid in pids.sorted() {
            guard pid > 1 else {
                failed.append(pid)
                continue
            }

            if let expectedPath = expectedExecutablePaths[pid] {
                guard let currentPath = executablePath(for: pid) else {
                    // The process exited while the list was being refreshed.
                    terminated.append(pid)
                    continue
                }
                guard currentPath == expectedPath else {
                    failed.append(pid)
                    continue
                }
            }

            if kill(pid, signal.value) == 0 {
                terminated.append(pid)
            } else if errno == ESRCH {
                // The process exited before the signal was delivered.
                terminated.append(pid)
            } else {
                failed.append(pid)
            }
        }

        return ProcessTerminationResult(
            terminated: terminated,
            failed: failed
        )
    }

    public static func executablePath(for pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }

        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return nil }
            return String(cString: baseAddress)
        }
    }
}
