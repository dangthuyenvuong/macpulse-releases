import AppKit
import MacPulseCore
import Observation
import WebKit

/// One web view and what its toolbar shows.
@MainActor
@Observable
final class WebPage: NSObject {
    private(set) var title = ""
    private(set) var address: URL
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var failure: String?

    /// Sends Google sign-in to the browser; only for sites that support it.
    @ObservationIgnored var usesBrowserSignIn = false
    @ObservationIgnored private var signIn: BrowserSignInSession?
    @ObservationIgnored let view: WKWebView
    @ObservationIgnored private let home: URL
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var popups: [WebPopup] = []

    init(url: URL, restoring last: URL? = nil) {
        home = url
        address = last ?? url
        let configuration = WKWebViewConfiguration()
        // Many sites turn away a web view that does not say which browser it is.
        configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        observations = [
            observe(\.title) { $0.title = $1.title ?? "" },
            observe(\.url) { $0.address = $1.url ?? $0.address },
            observe(\.canGoBack) { $0.canGoBack = $1.canGoBack },
            observe(\.canGoForward) { $0.canGoForward = $1.canGoForward },
            observe(\.isLoading) { $0.isLoading = $1.isLoading },
        ]
        view.load(URLRequest(url: address))
    }

    private func observe<Value>(
        _ keyPath: KeyPath<WKWebView, Value>,
        _ update: @escaping @MainActor (WebPage, WKWebView) -> Void
    ) -> NSKeyValueObservation {
        view.observe(keyPath) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                update(self, self.view)
            }
        }
    }

    func reload() {
        failure = nil
        if view.url == nil {
            view.load(URLRequest(url: address))
        } else {
            view.reload()
        }
    }

    func goHome() {
        failure = nil
        view.load(URLRequest(url: home))
    }

    /// Sends the site's Google sign-in to the default browser. The answer is
    /// loaded in `webView`, the one that asked, so a popup still has its opener.
    private func takesOver(_ url: URL, in webView: WKWebView) -> Bool {
        guard usesBrowserSignIn, let attempt = AppSignIn(google: url, site: home),
              let window = view.window ?? NSApp.mainWindow
        else { return false }
        // A second request while one is open is only swallowed.
        guard signIn == nil else { return true }

        let popup = popups.first { $0.view === webView }
        popup?.window.orderOut(nil)
        let session = BrowserSignInSession(anchor: window)
        signIn = session
        session.start(attempt.browserURL) { [weak self] callback, message in
            guard let self else { return }
            signIn = nil
            if let target = callback.flatMap(attempt.returnURL) {
                webView.load(URLRequest(url: target))
                return
            }
            // Closing the popup tells the page that sign-in was abandoned.
            if webView !== view { webViewDidClose(webView) }
            if callback != nil {
                failure = "Trang trả về kết quả đăng nhập không hợp lệ."
            } else {
                failure = message
            }
        }
        return true
    }

    func close() {
        signIn?.cancel()
        popups.forEach { $0.window.close() }
        popups = []
        view.stopLoading()
        view.load(URLRequest(url: URL(string: "about:blank")!))
    }

    private func show(_ error: Error) {
        // A cancelled load is only the next one taking over.
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        failure = error.localizedDescription
    }
}

extension WebPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        // Frames inside the page, such as Google's sign-in button, stay.
        if action.targetFrame?.isMainFrame != false, takesOver(url, in: webView) {
            return .cancel
        }
        if ["http", "https", "about", "blob", "data"].contains(scheme) { return .allow }
        // Only a link the user clicked may open another app, and only for these.
        if ["mailto", "tel"].contains(scheme), action.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === view { failure = nil }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === view { show(error) }
    }

    /// Pages that open a window, often to sign in, get a real one.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let popup = WebPopup(configuration: configuration)
        popup.view.uiDelegate = self
        popup.view.navigationDelegate = self
        if signIn == nil { popups.removeAll { !$0.window.isVisible } }
        popups.append(popup)
        popup.window.makeKeyAndOrderFront(nil)
        return popup.view
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.first { $0.view === webView }?.window.close()
        popups.removeAll { $0.view === webView }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = panel(message, from: frame, buttons: ["OK"])
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        panel(message, from: frame, buttons: ["OK", "Hủy"]) == .alertFirstButtonReturn
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return panel.runModal() == .OK ? panel.urls : nil
    }

    /// The app declares no camera or microphone use.
    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

    private func panel(_ message: String, from frame: WKFrameInfo, buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        // Naming the site keeps its text from passing as the app's own.
        alert.messageText = "\(frame.securityOrigin.host) nói:"
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert.runModal()
    }
}

@MainActor
private final class WebPopup {
    let view: WKWebView
    let window: NSWindow
    private var observation: NSKeyValueObservation?

    init(configuration: WKWebViewConfiguration) {
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 720), configuration: configuration)
        window = NSWindow(
            contentRect: view.frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.center()
        // The title shows where a password would be typed.
        observation = view.observe(\.url) { [weak window] view, _ in
            MainActor.assumeIsolated { window?.title = view.url?.host ?? "" }
        }
    }
}
