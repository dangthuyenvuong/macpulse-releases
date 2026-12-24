import Foundation
import MacPulseCore
import Observation

@MainActor
@Observable
final class MemoryViewModel {
    private(set) var history: MemoryHistory
    private(set) var latest: MemorySnapshot?
    private(set) var processes: [ProcessMemory] = []
    private(set) var processGroups: [ProcessGroup] = []
    private(set) var isSampling = false
    private(set) var processError: String?

    private let memorySampler: any MemorySampling
    private let processSampler: any ProcessSampling

    init(
        memorySampler: any MemorySampling = MachMemorySampler(),
        processSampler: any ProcessSampling = PSProcessSampler(),
        historyCapacity: Int = 60
    ) {
        self.memorySampler = memorySampler
        self.processSampler = processSampler
        self.history = MemoryHistory(capacity: historyCapacity)
    }

    func run() async {
        isSampling = true
        defer { isSampling = false }

        var tick = 0
        while !Task.isCancelled {
            let memorySampler = self.memorySampler
            let snapshot = await Task.detached(priority: .utility) {
                memorySampler.sampleSystem()
            }.value

            guard !Task.isCancelled else { break }

            latest = snapshot
            history.append(snapshot)

            if tick.isMultiple(of: 2) {
                await refreshProcesses()
                guard !Task.isCancelled else { break }
            }

            tick += 1

            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                break
            }
        }
    }

    func refreshProcessesNow() {
        Task { await refreshProcesses() }
    }

    private func refreshProcesses() async {
        let processSampler = self.processSampler
        let processList = await Task.detached(priority: .utility) {
            processSampler.sampleProcesses()
        }.value

        processes = processList
        processGroups = ProcessGrouping.group(processList)
        processError = processList.isEmpty
            ? "Process data is unavailable."
            : nil
    }
}
