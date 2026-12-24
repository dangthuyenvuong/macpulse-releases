import Darwin
import Foundation

public protocol ProcessSampling: Sendable {
    func sampleProcesses() -> [ProcessMemory]
}

public struct PSProcessSampler: ProcessSampling {
    public init() {}

    public func sampleProcesses() -> [ProcessMemory] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,ppid=,user=,rss=,pcpu=,comm="]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8)
        else {
            return []
        }

        return ProcessListParser.parse(output).map(Self.enrich)
    }

    private static func enrich(_ process: ProcessMemory) -> ProcessMemory {
        ProcessMemory(
            pid: process.pid,
            parentPID: process.parentPID,
            name: process.name,
            residentBytes: process.residentBytes,
            cpuPercent: process.cpuPercent,
            user: process.user,
            threadCount: threadCount(for: process.pid),
            physicalFootprintBytes: physicalFootprint(for: process.pid),
            executablePath: executablePath(for: process.pid) ?? process.executablePath
        )
    }

    private static func executablePath(for pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }

        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return nil }
            return String(cString: baseAddress)
        }
    }

    private static func threadCount(for pid: Int32) -> Int? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let result = proc_pidinfo(
            pid,
            PROC_PIDTASKINFO,
            0,
            &info,
            size
        )
        guard result == size else { return nil }
        return Int(info.pti_threadnum)
    }

    private static func physicalFootprint(for pid: Int32) -> UInt64? {
        var usage = rusage_info_current()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, rebound)
            }
        }
        guard result == 0 else { return nil }
        return UInt64(usage.ri_phys_footprint)
    }
}
