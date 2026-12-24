import Foundation
import MacPulseCore
import Observation

@MainActor
@Observable
final class CPUViewModel {
    private(set) var history: CPUHistory
    private(set) var latest: CPUSnapshot?
    private(set) var processes: [ProcessMemory] = []
    private(set) var processGroups: [ProcessGroup] = []
    private(set) var isSampling = false
    private(set) var processError: String?

    private let cpuSampler: any CPUSampling
    private let processSampler: any ProcessSampling

    init(
        cpuSampler: any CPUSampling = MachCPUSampler(),
        processSampler: any ProcessSampling = PSProcessSampler(),
        historyCapacity: Int = 60
    ) {
        self.cpuSampler = cpuSampler
        self.processSampler = processSampler
        self.history = CPUHistory(capacity: historyCapacity)
    }

    func run() async {
        isSampling = true
        defer { isSampling = false }

        var tick = 0
        while !Task.isCancelled {
            let cpuSampler = self.cpuSampler
            let snapshot = await cpuSampler.sample()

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
