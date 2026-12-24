import Observation
import Sparkle

/// Self-update through Sparkle. Every release downloads on its own. One found
/// while the app is opening installs at once and reopens the app; one found later
/// shows `UpdateBanner`, and if skipped it installs when the app quits.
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
    /// The banner's "Bỏ qua": hides it, the sidebar button stays.
    private(set) var isBannerDismissed = false

    /// An update ready this soon after launch installs without asking. Later than
    /// that the user is already working, so restarting is their choice.
    @ObservationIgnored private var launchDeadline = Date.distantPast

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
        launchDeadline = Date().addingTimeInterval(Self.launchWindow)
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

    func skipBanner() {
        isBannerDismissed = true
    }

    private static var launchWindow: TimeInterval {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["MACPULSE_UPDATE_LAUNCH_WINDOW"]
            .flatMap(Double.init) { return value }
        #endif
        return 30
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        installNow = immediateInstallHandler
        readyVersion = item.displayVersionString
        isBannerDismissed = false
        if Date() < launchDeadline {
            // Sparkle must get this method's answer before it is told to install.
            Task { self.restartToUpdate() }
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACPULSE_UPDATE_INSTALL_NOW"] != nil {
            Task { self.restartToUpdate() }
        }
        #endif
        return true
    }
}
