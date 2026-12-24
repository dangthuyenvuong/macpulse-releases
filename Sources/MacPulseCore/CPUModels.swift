import Foundation

public struct CPUTicks: Sendable, Equatable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

public struct CPUPercentages: Sendable, Equatable {
    public let user: Double
    public let system: Double
    public let idle: Double

    public init(user: Double, system: Double, idle: Double) {
        self.user = user
        self.system = system
        self.idle = idle
    }

    public static let zero = CPUPercentages(user: 0, system: 0, idle: 100)
}

public enum CPUUsageMath {
    public static func percentages(
        previous: CPUTicks,
        current: CPUTicks
    ) -> CPUPercentages? {
        guard current.user >= previous.user,
              current.system >= previous.system,
              current.idle >= previous.idle,
              current.nice >= previous.nice
        else {
            return nil
        }

        let userDelta = current.user - previous.user
        let systemDelta = current.system - previous.system
        let idleDelta = current.idle - previous.idle
        let niceDelta = current.nice - previous.nice
        let total = userDelta + systemDelta + idleDelta + niceDelta
        guard total > 0 else { return nil }

        let totalDouble = Double(total)
        return CPUPercentages(
            user: Double(userDelta + niceDelta) / totalDouble * 100,
            system: Double(systemDelta) / totalDouble * 100,
            idle: Double(idleDelta) / totalDouble * 100
        )
    }
}

public struct CPUSnapshot: Identifiable, Sendable, Equatable {
    public var id: Date { timestamp }

    public let timestamp: Date
    public let userPercent: Double
    public let systemPercent: Double
    public let idlePercent: Double
    public let loadAverage1: Double
    public let loadAverage5: Double
    public let loadAverage15: Double

    public init(
        timestamp: Date,
        userPercent: Double,
        systemPercent: Double,
        idlePercent: Double,
        loadAverage1: Double,
        loadAverage5: Double,
        loadAverage15: Double
    ) {
        self.timestamp = timestamp
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
        self.loadAverage1 = loadAverage1
        self.loadAverage5 = loadAverage5
        self.loadAverage15 = loadAverage15
    }

    public var usedPercent: Double {
        max(0, min(100, 100 - idlePercent))
    }
}

public struct CPUHistory: Sendable {
    public let capacity: Int
    public private(set) var samples: [CPUSnapshot]

    public init(capacity: Int = 60) {
        self.capacity = max(1, capacity)
        self.samples = []
    }

    public mutating func append(_ sample: CPUSnapshot) {
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    public var latest: CPUSnapshot? {
        samples.last
    }
}
