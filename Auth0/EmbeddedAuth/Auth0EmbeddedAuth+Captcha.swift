import Foundation

// MARK: - Browser

/// The browser an Embedded Auth client uses to show the page of a bot detection (CAPTCHA) challenge.
///
/// Pass it as `captchaBrowser` to ``Auth0/embeddedAuth(clientId:domain:session:captchaBrowser:)``.
public enum EmbeddedCaptchaBrowser: Sendable {

    /// An `ASWebAuthenticationSession`, which is the default.
    ///
    /// It captures the redirect to the callback URL by itself, so the app has nothing to set up. The callback URL
    /// can use any custom scheme, or a Universal Link on iOS 17.4 and later.
    case webAuthenticationSession

    #if os(iOS)
    /// An `SFSafariViewController`.
    ///
    /// It can't capture the redirect to the callback URL: the system opens the app with it. The app has to register
    /// the callback's scheme in its `Info.plist` (`CFBundleURLTypes`) and hand the URL it receives to
    /// ``WebAuthentication/resume(with:)``, as it does for Web Auth with
    /// ``WebAuthentication/safariProvider(style:presentationWindow:)``. A Universal Link isn't supported.
    case safariViewController
    #endif

}

// MARK: - Presenter

/// Why showing the page of a bot detection challenge did not end with a redirect to the callback.
enum EmbeddedCaptchaPresentationError: Error, Equatable {

    /// The user closed the browser.
    case cancelled

    /// The browser could not show the page.
    case failed(String)

}

/// Shows the web page of a bot detection (CAPTCHA) challenge and reports where it ended.
///
/// The default one opens an `ASWebAuthenticationSession`. A test replaces it, because a unit test can't tap a button in
/// a browser.
protocol EmbeddedCaptchaPresenter: Sendable {

    /// Shows `url`, and calls `completion` once: with the URL the page redirected to when it reached `callbackURL`,
    /// or with the reason it ended without one.
    @MainActor
    func present(url: URL,
                 callbackURL: URL,
                 completion: @escaping @MainActor @Sendable (Result<URL, EmbeddedCaptchaPresentationError>) -> Void)

}

// MARK: - Request body

/// The body of a request, carried into the closures of that request so the step can be sent again.
///
/// It is only read once the request is built, never changed.
struct EmbeddedRequestBody: @unchecked Sendable {

    let value: [String: Any]

    init(_ value: [String: Any]) {
        self.value = value
    }

}

/// A step the server refused with a bot detection challenge, and what it takes to send it again.
struct EmbeddedCaptchaStep<T: Sendable>: Sendable {

    /// The body of the step that was refused. It is sent again with the session that replaces its own.
    let body: EmbeddedRequestBody

    /// The PKCE verifier to adopt with the session, as ``Auth0EmbeddedAuth/updateSessionFromFailure(_:verifier:)`` does.
    let verifier: String?

    /// The number of challenge pages already solved for this step.
    let solved: Int

    /// Builds the step again from a body and the number of challenges already shown.
    let resend: @Sendable (EmbeddedRequestBody, Int) -> Request<T, EmbeddedAuthError>

    /// This step after one more challenge was shown.
    var afterAnotherChallenge: EmbeddedCaptchaStep {
        EmbeddedCaptchaStep(body: body, verifier: nil, solved: solved + 1, resend: resend)
    }

}

// MARK: - Bot detection

extension Auth0EmbeddedAuth {

    /// How many times the SDK shows the challenge page for one step. The next challenge fails the step instead, so a
    /// server that keeps asking can't keep the user in a loop.
    static let maxCaptchaSolves = 2

    /// The `callback_url` query parameter the challenge page reads to know where to send the user when it is done.
    private static let captchaCallbackParameter = "callback_url"

    /// Characters that stay as they are when a URL is passed as the value of a query parameter.
    private static let unreservedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// The browser the SDK uses to show a challenge when the app doesn't choose one, or `nil` where it has none
    /// (tvOS and watchOS).
    static var defaultCaptchaPresenter: (any EmbeddedCaptchaPresenter)? {
        captchaPresenter(for: .webAuthenticationSession)
    }

    /// The presenter that shows a challenge in `browser`, or `nil` where the SDK has no browser (tvOS and watchOS).
    static func captchaPresenter(for browser: EmbeddedCaptchaBrowser) -> (any EmbeddedCaptchaPresenter)? {
        #if WEB_AUTH_PLATFORM
        switch browser {
        case .webAuthenticationSession:
            return WebAuthenticationSessionCaptchaPresenter()
        #if os(iOS)
        case .safariViewController:
            return SafariViewControllerCaptchaPresenter()
        #endif
        }
        #else
        return nil
        #endif
    }

    /// Whether `url`, which the app handed to the SDK, is the redirect to `expected` that the challenge page ends with.
    ///
    /// The scheme and the host are compared without regard to case, the path as it is. The query holds the outcome.
    static func isCaptchaCallback(_ url: URL, expected: URL) -> Bool {
        url.scheme?.lowercased() == expected.scheme?.lowercased()
            && url.host?.lowercased() == expected.host?.lowercased()
            && url.path == expected.path
    }

    /// The URL the challenge page redirects to when it is done, when the app doesn't choose one.
    ///
    /// It has the shape of the default callback of ``WebAuth``: `{bundle id}://{domain}/{platform}/{bundle id}/callback`.
    static func defaultCaptchaCallbackURL(for url: URL, bundleIdentifier: String?, platform: String) -> URL? {
        guard let bundleIdentifier, let host = url.host else { return nil }
        return URL(string: "\(bundleIdentifier)://\(host)/\(platform)/\(bundleIdentifier)/callback")
    }

    private static var captchaPlatform: String {
        #if os(macOS)
        return "macos"
        #elseif os(visionOS)
        return "visionos"
        #else
        return "ios"
        #endif
    }

    // MARK: Challenge

    /// The `verify:captcha` entry of `error`, when the server refused the step with a bot detection challenge.
    func captchaEntry(in error: EmbeddedAuthError) -> [String: Any]? {
        guard error.code == "insufficient_authorization",
              let entries = error.info["next"] as? [[String: Any]] else { return nil }
        return entries.first { $0["action"] as? String == EmbeddedAction.verifyCaptcha.rawValue }
    }

    /// The page to show for a challenge: the `href` of the server with the `callback_url` added.
    ///
    /// The link has to be on the same scheme and host as the tenant domain this client talks to, and carry no user
    /// information, so a response can't send the user to another site. The port may differ: while developing, the page
    /// can be served from another port of the same host.
    func captchaPageURL(href: String?, callbackURL: URL) -> URL? {
        guard let href,
              var components = URLComponents(string: href),
              components.user == nil, components.password == nil,
              let scheme = components.scheme?.lowercased(), scheme == url.scheme?.lowercased(),
              let host = components.host?.lowercased(), host == url.host?.lowercased(),
              let callback = callbackURL.absoluteString.addingPercentEncoding(withAllowedCharacters: Self.unreservedCharacters)
        else { return nil }
        let kept = (components.percentEncodedQueryItems ?? []).filter { $0.name != Self.captchaCallbackParameter }
        components.percentEncodedQueryItems = kept + [URLQueryItem(name: Self.captchaCallbackParameter, value: callback)]
        return components.url
    }

    /// Whether the page redirected to the callback with `result=success`.
    ///
    /// Only the server knows whether the challenge was really solved, so this only tells the SDK that it is worth asking.
    static func isCaptchaSolved(_ callback: URL) -> Bool {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first { $0.name == "result" }?.value == "success"
    }

    /// An error the SDK raises itself for a challenge, with the flow still open.
    private static func captchaError(_ code: String, _ description: String) -> EmbeddedAuthError {
        EmbeddedAuthError(info: ["error": code, "error_description": description], statusCode: 0)
    }

    // MARK: Solving

    /// Solves a bot detection challenge in `result`, if it is one, and then sends the step again.
    ///
    /// The server refuses a flagged step without running it and offers only the challenge. This shows the page of the
    /// challenge, tells the server it was solved with `verify:captcha`, and sends the refused step again in the session
    /// the server then issues. The outcome of that step, or the reason the challenge was not solved, goes to
    /// `callback` as if the step had been sent once.
    ///
    /// Nothing is done, and `false` is returned, when `result` is not a challenge, when the step has no session to
    /// continue, or when this client has no browser, so the challenge reaches the app as an unknown step.
    ///
    /// - Parameter step: The step that was refused, with what it takes to send it again.
    /// - Returns: `true` when the challenge was taken over and `callback` is called with the outcome.
    func solveCaptchaIfChallenged<T: Sendable>(
        _ result: Result<ResponseValue, EmbeddedAuthError>,
        step: EmbeddedCaptchaStep<T>,
        callback: @escaping @Sendable (Result<T, EmbeddedAuthError>) -> Void
    ) -> Bool {
        guard case .failure(let error) = result,
              step.body.value["auth_session"] != nil,
              let entry = captchaEntry(in: error),
              let presenter = captchaPresenter,
              let callbackURL = captchaCallbackURL ?? Self.defaultCaptchaCallbackURL(
                for: url, bundleIdentifier: Bundle.main.bundleIdentifier, platform: Self.captchaPlatform)
        else { return false }

        // The server answers with a new session: the refused step did not run, so the flow carries on in that one.
        let challenged = updateSessionFromFailure(error, verifier: step.verifier)
        guard let challengeSession = transactionState?.authSession else {
            callback(.failure(challenged))
            return true
        }
        guard step.solved < Self.maxCaptchaSolves else {
            callback(.failure(Self.captchaError("captcha_failed", "The server asked for more challenges than the SDK shows for one step.")))
            return true
        }
        guard let page = captchaPageURL(href: entry["href"] as? String, callbackURL: callbackURL) else {
            callback(.failure(Self.captchaError("captcha_failed", "The challenge page is not on the domain of the tenant, so it was not opened.")))
            return true
        }
        Task { @MainActor in
            presenter.present(url: page, callbackURL: callbackURL) { [self] outcome in
                switch outcome {
                case .failure(.cancelled):
                    callback(.failure(Self.captchaError("captcha_cancelled", "The challenge was cancelled.")))
                case .failure(.failed(let message)):
                    callback(.failure(Self.captchaError("captcha_failed", message)))
                case .success(let redirect):
                    guard Self.isCaptchaSolved(redirect) else {
                        callback(.failure(Self.captchaError("captcha_failed", "The challenge page didn't report success.")))
                        return
                    }
                    // The user may have looked at the page for a while. When the app has started another flow in the
                    // meantime, this one is over: it must neither tell the server nor touch the state of the new flow.
                    guard transactionState?.authSession == challengeSession else {
                        callback(.failure(Self.captchaError("captcha_cancelled", "The flow was replaced while the challenge was shown, so the step was not sent.")))
                        return
                    }
                    captchaVerifyRequest(session: challengeSession, step: step).start { callback($0) }
                }
            }
        }
        return true
    }

    /// Tells the server that the challenge of `session` was solved, and sends the refused step again when it answers
    /// with the `retry` hint.
    ///
    /// The server doesn't take the outcome of the page on trust: it checks that it was solved for this session. It
    /// answers `retry` with the choices of before the challenge, or with another challenge when it isn't satisfied.
    private func captchaVerifyRequest<T: Sendable>(
        session challengeSession: String,
        step: EmbeddedCaptchaStep<T>
    ) -> Request<T, EmbeddedAuthError> {
        Request(
            session: session,
            url: url.appending("e/authorize"),
            method: "POST",
            handle: { [self] result, finish in
                switch result {
                case .success(let response):
                    // The server never answers this step with a success, so there is nothing to continue.
                    transactionState = nil
                    finish(.failure(EmbeddedAuthError(from: response)))
                case .failure(let error):
                    // Not satisfied: the server asks again. That counts as one more challenge for this step.
                    if solveCaptchaIfChallenged(result, step: step.afterAnotherChallenge, callback: finish) {
                        return
                    }
                    let updated = updateSessionFromFailure(error)
                    guard error.info["error_description"] as? String == "retry",
                          let authSession = transactionState?.authSession,
                          offers(error, action: step.body.value["action"] as? String) else {
                        finish(.failure(updated))
                        return
                    }
                    var resent = step.body.value
                    resent["auth_session"] = authSession
                    step.resend(EmbeddedRequestBody(resent), step.solved + 1).start { finish($0) }
                }
            },
            parameters: [
                "client_id": clientId,
                "action": EmbeddedAction.verifyCaptcha.rawValue,
                "auth_session": challengeSession
            ],
            logger: logger,
            auth0ClientInfo: auth0ClientInfo
        )
    }

    /// Whether the `next` of `error` offers `action`, the step that was refused.
    ///
    /// When it doesn't, the server restored other choices than the ones the refused step came from, so the app decides.
    private func offers(_ error: EmbeddedAuthError, action: String?) -> Bool {
        guard let action, let entries = error.info["next"] as? [[String: Any]] else { return false }
        return entries.contains { $0["action"] as? String == action }
    }

}
