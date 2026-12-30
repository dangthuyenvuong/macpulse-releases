import AppKit
import MacPulseCore
import Observation

/// What the toolbar buttons are doing, and the news of the ones that ended.
@MainActor
@Observable
final class ButtonRunsModel {
    enum Outcome: Equatable {
        case succeeded
        case failed(Int)
    }

    struct Result: Identifiable, Equatable {
        let run: ButtonRun
        let outcome: Outcome
        var id: UUID { run.terminalID }
        /// A failed command keeps its terminal, so the error can be read.
        var closesTerminal: Bool { outcome == .succeeded && run.closesTerminal == true }
    }

    private(set) var running: [ButtonRun]
    /// The last outcome of each button, until it is pressed again.
    private(set) var results: [Result] = []
    /// Results the user has not dismissed yet, oldest first.
    private(set) var news: [Result] = []
    @ObservationIgnored private let store: ButtonRunStore

    init(directory: URL) {
        store = ButtonRunStore(directory: directory)
        running = store.load()
    }

    func isRunning(_ itemID: String, in projectID: UUID) -> Bool {
        running.contains { $0.itemID == itemID && $0.projectID == projectID }
    }

    func result(_ itemID: String, in projectID: UUID) -> Result? {
        results.first { $0.run.itemID == itemID && $0.run.projectID == projectID }
    }

    func wrap(_ script: String, terminalID: UUID) -> String {
        store.wrap(script, terminalID: terminalID)
    }

    /// Call before the command is typed, so a restart cannot lose it.
    func began(_ run: ButtonRun) throws {
        try store.save(run)
        forgetResults(of: run)
        running.append(run)
    }

    /// `state` says whether the terminal of a run is gone, or has nothing left running.
    /// Returns the runs that just ended and ask for their terminal to be closed.
    func check(state: (ButtonRun) -> TerminalState) -> [ButtonRun] {
        var closing: [ButtonRun] = []
        for run in running {
            // Asked before the file is read: the shell writes it before going idle.
            let terminal = state(run)
            if let status = store.exitStatus(of: run.terminalID) {
                let result = finish(run, status == 0 ? .succeeded : .failed(status))
                if result.closesTerminal { closing.append(run) }
            } else if terminal != .busy {
                // Closed or stopped with ⌃C: the user did that, so no news.
                drop(run)
            }
        }
        return closing
    }

    enum TerminalState { case busy, idle, gone }

    func dismiss(_ result: Result) {
        news.removeAll { $0.id == result.id }
    }

    private func finish(_ run: ButtonRun, _ outcome: Outcome) -> Result {
        drop(run)
        let result = Result(run: run, outcome: outcome)
        results.append(result)
        news.append(result)
        NSSound(named: outcome == .succeeded ? "Glass" : "Basso")?.play()
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        guard outcome == .succeeded else { return result }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            self?.dismiss(result)
        }
        return result
    }

    private func drop(_ run: ButtonRun) {
        store.remove(run.terminalID)
        running.removeAll { $0.terminalID == run.terminalID }
    }

    private func forgetResults(of run: ButtonRun) {
        let same: (Result) -> Bool = { $0.run.itemID == run.itemID && $0.run.projectID == run.projectID }
        results.removeAll(where: same)
        news.removeAll(where: same)
    }
}
