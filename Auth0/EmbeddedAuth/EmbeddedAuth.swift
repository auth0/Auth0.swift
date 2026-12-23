// swiftlint:disable file_length

import Foundation

// MARK: - Result alias

/// `Result` wrapper for Embedded Login operations.
public typealias EmbeddedAuthResult<T> = Result<T, EmbeddedAuthError>

// MARK: - IdentifierType

/// The type of identifier a user submits during the identify step.
public enum IdentifierType: Sendable, Equatable {
    /// An email address.
    case email
    /// A phone number.
    case phone
    /// A username.
    case username
}

// MARK: - Protocol

/// Client for Embedded Login's interactive authorization loop (`POST /e/authorize`).
///
/// Obtain an instance via ``Auth0/embeddedAuth(clientId:domain:session:)`` or
/// ``Auth0/embeddedAuth(session:bundle:)``.
///
/// ## Usage
///
/// ```swift
/// let client = Auth0.embeddedAuth()
///
/// // Drive the authorization loop
/// do {
///     try await client.authorize(connection: "my-connection").start()
/// } catch let error as EmbeddedAuthError {
///     if case .insufficientAuthorization(_, let nextActions) = error.reason {
///         // nextActions tells you which step to present
///     }
/// }
/// let credentials = try await client.verifyOtp("123456", type: .oob).start()
/// ```
///
/// ## See Also
/// - ``EmbeddedAuthError``
/// - ``NextAction``
public protocol EmbeddedAuth: Trackable, Loggable, Sendable {

    /// Starts a new embedded authorization flow.
    ///
    /// Calls `POST /e/authorize` with `capabilities` advertised.
    /// Always throws ``EmbeddedAuthError`` with ``EmbeddedAuthError/reason`` equal to
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)``
    /// on the first call; read its associated `nextActions` to determine which step to present.
    ///
    /// The server only offers the username step when
    /// ``EmbeddedCapability/verifyPassword`` is also advertised. Otherwise it answers with `access_denied`,
    /// which this SDK reports as ``EmbeddedAuthErrorReason/accessDenied``. The default ``EmbeddedCapability/all``
    /// includes both.
    ///
    /// Every call generates a fresh PKCE pair. The S256 `code_challenge` is sent on this request, and the matching
    /// `code_verifier` is kept in memory for this flow only and sent automatically when the authorization code is
    /// exchanged for ``Credentials``. There is nothing to configure.
    ///
    /// - Parameters:
    ///   - connection:   Connection name to target.
    ///   - capabilities: Actions this SDK version supports. Defaults to ``EmbeddedCapability/all``.
    ///   - scope:        OAuth scope string. Defaults to `"openid profile email offline_access"`.
    ///   - audience:     Optional API audience.
    func authorize(connection: String,
                   capabilities: [EmbeddedCapability],
                   scope: String,
                   audience: String?) -> Request<Void, EmbeddedAuthError>

    /// Submits a user identifier to continue the authorization flow.
    ///
    /// Call this when ``NextAction/identifyEmail``, ``NextAction/identifyPhone`` or ``NextAction/identifyUsername`` is
    /// among the `nextActions`, with the matching `type`. The request always fails with
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and the next step in `nextActions`,
    /// for example a code challenge or ``NextAction/verifyPassword``.
    ///
    /// Requires an active session (``authorize(connection:capabilities:scope:audience:)`` must have been called first).
    /// - Parameters:
    ///   - identifier: The identifier value (e.g. an email address, a phone number or a username).
    ///   - type: The type of identifier being submitted.
    func identify(_ identifier: String, type: IdentifierType) -> Request<Void, EmbeddedAuthError>

    /// Requests that the server send an email OTP challenge.
    ///
    /// Call this when ``NextAction/challengeEmail(index:identifier:)`` is among the `nextActions`. The server sends the
    /// code, and the request fails with ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and
    /// ``NextAction/verifyOTP(channel:identifier:)`` in `nextActions`: ask the user for the code and call
    /// ``verifyOtp(_:type:)``.
    ///
    /// Requires an active session.
    /// - Parameter index: The `index` of the ``NextAction/challengeEmail(index:identifier:)`` you are acting on.
    ///   It selects one of the user's enrolled email authenticators; it is not a position in the `nextActions` array.
    ///   Pass it back unchanged.
    func challengeEmail(index: Int) -> Request<Void, EmbeddedAuthError>

    /// Submits a one-time password to verify the user's identity.
    ///
    /// Call this when ``NextAction/verifyOTP(channel:identifier:)`` is among the `nextActions`: use `.totp` for the
    /// ``OtpChannel/totp`` channel and `.oob` for the others. A wrong code fails with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidCode`` or
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidIdentifierOrCode`` and the flow stays open, until too
    /// many wrong codes end it with ``EmbeddedAuthErrorReason/tooManyWrongOtpAttempts``.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    ///
    /// Requires an active session.
    ///
    /// - Parameters:
    ///   - otp:  The one-time code entered by the user.
    ///   - type: Whether the code is OOB (email/SMS) or TOTP.
    func verifyOtp(_ otp: String, type: OtpType) -> Request<Credentials, EmbeddedAuthError>

    /// Submits the user's password to verify their identity.
    ///
    /// Call this when ``NextAction/verifyPassword`` is among the `nextActions`.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    /// If a second factor is also required, the request instead fails with
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and the MFA actions in `nextActions`.
    ///
    /// Requires an active session.
    ///
    /// - Parameter password: The password entered by the user.
    func verifyPassword(_ password: String) -> Request<Credentials, EmbeddedAuthError>

    /// Requests that the server send a phone OTP challenge via SMS or voice.
    ///
    /// Call this when ``NextAction/challengePhone(index:identifier:deliveryMethods:)`` is among the `nextActions`. The
    /// request fails with ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and
    /// ``NextAction/verifyOTP(channel:identifier:)`` in `nextActions`: ask the user for the code and call
    /// ``verifyOtp(_:type:)``.
    ///
    /// Requires an active session.
    ///
    /// - Parameters:
    ///   - index:          The `index` of the ``NextAction/challengePhone(index:identifier:deliveryMethods:)`` you are acting on.
    ///     It selects one of the user's enrolled phone authenticators; it is not a position in the `nextActions` array.
    ///     Pass it back unchanged.
    ///   - deliveryMethod: Whether to deliver the code via SMS or voice call.
    func challengePhone(index: Int, deliveryMethod: PhoneDeliveryMethod) -> Request<Void, EmbeddedAuthError>

    /// Requests that the server send a push notification to the user's enrolled device.
    ///
    /// Poll the result with ``verifyOob()`` at the interval specified by ``NextAction/verifyOob(pollInMs:uri:)``.
    ///
    /// Requires an active session.
    ///
    /// - Parameter index: The `index` of the ``NextAction/challengePush(index:name:)`` you are acting on.
    ///   It selects one of the user's enrolled push authenticators; it is not a position in the `nextActions` array.
    ///   Pass it back unchanged.
    func challengePush(index: Int) -> Request<Void, EmbeddedAuthError>

    /// Polls for push notification approval.
    ///
    /// Call this method repeatedly at the interval given by ``NextAction/verifyOob(pollInMs:uri:)`` until it returns
    /// ``Credentials`` (approved), fails with the next steps in `nextActions`, or throws a terminal error (rejected or
    /// expired). After a push enrollment, the next step can be ``NextAction/enrollRecoveryCode``.
    ///
    /// While a push is being enrolled, a QR code that expired, or an enrollment that was replaced or no longer exists,
    /// isn't a terminal error: it fails with ``EmbeddedAuthErrorReason/InsufficientAuthorization/enrollmentExpired`` and
    /// the enroll actions in `nextActions`. Call ``enrollPush()`` again for a new QR code.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    ///
    /// Requires an active session.
    func verifyOob() -> Request<Credentials, EmbeddedAuthError>

    /// Submits a recovery code to verify the user's identity.
    ///
    /// On success, the server rotates the recovery code and returns a ``NextAction/confirmRecoveryCode(newCode:)``
    /// continuation. Present `newCode` to the user, then call ``confirmRecoveryCode()`` to complete the flow.
    ///
    /// Requires an active session.
    ///
    /// - Parameter code: The recovery code entered by the user.
    func verifyRecoveryCode(_ code: String) -> Request<Void, EmbeddedAuthError>

    /// Confirms the user has recorded their new recovery code, rotated or issued at enrollment, and completes the flow.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    ///
    /// Requires an active session.
    func confirmRecoveryCode() -> Request<Credentials, EmbeddedAuthError>

    /// Starts registering a new user.
    ///
    /// Call this when ``NextAction/signup(identifiers:passwordRequirement:passkeyRequirement:)`` is among the `nextActions`.
    ///
    /// The request always fails with ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and the
    /// next registration step in `nextActions`. Once the identifiers are verified, the server offers
    /// ``NextAction/confirmSignup(password:passkey:)``: finish the registration with ``confirmSignup(password:)``, or
    /// with `confirmSignup(passkey:)` when the user creates the offered passkey.
    ///
    /// Requires an active session.
    func signup() -> Request<Void, EmbeddedAuthError>

    /// Confirms the registration and completes the flow.
    ///
    /// Call this when ``NextAction/confirmSignup(password:passkey:)`` is among the `nextActions` and the user doesn't
    /// create the offered passkey. Pass the password the user entered, or `nil` to create the account without one. The
    /// password and the custom fields are only placed in the request body: the SDK never stores them. When the next
    /// action carries a passkey offer, the user can sign up with `confirmSignup(passkey:customFields:)` instead, even if
    /// the password is required.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    /// If the server cannot accept the request yet, for example because a required password is missing, the request
    /// instead fails with ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and the flow stays
    /// open. That includes ``EmbeddedAuthErrorReason/InsufficientAuthorization/validationError`` when an Action rejects the
    /// data (read ``EmbeddedAuthError/customErrorMessage``), and
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/customFieldsMaxSizeExceeded`` when the custom fields are over a
    /// limit of the server. An Action that denies the sign-up ends the flow with
    /// ``EmbeddedAuthErrorReason/accessDenied``.
    ///
    /// Requires an active session.
    ///
    /// - Parameters:
    ///   - password:     The password entered by the user, or `nil` for none.
    ///   - customFields: Extra values for the tenant's pre-user-registration Action, which reads them as
    ///     `event.request.body`. An empty dictionary sends nothing. The SDK doesn't check them: the server enforces the
    ///     limits.
    func confirmSignup(password: String?, customFields: [String: String]) -> Request<Credentials, EmbeddedAuthError>

    /// Starts setting up an authenticator app as a second factor.
    ///
    /// Call this when ``NextAction/enrollTotp`` is among the `nextActions`. The request always fails with
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and ``NextAction/confirmTotp(totp:)``
    /// in `nextActions`. Show its ``TotpUri/uri`` as a QR code, or its ``TotpUri/secret`` for manual entry, then call
    /// ``confirmTotp(_:)``.
    ///
    /// Requires an active session.
    func enrollTotp() -> Request<Void, EmbeddedAuthError>

    /// Submits the code shown by the authenticator app to finish enrolling it.
    ///
    /// Call this when ``NextAction/confirmTotp(totp:)`` is among the `nextActions`.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    /// If the server also asks for a recovery code, the request instead fails with
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and ``NextAction/enrollRecoveryCode``
    /// in `nextActions`. A wrong code fails with ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidCode`` and
    /// the flow stays open. A code that isn't made of the digits 0 to 9 only, such as one with a space, or an empty one
    /// is a malformed request: it fails with ``EmbeddedAuthErrorReason/invalidRequest`` and the flow ends.
    ///
    /// Requires an active session.
    ///
    /// - Parameter otp: The code entered by the user, with the digits 0 to 9 only.
    func confirmTotp(_ otp: String) -> Request<Credentials, EmbeddedAuthError>

    /// Starts setting up a phone as a second factor. The server sends a code to the phone.
    ///
    /// Call this when ``NextAction/enrollPhone(deliveryMethods:)`` is among the `nextActions`. The request always fails
    /// with ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and
    /// ``NextAction/verifyOTP(channel:identifier:)`` in `nextActions`. Confirm the code with ``verifyOtp(_:type:)`` and
    /// ``OtpType/oob``.
    ///
    /// If the server rejects the number, the request fails with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidPhone`` and the flow stays open. An empty number is a
    /// malformed request: it fails with ``EmbeddedAuthErrorReason/invalidRequest`` and the flow ends.
    ///
    /// Requires an active session.
    ///
    /// - Parameters:
    ///   - phone:          The phone number to enroll, in international format.
    ///   - deliveryMethod: Whether to deliver the code by text message or voice call.
    func enrollPhone(_ phone: String, deliveryMethod: PhoneDeliveryMethod) -> Request<Void, EmbeddedAuthError>

    /// Starts setting up push notifications as a second factor.
    ///
    /// Call this when ``NextAction/enrollPush(appleAppLink:googleAppLink:appName:)`` is among the `nextActions`. The request
    /// always fails with ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and
    /// ``NextAction/verifyOob(pollInMs:uri:)`` in `nextActions`. Show its `uri` as a QR code for the push app, then
    /// poll ``verifyOob()``. If the QR code expires first, the poll fails with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/enrollmentExpired``: call this again for a new one.
    ///
    /// Requires an active session.
    func enrollPush() -> Request<Void, EmbeddedAuthError>

    /// Asks the server for a recovery code.
    ///
    /// Call this when ``NextAction/enrollRecoveryCode`` is among the `nextActions`. The request always fails with
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and
    /// ``NextAction/confirmRecoveryCode(newCode:)`` in `nextActions`. Show `newCode` to the user, then call
    /// ``confirmRecoveryCode()``.
    ///
    /// Requires an active session.
    func enrollRecoveryCode() -> Request<Void, EmbeddedAuthError>

    #if PASSKEYS_PLATFORM
    /// Submits a passkey assertion to sign the user in.
    ///
    /// Call this when ``NextAction/verifyPasskey(options:requestJson:)`` is among the `nextActions`, after the user picked a
    /// passkey in the system UI. The app builds the platform request from the ``PasskeyRequestOptions``; the SDK
    /// doesn't build or present any passkey UI. A passkey both identifies and verifies the user. Only discoverable
    /// passkeys are supported.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    /// If a second factor is also required, the request instead fails with
    /// ``EmbeddedAuthErrorReason/insufficientAuthorization(reason:nextActions:)`` and the MFA actions in `nextActions`.
    ///
    /// If the passkey couldn't be verified, the request fails with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidPasskey``. Show the passkey UI again with the new
    /// options found in `nextActions` (the previous assertion can't be reused), or offer another option. The server
    /// might not offer the passkey again, so look for ``NextAction/verifyPasskey(options:requestJson:)`` before showing the UI.
    ///
    /// If the assertion has no user handle or lacks required data, the request fails locally with
    /// ``EmbeddedAuthErrorReason/invalidInput(_:)``: nothing is sent and the session is kept.
    ///
    /// Requires an active session, and the passkey must still be on offer: call this right after receiving a
    /// `nextActions` that contains ``NextAction/verifyPasskey(options:requestJson:)``, before submitting any other step. If the
    /// request fails with ``EmbeddedAuthErrorReason/network``, the session is kept; retrying means passing the same
    /// assertion again, and the server decides whether it still accepts it.
    ///
    /// - Parameter passkey: The assertion obtained from `ASAuthorizationControllerDelegate`
    ///   (an `ASAuthorizationPlatformPublicKeyCredentialAssertion`).
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    func verifyPasskey(_ passkey: any LoginPasskey) -> Request<Credentials, EmbeddedAuthError>

    /// Confirms the registration with a passkey instead of a password, and completes the flow.
    ///
    /// Call this when ``NextAction/confirmSignup(password:passkey:)`` carries a ``SignupPasskeyOffer`` and the user
    /// created the passkey in the system UI from it. A passkey replaces the password, and also satisfies a required one.
    /// To sign up with a password, or without a passkey, call ``confirmSignup(password:customFields:)``.
    ///
    /// On success, exchanges the returned authorization code for ``Credentials`` internally and returns them directly.
    /// If the server rejects the registration, the request fails with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/passkeyRegistrationFailed`` and the flow stays open. The
    /// passkey stays on the device when the request fails with any error: remove it before you retry, then create a new
    /// passkey for the retry.
    /// An Action can also reject the data: that fails with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/validationError`` (read ``EmbeddedAuthError/customErrorMessage``)
    /// or, when the custom fields are over a limit of the server,
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/customFieldsMaxSizeExceeded``, and the flow stays open too. An
    /// Action that denies the sign-up ends the flow with ``EmbeddedAuthErrorReason/accessDenied``.
    /// If the passkey lacks required data, or its credential ID (at most 1364 characters once encoded), client data (at
    /// most 1000) or attestation object (at most 2000) is too long for the server, it fails locally with
    /// ``EmbeddedAuthErrorReason/invalidInput(_:)``: nothing is sent and the session is kept.
    ///
    /// Requires an active session.
    ///
    /// - Parameters:
    ///   - passkey:      The registration obtained from `ASAuthorizationControllerDelegate`
    ///     (an `ASAuthorizationPlatformPublicKeyCredentialRegistration`).
    ///   - customFields: Extra values for the tenant's pre-user-registration Action, as in
    ///     ``confirmSignup(password:customFields:)``.
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    func confirmSignup(passkey: any SignupPasskey, customFields: [String: String]) -> Request<Credentials, EmbeddedAuthError>
    #endif

}

public extension EmbeddedAuth {

    /// Starts a new embedded authorization flow targeting the given connection using all default capabilities and the default scope.
    func authorize(connection: String) -> Request<Void, EmbeddedAuthError> {
        authorize(connection: connection,
                  capabilities: EmbeddedCapability.all,
                  scope: "openid profile email offline_access",
                  audience: nil)
    }

    /// Confirms the registration without custom fields and completes the flow.
    ///
    /// Same as ``confirmSignup(password:customFields:)`` with an empty dictionary.
    ///
    /// - Parameter password: The password entered by the user, or `nil` for none.
    func confirmSignup(password: String?) -> Request<Credentials, EmbeddedAuthError> {
        confirmSignup(password: password, customFields: [:])
    }

    #if PASSKEYS_PLATFORM
    /// Confirms the registration with a passkey, without custom fields, and completes the flow.
    ///
    /// Same as ``confirmSignup(passkey:customFields:)`` with an empty dictionary.
    ///
    /// - Parameter passkey: The registration obtained from `ASAuthorizationControllerDelegate`
    ///   (an `ASAuthorizationPlatformPublicKeyCredentialRegistration`).
    @available(iOS 16.6, macOS 13.5, visionOS 1.0, *)
    func confirmSignup(passkey: any SignupPasskey) -> Request<Credentials, EmbeddedAuthError> {
        confirmSignup(passkey: passkey, customFields: [:])
    }
    #endif

}

// MARK: - EmbeddedCapability

/// A capability the SDK advertises in the initial ``EmbeddedAuth/authorize(connection:capabilities:scope:audience:)`` call.
public enum EmbeddedCapability: Sendable, Equatable {

    /// SDK can identify a user by email.
    case identifyEmail

    /// SDK can identify a user by phone.
    case identifyPhone

    /// SDK can identify a user by username.
    case identifyUsername

    /// SDK can trigger an email OTP challenge.
    case challengeEmail

    /// SDK can trigger a phone OTP challenge.
    case challengePhone

    /// SDK can trigger a push notification challenge.
    case challengePush

    /// SDK can verify an OTP code.
    case verifyOTP

    /// SDK can poll for push notification approval.
    case verifyOob

    /// SDK can verify a password.
    case verifyPassword

    /// SDK can submit a recovery code.
    case verifyRecoveryCode

    /// SDK can confirm a rotated recovery code.
    case confirmRecoveryCode

    /// SDK can start a sign-up.
    case signup

    /// SDK can confirm a sign-up.
    case confirmSignup

    /// SDK can start enrolling an authenticator app.
    case enrollTotp

    /// SDK can confirm the code of an authenticator app being enrolled.
    case confirmTotp

    /// SDK can start enrolling a phone.
    case enrollPhone

    /// SDK can start enrolling push notifications.
    case enrollPush

    /// SDK can ask the server for a recovery code.
    case enrollRecoveryCode

    #if WEB_AUTH_PLATFORM
    /// SDK can show the bot detection (CAPTCHA) challenge in a browser.
    ///
    /// Advertise it so a tenant with Bot Detection turned on lets the flow through: the server answers a flagged step
    /// with a link to a web page, and the SDK shows it in an `ASWebAuthenticationSession`, tells the server it was
    /// solved, and sends the step again. Without it, such a tenant refuses the first request of the flow with
    /// ``EmbeddedAuthErrorReason/noNextSteps``.
    ///
    /// This case only exists where the SDK can open a browser: iOS, macOS, Mac Catalyst and visionOS. It is included in
    /// ``all``.
    case verifyCaptcha
    #endif

    #if PASSKEYS_PLATFORM
    /// SDK can verify a passkey.
    ///
    /// This case only exists where passkeys are supported: iOS, macOS, Mac Catalyst and visionOS. It is included in
    /// ``all`` only where the SDK can act on it: iOS 16.6+, macOS 13.5+ and visionOS 1.0+.
    /// The server only offers a passkey on a custom domain, for a connection with passkey login enabled.
    case verifyPasskey
    #endif

    /// All capabilities this SDK version supports on the current platform and OS version.
    ///
    /// Includes ``verifyPasskey`` only on iOS 16.6+, macOS 13.5+ and visionOS 1.0+ (checked at runtime), as the
    /// last entry. To turn passkey sign-in off, pass an explicit list without it, for example
    /// `EmbeddedCapability.all.filter { $0 != .verifyPasskey }`.
    public static var all: [EmbeddedCapability] {
        var capabilities: [EmbeddedCapability] = [
            .identifyEmail, .identifyPhone, .identifyUsername,
            .challengeEmail, .challengePhone, .challengePush,
            .verifyOTP, .verifyOob, .verifyPassword,
            .verifyRecoveryCode, .confirmRecoveryCode,
            .signup, .confirmSignup,
            .enrollTotp, .confirmTotp, .enrollPhone, .enrollPush, .enrollRecoveryCode
        ]
        #if WEB_AUTH_PLATFORM
        capabilities.append(.verifyCaptcha)
        #endif
        #if PASSKEYS_PLATFORM
        if #available(iOS 16.6, macOS 13.5, visionOS 1.0, *) {
            capabilities.append(.verifyPasskey)
        }
        #endif
        return capabilities
    }

    var action: EmbeddedAction {
        switch self {
        case .identifyEmail:       return .identifyEmail
        case .identifyPhone:       return .identifyPhone
        case .identifyUsername:    return .identifyUsername
        case .challengeEmail:      return .challengeEmail
        case .challengePhone:      return .challengePhone
        case .challengePush:       return .challengePush
        case .verifyOTP:           return .verifyOTP
        case .verifyOob:           return .verifyOob
        case .verifyPassword:      return .verifyPassword
        case .verifyRecoveryCode:  return .verifyRecoveryCode
        case .confirmRecoveryCode: return .confirmRecoveryCode
        case .signup:              return .signup
        case .confirmSignup:       return .confirmSignup
        case .enrollTotp:          return .enrollTotp
        case .confirmTotp:         return .confirmTotp
        case .enrollPhone:         return .enrollPhone
        case .enrollPush:          return .enrollPush
        case .enrollRecoveryCode:  return .enrollRecoveryCode
        #if WEB_AUTH_PLATFORM
        case .verifyCaptcha:       return .verifyCaptcha
        #endif
        #if PASSKEYS_PLATFORM
        case .verifyPasskey:       return .verifyPasskey
        #endif
        }
    }

}
