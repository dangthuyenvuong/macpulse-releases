import Foundation

public enum MemoryPressure: String, CaseIterable, Sendable {
    case normal
    case warning
    case critical
    case unknown

    public var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Warning"
        case .critical: "Critical"
        case .unknown: "Unavailable"
        }
    }
}

/// A point-in-time view of system memory. All values are bytes.
public struct MemorySnapshot: Identifiable, Sendable, Equatable {
    public var id: Date { timestamp }

    public let timestamp: Date
    public let physicalBytes: UInt64
    public let usedBytes: UInt64
    public let appBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedBytes: UInt64
    public let freeBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapTotalBytes: UInt64
    public let pressure: MemoryPressure

    public init(
        timestamp: Date,
        physicalBytes: UInt64,
        usedBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedBytes: UInt64,
        freeBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        pressure: MemoryPressure
    ) {
        self.timestamp = timestamp
        self.physicalBytes = physicalBytes
        self.usedBytes = usedBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedBytes = cachedBytes
        self.freeBytes = freeBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.pressure = pressure
    }

    public var usedFraction: Double {
        guard physicalBytes > 0 else { return 0 }
        return min(1, Double(usedBytes) / Double(physicalBytes))
    }

    public var usedPercent: Int {
        Int((usedFraction * 100).rounded())
    }
}

public struct ProcessMemory: Identifiable, Sendable, Equatable {
    public var id: Int32 { pid }

    public let pid: Int32
    public let parentPID: Int32
    public let name: String
    public let residentBytes: UInt64
    public let cpuPercent: Double
    public let user: String
    public let threadCount: Int?
    public let physicalFootprintBytes: UInt64?
    public let executablePath: String?

    public init(
        pid: Int32,
        parentPID: Int32 = 0,
        name: String,
        residentBytes: UInt64,
        cpuPercent: Double = 0,
        user: String = "—",
        threadCount: Int? = nil,
        physicalFootprintBytes: UInt64? = nil,
        executablePath: String? = nil
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.name = name
        self.residentBytes = residentBytes
        self.cpuPercent = cpuPercent
        self.user = user
        self.threadCount = threadCount
        self.physicalFootprintBytes = physicalFootprintBytes
        self.executablePath = executablePath
    }
}
