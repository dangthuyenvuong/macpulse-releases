import Darwin
import Foundation

public protocol CPUSampling: Sendable {
    func sample() async -> CPUSnapshot
}

public actor MachCPUSampler: CPUSampling {
    private var previousTicks: CPUTicks?

    public init() {}

    public func sample() async -> CPUSnapshot {
        let load = Self.loadAverages()
        guard let current = Self.readTicks() else {
            return Self.makeSnapshot(
                percentages: .zero,
                load: load
            )
        }

        let percentages: CPUPercentages
        if let previousTicks,
           let computed = CPUUsageMath.percentages(
                previous: previousTicks,
                current: current
           ) {
            percentages = computed
        } else {
            percentages = .zero
        }

        previousTicks = current
        return Self.makeSnapshot(
            percentages: percentages,
            load: load
        )
    }

    private static func makeSnapshot(
        percentages: CPUPercentages,
        load: (Double, Double, Double)
    ) -> CPUSnapshot {
        CPUSnapshot(
            timestamp: Date(),
            userPercent: percentages.user,
            systemPercent: percentages.system,
            idlePercent: percentages.idle,
            loadAverage1: load.0,
            loadAverage5: load.1,
            loadAverage15: load.2
        )
    }

    private static func readTicks() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(
                    host,
                    HOST_CPU_LOAD_INFO,
                    rebound,
                    &count
                )
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        return CPUTicks(
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
    }

    private static func loadAverages() -> (Double, Double, Double) {
        var loads = [Double](repeating: 0, count: 3)
        let count = getloadavg(&loads, 3)
        guard count == 3 else { return (0, 0, 0) }
        return (loads[0], loads[1], loads[2])
    }
}
