import AppKit
import AuthenticationServices
import MacPulseCore

/// One `ASWebAuthenticationSession`: Apple's sheet that signs in using the
/// default browser when it can, otherwise Safari.
@MainActor
final class BrowserSignInSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private let anchor: NSWindow

    init(anchor: NSWindow) {
        self.anchor = anchor
    }

    /// `completion` gets nil when the user cancels; an error message otherwise.
    func start(_ url: URL, completion: @escaping @MainActor (URL?, String?) -> Void) {
        // The system calls back off the main thread, hence `@Sendable`.
        let handler: @Sendable (URL?, (any Error)?) -> Void = { callback, error in
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            let message = cancelled ? nil : error?.localizedDescription
            Task { @MainActor in completion(callback, message) }
        }
        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: AppSignIn.callbackScheme,
            completionHandler: handler
        )
        session.presentationContextProvider = self
        // Keeps the browser's cookies, so a signed-in Google account is offered.
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        if !session.start() {
            completion(nil, "Không mở được phiên đăng nhập.")
        }
    }

    func cancel() {
        session?.cancel()
        session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor
    }
}
