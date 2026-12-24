import Darwin
import Foundation

public protocol MemorySampling: Sendable {
    func sampleSystem() -> MemorySnapshot
}

public struct MachMemorySampler: MemorySampling {
    public init() {}

    public func sampleSystem() -> MemorySnapshot {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let pageSize = Self.pageSize(host: host)
        let physicalBytes = ProcessInfo.processInfo.physicalMemory
        let swap = Self.swapUsage()
        let pressure = Self.memoryPressure()

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(
                    host,
                    HOST_VM_INFO64,
                    rebound,
                    &count
                )
            }
        }

        guard result == KERN_SUCCESS else {
            return MemorySnapshot(
                timestamp: Date(),
                physicalBytes: physicalBytes,
                usedBytes: 0,
                appBytes: 0,
                wiredBytes: 0,
                compressedBytes: 0,
                cachedBytes: 0,
                freeBytes: 0,
                swapUsedBytes: swap.used,
                swapTotalBytes: swap.total,
                pressure: pressure
            )
        }

        let counts = VMPageCounts(
            free: UInt64(stats.free_count),
            active: UInt64(stats.active_count),
            inactive: UInt64(stats.inactive_count),
            speculative: UInt64(stats.speculative_count),
            wired: UInt64(stats.wire_count),
            compressed: UInt64(stats.compressor_page_count),
            purgeable: UInt64(stats.purgeable_count),
            external: UInt64(stats.external_page_count),
            internalPages: UInt64(stats.internal_page_count)
        )

        return MemoryMath.snapshot(
            from: counts,
            pageSize: pageSize,
            physicalBytes: physicalBytes,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            pressure: pressure
        )
    }

    private static func pageSize(host: host_t) -> UInt64 {
        var pageSize: vm_size_t = 0
        if host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 {
            return UInt64(pageSize)
        }
        return UInt64(getpagesize())
    }

    private static func memoryPressure() -> MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let result = sysctlbyname(
            "kern.memorystatus_vm_pressure_level",
            &level,
            &size,
            nil,
            0
        )
        guard result == 0 else { return .unknown }

        switch level {
        case 1: return .normal
        case 2: return .warning
        case 4: return .critical
        default: return .unknown
        }
    }

    private static func swapUsage() -> (used: UInt64, total: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        let result = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        guard result == 0 else { return (0, 0) }
        return (UInt64(usage.xsu_used), UInt64(usage.xsu_total))
    }
}
