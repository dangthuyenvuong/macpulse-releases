import Observation
import Sparkle

/// Self-update through Sparkle. Patch releases download on their own and install
/// when the app quits; minor and major releases ask first, because the appcast
/// marks them with `minimumAutoupdateVersion` (see `scripts/release.sh`).
/// Restarting goes through `applicationShouldTerminate`, so unsaved files are
/// kept as drafts; terminals stay running in the terminal host.
@MainActor
@Observable
final class AppUpdater: NSObject, SPUUpdaterDelegate {
    static let shared = AppUpdater()

    /// False in development builds, which carry no feed and must not replace themselves.
    private(set) var isEnabled = false
    /// Set once an update is downloaded, verified and waiting for a restart.
    private(set) var readyVersion: String?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var installNow: (() -> Void)?

    func start() {
        let info = Bundle.main.infoDictionary
        guard info?["SUFeedURL"] != nil, info?["SUPublicEDKey"] != nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil
        )
        self.controller = controller
        isEnabled = true
        // Sparkle's own schedule waits for the interval to pass; also look at launch.
        controller.updater.checkForUpdatesInBackground()
    }

    func checkForUpdates() {
        if readyVersion != nil {
            restartToUpdate()
        } else {
            controller?.checkForUpdates(nil)
        }
    }

    func restartToUpdate() {
        installNow?()
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        installNow = immediateInstallHandler
        readyVersion = item.displayVersionString
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACPULSE_UPDATE_INSTALL_NOW"] != nil {
            Task { self.restartToUpdate() }
        }
        #endif
        return true
    }
}
