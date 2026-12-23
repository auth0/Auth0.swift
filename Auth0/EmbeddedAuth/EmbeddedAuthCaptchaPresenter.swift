#if WEB_AUTH_PLATFORM
import AuthenticationServices
#if os(iOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Shows the page of a bot detection (CAPTCHA) challenge in an `ASWebAuthenticationSession`.
///
/// The session is ephemeral: the page shares no cookies with Safari, and the system doesn't ask the user whether the
/// app may use the domain to sign them in. It ends when the page redirects to the callback URL, or when the user closes
/// the browser.
final class WebAuthenticationSessionCaptchaPresenter: NSObject, EmbeddedCaptchaPresenter, @unchecked Sendable {

    @MainActor
    private var session: ASWebAuthenticationSession?

    /// Names the session on screen, so the late answer of one that was replaced doesn't clear the session that replaced it.
    @MainActor
    private var sessionToken = UUID()

    @MainActor
    func present(url: URL,
                 callbackURL: URL,
                 completion: @escaping @MainActor @Sendable (Result<URL, EmbeddedCaptchaPresentationError>) -> Void) {
        session?.cancel()
        let token = UUID()
        sessionToken = token
        let handler: ASWebAuthenticationSession.CompletionHandler = { [weak self] redirect, error in
            Task { @MainActor in
                if let self, self.sessionToken == token { self.session = nil }
                if let redirect {
                    completion(.success(redirect))
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    completion(.failure(.cancelled))
                } else {
                    completion(.failure(.failed(error?.localizedDescription ?? "The browser ended without a result.")))
                }
            }
        }
        let newSession: ASWebAuthenticationSession
        if #available(iOS 17.4, macOS 14.4, visionOS 1.2, *) {
            if callbackURL.scheme == "https", let host = callbackURL.host {
                newSession = ASWebAuthenticationSession(url: url,
                                                        callback: .https(host: host, path: callbackURL.path),
                                                        completionHandler: handler)
            } else {
                newSession = ASWebAuthenticationSession(url: url,
                                                        callback: .customScheme(callbackURL.scheme ?? ""),
                                                        completionHandler: handler)
            }
        } else {
            newSession = ASWebAuthenticationSession(url: url,
                                                    callbackURLScheme: callbackURL.scheme,
                                                    completionHandler: handler)
        }
        newSession.prefersEphemeralWebBrowserSession = true
        newSession.presentationContextProvider = self
        session = newSession
        if !newSession.start() {
            session = nil
            completion(.failure(.failed("The browser could not be started.")))
        }
    }

}

// MARK: - Presentation

extension WebAuthenticationSessionCaptchaPresenter: ASWebAuthenticationPresentationContextProviding {

    #if os(iOS) || os(visionOS)
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // The key window of the scene the user is looking at.
        if let scene = UIApplication.shared()?.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
           let window = scene.windows.last(where: \.isKeyWindow) {
            return window
        }
        return UIApplication.shared()?.windows.last(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    #elseif os(macOS)
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApplication.shared()?.windows.last(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    #endif

}

// MARK: - SFSafariViewController

#if os(iOS)
import SafariServices

/// Shows the page of a bot detection (CAPTCHA) challenge in an `SFSafariViewController`.
///
/// A Safari view controller can't capture the redirect to the callback URL as an `ASWebAuthenticationSession` does.
/// When the page redirects there, the system opens the app with that URL, and the app hands it to the SDK with
/// ``WebAuthentication/resume(with:)``. Until then this presenter waits as an
/// ``AuthTransaction``, so that call is all the app has to add: it is the one Web Auth needs for
/// ``WebAuthentication/safariProvider(style:presentationWindow:)``.
final class SafariViewControllerCaptchaPresenter: NSObject, EmbeddedCaptchaPresenter, @unchecked Sendable {

    @MainActor
    func present(url: URL,
                 callbackURL: URL,
                 completion: @escaping @MainActor @Sendable (Result<URL, EmbeddedCaptchaPresentationError>) -> Void) {
        guard let top = Auth0WindowRepresentable.topViewController else {
            completion(.failure(.failed("There is no screen to show the browser on.")))
            return
        }
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .cancel
        let transaction = SafariCaptchaTransaction(controller: controller, callbackURL: callbackURL, completion: completion)
        controller.delegate = transaction
        controller.presentationController?.delegate = transaction
        TransactionStore.shared.store(transaction)
        top.present(controller, animated: true)
    }

}

/// The challenge on screen in a Safari view controller, until the redirect reaches the app or the user closes it.
private final class SafariCaptchaTransaction: NSObject, AuthTransaction, @unchecked Sendable {

    private let controller: SFSafariViewController // Only used on the main actor.
    private let callbackURL: URL
    private let completion: @MainActor @Sendable (Result<URL, EmbeddedCaptchaPresentationError>) -> Void
    private let lock = NSLock()
    private var isFinished = false

    init(controller: SFSafariViewController,
         callbackURL: URL,
         completion: @escaping @MainActor @Sendable (Result<URL, EmbeddedCaptchaPresentationError>) -> Void) {
        self.controller = controller
        self.callbackURL = callbackURL
        self.completion = completion
    }

    /// Called through ``WebAuthentication/resume(with:)`` with the URL the system opened the app with.
    func resume(_ url: URL) -> Bool {
        guard Auth0EmbeddedAuth.isCaptchaCallback(url, expected: callbackURL) else { return false }
        finish(with: .success(url))
        return true
    }

    func cancel() {
        finish(with: .failure(.cancelled))
    }

    /// Closes the browser and reports the outcome, once.
    private func finish(with result: Result<URL, EmbeddedCaptchaPresentationError>) {
        lock.lock()
        let isFirst = !isFinished
        isFinished = true
        lock.unlock()
        guard isFirst else { return }
        let completion = self.completion
        Task { @MainActor in
            guard let presenting = controller.presentingViewController else {
                completion(result)
                return
            }
            presenting.dismiss(animated: true) {
                Task { @MainActor in completion(result) }
            }
        }
    }

}

extension SafariCaptchaTransaction: SFSafariViewControllerDelegate {

    /// The user pressed Cancel.
    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        TransactionStore.shared.cancel()
    }

}

extension SafariCaptchaTransaction: UIAdaptivePresentationControllerDelegate {

    /// The user swiped the sheet away.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        TransactionStore.shared.cancel()
    }

}
#endif
#endif
