import Foundation
import MacPulseCore

/// Holds the restorable state and writes it while the app runs, so it survives a
/// quit, `pkill` or a crash.
@MainActor
final class AppStateController {
    static let shared = AppStateController()

    /// Views update this as they change. Terminals are read when saving.
    var state: AppState

    private var written: AppState
    private let store: AppStateStore
    private var timer: Timer?
    private var terminationSignal: (any DispatchSourceSignal)?

    private init() {
        var store = AppStateStore()
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MACPULSE_STATE_FILE"] {
            store = AppStateStore(fileURL: URL(fileURLWithPath: path))
        }
        #endif
        self.store = store
        state = store.load()
        written = state
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { _ = AppStateController.shared.save() }
        }

        // A caught signal, unlike an ignored one, is reset in the shells we spawn.
        signal(SIGTERM) { _ in }
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { _ = AppStateController.shared.save() }
            exit(0)
        }
        source.resume()
        terminationSignal = source
    }

    /// Returns false when the current state is not on disk.
    @discardableResult
    func save() -> Bool {
        state.projects = ProjectsViewModel.shared.savedState()
        state.websitePages = WebsitesModel.shared.savedPages(keeping: state.websitePages)
        guard state != written else { return true }
        // Nothing useful to tell the user here; the next tick tries again.
        guard (try? store.save(state)) != nil else { return false }
        written = state
        return true
    }
}
