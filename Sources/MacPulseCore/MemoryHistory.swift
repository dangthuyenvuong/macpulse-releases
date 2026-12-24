import Foundation

/// Bounded rolling history used by the live chart.
public struct MemoryHistory: Sendable {
    public let capacity: Int
    public private(set) var samples: [MemorySnapshot]

    public init(capacity: Int = 60) {
        self.capacity = max(1, capacity)
        self.samples = []
    }

    public mutating func append(_ sample: MemorySnapshot) {
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    public var latest: MemorySnapshot? {
        samples.last
    }

    public var timeRange: ClosedRange<Date>? {
        guard let first = samples.first?.timestamp, let last = samples.last?.timestamp else {
            return nil
        }
        return first...last
    }
}
