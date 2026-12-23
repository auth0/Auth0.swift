import Foundation

/// Strongly-typed classification of an ``EmbeddedAuthError``.
///
/// Branch on ``EmbeddedAuthError/reason`` with an exhaustive `switch` to handle each case.
/// Only ``insufficientAuthorization(reason:nextActions:)`` is non-terminal; all other cases
/// mean the flow has ended and a new ``EmbeddedAuth/authorize(connection:)`` call is required
/// (except ``network``, ``invalidInput(_:)``, ``captchaCancelled`` and ``captchaFailed``, where the same step can be
/// tried again).
///
public enum EmbeddedAuthErrorReason: Sendable {

    /// Flow is non-terminal: the server returned `insufficient_authorization`.
    ///
    /// Act on one of `nextActions` to continue. The associated `reason` refines *why* the server
    /// still needs more — for example, ``InsufficientAuthorization/invalidCode`` when the user's
    /// last OTP was wrong but they may retry.
    ///
    /// - Parameters:
    ///   - reason:      The specific `insufficient_authorization` sub-reason, or
    ///     ``InsufficientAuthorization/none`` for a plain continuation with no error.
    ///   - nextActions: The actions the caller may take to continue the flow.
    case insufficientAuthorization(reason: InsufficientAuthorization, nextActions: [NextAction])

    /// Terminal: too many wrong OTP submissions. Restart the flow.
    case tooManyWrongOtpAttempts

    /// Terminal: the limit of verification codes sent to this identifier was reached. Restart the flow.
    case tooManyResendAttempts

    /// Terminal: the push (out-of-band) challenge expired or could not be found. Restart the flow.
    case challengeExpired

    /// Terminal: the user explicitly denied the push notification. Restart the flow.
    case authorizationRejected

    /// Terminal: a second factor is required, but the user has none the app can use and the server offers none to
    /// enroll, for example because the app didn't advertise the enrollment capabilities. Fall back to a redirect-based flow.
    case noEligibleFactors

    /// Terminal: consent is required but cannot be collected in the embedded flow.
    ///
    /// Complete sign-in with a redirect-based flow such as Universal Login.
    case consentRequired

    /// Terminal: no further action is available to continue the authorization.
    ///
    /// Start a new flow with ``EmbeddedAuth/authorize(connection:)``. If it keeps happening, check that the
    /// capabilities passed to ``EmbeddedAuth/authorize(connection:capabilities:scope:audience:)`` include a
    /// complete sign-in path, for example both ``EmbeddedCapability/identifyUsername`` and
    /// ``EmbeddedCapability/verifyPassword``.
    case noNextSteps

    /// Terminal: the user has reached the limit of second-factor authenticators, so a new one can't be enrolled.
    ///
    /// Start a new flow with ``EmbeddedAuth/authorize(connection:)``, and have the user sign in with a factor they
    /// already have.
    case tooManyAuthenticators

    /// Terminal: breached password detection blocked the login or the sign-up because the password appears in a data breach.
    ///
    /// The user has to choose a different password before trying again. Start a new flow with
    /// ``EmbeddedAuth/authorize(connection:)``. At sign-up the server can also keep the flow open, see
    /// ``InsufficientAuthorization/passwordLeaked``.
    case passwordLeaked

    /// Terminal: access denied for a reason not modelled as its own case.
    ///
    /// Read ``EmbeddedAuthError/debugDescription`` for specifics. When an Auth0 Action denied the request, read
    /// ``EmbeddedAuthError/customErrorMessage`` and ``EmbeddedAuthError/customErrorCode``.
    case accessDenied

    /// Terminal: the request was malformed (missing or invalid parameters).
    case invalidRequest

    /// Terminal: rate-limited by attack protection, such as brute-force protection.
    ///
    /// Suspicious IP throttling may instead be reported as ``ipBlocked``.
    case tooManyAttempts

    /// Terminal: rate-limited by same-user-login protection.
    case tooManyLogins

    /// Terminal: the device's IP address was rate-limited by suspicious IP throttling.
    ///
    /// The server returned `too_many_requests` with `error_description` `ip_blocked`. The session is
    /// cleared, so the same step cannot be retried; ask the user to try again later and start a new flow
    /// with ``EmbeddedAuth/authorize(connection:)``.
    case ipBlocked

    /// Terminal: the grant is no longer valid. Start a new flow with
    /// ``EmbeddedAuth/authorize(connection:)``.
    case sessionExpired

    /// The request never reached the server (network failure).
    ///
    /// The session is preserved — retrying the same step is safe. That includes the final token exchange of
    /// ``EmbeddedAuth/verifyOtp(_:type:)``, ``EmbeddedAuth/verifyPassword(_:)``, ``EmbeddedAuth/verifyOob()``,
    /// ``EmbeddedAuth/confirmRecoveryCode()``, ``EmbeddedAuth/confirmTotp(_:)``,
    /// ``EmbeddedAuth/confirmSignup(password:)``, `confirmSignup(passkey:)` and `verifyPasskey(_:)`.
    ///
    /// The SDK never keeps the password or the custom fields given to ``EmbeddedAuth/confirmSignup(password:customFields:)``,
    /// so pass them again when you retry.
    /// The SDK doesn't keep a passkey assertion, so retrying `verifyPasskey(_:)` means passing the same one again; if
    /// the failure hit the token exchange, the server decides whether it still accepts it. After a failed
    /// `confirmSignup(passkey:)`, remove the passkey it was given from the device and create a new one to retry.
    case network

    /// Client-side guard: no flow is in progress.
    ///
    /// Call ``EmbeddedAuth/authorize(connection:)`` first.
    case noActiveSession

    /// Client-side guard: a local check on the input failed, so nothing was sent and the session is kept.
    ///
    /// The associated message says what to fix, for example a passkey without a user handle (only discoverable
    /// passkeys are supported). It never contains passkey data. Fix the input and call the same step again.
    case invalidInput(String)

    /// The user closed the browser that showed the bot detection (CAPTCHA) challenge, so the step was not sent.
    ///
    /// The SDK keeps the session of the challenge, so the flow is still open, and the server still waits for the
    /// challenge. Send the same step again to ask for the challenge again, or let the user leave. The design of the
    /// server doesn't say what it answers to another step while a challenge is pending, so check that before relying
    /// on the retry. The error is also raised when the page never redirected, for example because the callback URL isn't
    /// one of the application's allowed callback URLs. Nothing in the error is secret.
    case captchaCancelled

    /// The bot detection (CAPTCHA) challenge was not solved, so the step was not sent.
    ///
    /// The page reported something other than success, the link it came with was not on the tenant's domain, or the
    /// server asked for more challenges than the SDK shows for one step. The SDK keeps the session of the challenge,
    /// so the flow is still open: send the same step again to ask for the challenge again, or let the user leave. See
    /// ``captchaCancelled`` about what the server does with that.
    case captchaFailed

    /// An error this SDK version does not classify.
    ///
    /// Read ``EmbeddedAuthError/code``, ``EmbeddedAuthError/debugDescription``, and
    /// ``EmbeddedAuthError/statusCode`` to diagnose.
    case unknown

    /// Sub-reasons carried by ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)``.
    public enum InsufficientAuthorization: Sendable {

        /// A plain continuation: the server advanced the flow without a specific error.
        case none

        /// The one-time code or recovery code the user entered was incorrect, for a user the server has already
        /// identified. They may retry via `nextActions`.
        case invalidCode

        /// The identifier+code pair the user entered was incorrect. They may retry via `nextActions`.
        case invalidIdentifierOrCode

        /// The identifier (email, phone or username) or the password the user entered was rejected.
        /// They may retry via `nextActions`.
        case invalidIdentifierOrPassword

        /// The authorization is still pending — the user has not yet completed the out-of-band step.
        case authorizationPending

        /// The client is polling too frequently and should back off before retrying.
        case slowDown

        /// The connection needs a password to create the account and none was sent.
        ///
        /// Ask the user for one and call ``EmbeddedAuth/confirmSignup(password:)`` again.
        case passwordRequired

        /// A password was sent, but the connection does not collect one.
        ///
        /// Call ``EmbeddedAuth/confirmSignup(password:)`` again with `nil`.
        case passwordNotAccepted

        /// The password does not meet the connection's password policy.
        ///
        /// Ask the user for another one and call ``EmbeddedAuth/confirmSignup(password:)`` again.
        case invalidPassword

        /// The server rejected the phone number being enrolled.
        ///
        /// Ask the user for another number and call ``EmbeddedAuth/enrollPhone(_:deliveryMethod:)`` again.
        case invalidPhone

        /// The user or the tenant reached the limit of messages the server sends to enroll a phone.
        ///
        /// Wait before calling ``EmbeddedAuth/enrollPhone(_:deliveryMethod:)`` again.
        case tooManyRequests

        /// The push enrollment's QR code expired, or the enrollment was replaced or no longer exists.
        ///
        /// The flow is still open and `nextActions` offers the enroll actions again. Call ``EmbeddedAuth/enrollPush()``
        /// again for a new QR code. Unlike an expired push challenge, which fails with
        /// ``EmbeddedAuthErrorReason/challengeExpired``, it doesn't end the flow.
        case enrollmentExpired

        /// An Action rejected the sign-up data.
        ///
        /// A pre-user-registration Action did not accept what the user entered. Read
        /// ``EmbeddedAuthError/customErrorMessage``, let the user fix the input and call
        /// ``EmbeddedAuth/confirmSignup(password:customFields:)`` again, or `confirmSignup(passkey:customFields:)` with a new
        /// passkey after a passkey sign-up.
        case validationError

        /// The custom fields of the sign-up are over a limit of the server.
        ///
        /// Call ``EmbeddedAuth/confirmSignup(password:customFields:)`` again with fewer or shorter fields, or
        /// `confirmSignup(passkey:customFields:)` with a new passkey after a passkey sign-up.
        case customFieldsMaxSizeExceeded

        /// The sign-up password appears in a data breach, and the flow stays open.
        ///
        /// Ask the user for another one and call ``EmbeddedAuth/confirmSignup(password:customFields:)`` again. Where breached
        /// password detection ends the flow instead, the error is ``EmbeddedAuthErrorReason/passwordLeaked``.
        case passwordLeaked

        #if PASSKEYS_PLATFORM
        /// The passkey couldn't be verified.
        ///
        /// Show the passkey UI again with the new options from `nextActions` (the previous assertion can't be
        /// reused and the previous options must not be reused either), or offer another option from `nextActions`.
        /// The server doesn't say why verification failed.
        ///
        /// This case only exists where passkeys are supported: iOS, macOS, Mac Catalyst and visionOS.
        case invalidPasskey

        /// The server rejected the passkey registration of a sign-up.
        ///
        /// Remove the rejected passkey from the device. Create a new passkey to retry with `confirmSignup(passkey:)` only
        /// when `nextActions` has ``NextAction/confirmSignup(password:passkey:)`` with a `passkey` offer, which carries
        /// the options to create it from. Otherwise, or to skip the passkey, call
        /// ``EmbeddedAuth/confirmSignup(password:)`` to sign up with a password or, when none is required, without one.
        ///
        /// This case only exists where passkeys are supported: iOS, macOS, Mac Catalyst and visionOS.
        case passkeyRegistrationFailed
        #endif
    }
}
