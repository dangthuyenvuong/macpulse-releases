import Foundation

/// Raw page counters from `host_statistics64`. Keeping the arithmetic here makes
/// the Activity Monitor-style grouping testable without touching Mach APIs.
public struct VMPageCounts: Sendable, Equatable {
    public var free: UInt64
    public var active: UInt64
    public var inactive: UInt64
    public var speculative: UInt64
    public var wired: UInt64
    public var compressed: UInt64
    public var purgeable: UInt64
    public var external: UInt64
    public var internalPages: UInt64

    public init(
        free: UInt64 = 0,
        active: UInt64 = 0,
        inactive: UInt64 = 0,
        speculative: UInt64 = 0,
        wired: UInt64 = 0,
        compressed: UInt64 = 0,
        purgeable: UInt64 = 0,
        external: UInt64 = 0,
        internalPages: UInt64 = 0
    ) {
        self.free = free
        self.active = active
        self.inactive = inactive
        self.speculative = speculative
        self.wired = wired
        self.compressed = compressed
        self.purgeable = purgeable
        self.external = external
        self.internalPages = internalPages
    }
}

public enum MemoryMath {
    /// Activity Monitor-style grouping:
    /// - App memory: anonymous/internal pages minus purgeable pages.
    /// - Cached files: file-backed external pages plus purgeable pages.
    /// - Used memory: app + wired + compressed.
    public static func snapshot(
        from counts: VMPageCounts,
        pageSize: UInt64,
        physicalBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        pressure: MemoryPressure,
        timestamp: Date = Date()
    ) -> MemorySnapshot {
        let appPages = counts.internalPages > counts.purgeable
            ? counts.internalPages - counts.purgeable
            : 0

        let appBytes = bytes(appPages, pageSize: pageSize)
        let wiredBytes = bytes(counts.wired, pageSize: pageSize)
        let compressedBytes = bytes(counts.compressed, pageSize: pageSize)
        let cachedBytes = bytes(
            saturatingAdd(counts.external, counts.purgeable),
            pageSize: pageSize
        )
        let freeBytes = bytes(
            saturatingAdd(counts.free, counts.speculative),
            pageSize: pageSize
        )
        let usedBytes = min(
            saturatingAdd(saturatingAdd(appBytes, wiredBytes), compressedBytes),
            physicalBytes
        )

        return MemorySnapshot(
            timestamp: timestamp,
            physicalBytes: physicalBytes,
            usedBytes: usedBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedBytes: cachedBytes,
            freeBytes: freeBytes,
            swapUsedBytes: swapUsedBytes,
            swapTotalBytes: swapTotalBytes,
            pressure: pressure
        )
    }

    public static func bytes(_ pages: UInt64, pageSize: UInt64) -> UInt64 {
        let (result, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return overflow ? UInt64.max : result
    }

    public static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (result, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : result
    }
}
