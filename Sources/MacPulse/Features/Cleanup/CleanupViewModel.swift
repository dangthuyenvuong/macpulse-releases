import Foundation
import MacPulseCore
import Observation

@MainActor
@Observable
final class CleanupViewModel {
    enum Screen: Equatable {
        case overview
        case category(CleanupCategory)
        case scanning(CleanupCategory?)
        case results
    }

    private(set) var screen: Screen
    private(set) var progress: Double

    private var scanTask: Task<Void, Never>?
    private var returnScreen: Screen = .overview

    init(screen: Screen = .overview, progress: Double = 0) {
        self.screen = screen
        self.progress = progress
    }

    /// A scan in progress is saved as the screen it started from.
    var savedState: AppState.Cleanup {
        var shown = screen
        if case .scanning = screen { shown = returnScreen }
        switch shown {
        case .category(let category):
            return AppState.Cleanup(screen: "category", category: category.rawValue)
        case .results:
            return AppState.Cleanup(screen: "results")
        case .overview, .scanning:
            return AppState.Cleanup(screen: "overview")
        }
    }

    static func screen(from saved: AppState.Cleanup?) -> Screen {
        switch saved?.screen {
        case "category":
            saved?.category.flatMap(CleanupCategory.init(rawValue:)).map { .category($0) } ?? .overview
        case "results":
            .results
        default:
            .overview
        }
    }

    func open(_ category: CleanupCategory) {
        cancelScan()
        screen = .category(category)
    }

    func backToOverview() {
        cancelScan()
        screen = .overview
    }

    func startScan(for category: CleanupCategory?) {
        scanTask?.cancel()
        returnScreen = category.map { .category($0) } ?? .overview
        progress = 0
        screen = .scanning(category)

        scanTask = Task { [weak self] in
            let steps = 64
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(48))
                guard !Task.isCancelled, let self else { return }
                self.progress = Double(step) / Double(steps)
            }
            guard !Task.isCancelled, let self else { return }
            self.progress = 1
            self.screen = .results
            self.scanTask = nil
        }
    }

    func stopScan() {
        guard case .scanning = screen else { return }
        cancelScan()
        screen = returnScreen
    }

    private func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        progress = 0
    }
}
