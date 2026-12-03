// swiftlint:disable file_length

import Foundation

// MARK: - NextAction

/// A typed action the server will accept on the next ``EmbeddedAuth`` call.
public enum NextAction: Sendable, Equatable {

    /// Server expects the caller to submit an email address via ``EmbeddedAuth/identify(_:type:)``.
    case identifyEmail

    /// Server expects the caller to submit a phone number via ``EmbeddedAuth/identify(_:type:)``.
    case identifyPhone

    /// Server expects the caller to submit a username via ``EmbeddedAuth/identify(_:type:)``.
    case identifyUsername

    /// Server expects the caller to trigger an email OTP send via ``EmbeddedAuth/challengeEmail(index:)``.
    ///
    /// - Parameters:
    ///   - index:      Zero-based position of this authenticator among the user's enrolled email authenticators.
    ///     Pass it back unchanged to ``EmbeddedAuth/challengeEmail(index:)``; it is not this entry's position in `nextActions`.
    ///   - identifier: Masked destination the server will deliver the OTP to (e.g. `"al**@example.com"`).
    case challengeEmail(index: Int, identifier: String)

    /// Server expects the caller to trigger a phone OTP challenge via ``EmbeddedAuth/challengePhone(index:deliveryMethod:)``.
    ///
    /// - Parameters:
    ///   - index:           Zero-based position of this authenticator among the user's enrolled phone authenticators.
    ///     Pass it back unchanged to ``EmbeddedAuth/challengePhone(index:deliveryMethod:)``; it is not this entry's position in `nextActions`.
    ///   - identifier:      Masked phone number (e.g. `"+1*****567"`).
    ///   - deliveryMethods: Delivery methods supported by this authenticator. Methods this SDK version does not
    ///     recognise are left out, so the list can be empty.
    case challengePhone(index: Int, identifier: String, deliveryMethods: [PhoneDeliveryMethod])

    /// Server expects the caller to trigger a push notification via ``EmbeddedAuth/challengePush(index:)``.
    ///
    /// - Parameters:
    ///   - index: Zero-based position of this authenticator among the user's enrolled push authenticators.
    ///     Pass it back unchanged to ``EmbeddedAuth/challengePush(index:)``; it is not this entry's position in `nextActions`.
    ///   - name:  Display name of the push authenticator (e.g. `"Diego's iPhone"`).
    case challengePush(index: Int, name: String)

    /// Server expects a one-time code via ``EmbeddedAuth/verifyOtp(_:type:)``.
    ///
    /// - Parameters:
    ///   - channel:    Delivery channel for the one-time password.
    ///   - identifier: Masked destination (e.g. `"al**@example.com"`), if provided.
    case verifyOTP(channel: OtpChannel, identifier: String?)

    /// Server expects ``EmbeddedAuth/verifyOob()`` to poll for push notification approval.
    ///
    /// - Parameters:
    ///   - pollInMs: Milliseconds to wait before calling ``EmbeddedAuth/verifyOob()`` again.
    ///   - uri:      The push enrollment URI to show as a QR code for the push app, on every answer while a push is being
    ///     enrolled. `nil` for a push challenge. It is a secret: don't log it.
    case verifyOob(pollInMs: Int, uri: String?)

    /// Server expects the user's password via ``EmbeddedAuth/verifyPassword(_:)``.
    case verifyPassword

    /// Server expects a recovery code via ``EmbeddedAuth/verifyRecoveryCode(_:)``.
    case verifyRecoveryCode

    /// Server expects ``EmbeddedAuth/confirmRecoveryCode()`` to be called so the user can record their new recovery code.
    ///
    /// - Parameter newCode: The new recovery code the user must record before the flow continues. It is a rotated code
    ///   after ``EmbeddedAuth/verifyRecoveryCode(_:)``, and the first one after ``EmbeddedAuth/enrollRecoveryCode()``.
    ///   It is a secret: don't log it.
    case confirmRecoveryCode(newCode: String)

    /// Server offers to register a new user: call ``EmbeddedAuth/signup()`` if the user wants to create an account.
    ///
    /// Offered alongside the identify steps when the connection allows self-registration. Calling
    /// ``EmbeddedAuth/signup()`` does not create the account yet: the server answers with the steps needed to
    /// register (for example identifying the new user and verifying a one-time code). Once the user completes them,
    /// the server offers ``confirmSignup(password:passkey:)``.
    ///
    /// - Parameters:
    ///   - identifiers:         The identifiers the server accepts for registration, each flagged as required or optional.
    ///     Identifiers this SDK version does not recognise are left out, so the list can be empty.
    ///   - passwordRequirement: Whether the connection collects a password at registration, so the first screen can tell the
    ///     user that a password is coming. The password itself is collected at the last step, see
    ///     ``confirmSignup(password:passkey:)``.
    ///   - passkeyRequirement:  Whether the connection offers to create a passkey at registration, so the first screen can
    ///     plan a passkey sign-up. ``CredentialRequirement/none`` when it offers none; the server currently always sends
    ///     a passkey as not required, so it is ``CredentialRequirement/optional`` otherwise. It is the server's
    ///     announcement, also on a platform or an OS version without passkeys, where
    ///     ``confirmSignup(password:passkey:)`` never carries a passkey offer.
    case signup(identifiers: [SignupIdentifier], passwordRequirement: CredentialRequirement, passkeyRequirement: CredentialRequirement)

    /// Server expects the registration to be confirmed to finish it and sign the user in.
    ///
    /// Call ``EmbeddedAuth/confirmSignup(password:)``, or `confirmSignup(passkey:)` when `passkey` is set and the user
    /// created one. A passkey replaces the password, and also satisfies a required one.
    ///
    /// - Parameters:
    ///   - password: What to ask the user for, or `nil` when the connection does not collect a password at registration
    ///     or its password hints can't be read. A `nil` doesn't lift a password requirement: call
    ///     ``EmbeddedAuth/confirmSignup(password:)`` with `nil` only when the sign-up can finish without one.
    ///   - passkey:  The passkey the connection offers to create, or `nil` when it offers none, when the offer can't be
    ///     read (the SDK logs a warning), or where `confirmSignup(passkey:)` isn't available: tvOS, watchOS, and iOS
    ///     before 16.6, macOS before 13.5.
    case confirmSignup(password: SignupPassword?, passkey: SignupPasskeyOffer?)

    /// Server offers to set up an authenticator app as a second factor: call ``EmbeddedAuth/enrollTotp()``.
    ///
    /// Offered when the user has to enroll a second factor before the sign-in can finish. The server answers with
    /// ``confirmTotp(uri:secret:)``.
    case enrollTotp

    /// Server expects the code of the authenticator app via ``EmbeddedAuth/confirmTotp(_:)`` to finish enrolling it.
    ///
    /// - Parameters:
    ///   - uri:    The `otpauth` URI to show as a QR code for the authenticator app. It is a secret: don't log it.
    ///   - secret: The shared secret read from `uri`, for manual entry, or `nil` when `uri` has none. It is a secret:
    ///     don't log it.
    case confirmTotp(uri: String, secret: String?)

    /// Server offers to set up a phone as a second factor: call ``EmbeddedAuth/enrollPhone(_:deliveryMethod:)``.
    ///
    /// The server sends a code to the phone. Confirm it with ``EmbeddedAuth/verifyOtp(_:type:)`` and ``OtpType/oob``.
    ///
    /// - Parameter deliveryMethods: Delivery methods the user can choose. Methods this SDK version does not recognise
    ///   are left out, so the list can be empty.
    case enrollPhone(deliveryMethods: [PhoneDeliveryMethod])

    /// Server offers to set up push notifications as a second factor: call ``EmbeddedAuth/enrollPush()``.
    ///
    /// The server answers with ``verifyOob(pollInMs:uri:)``.
    ///
    /// - Parameters:
    ///   - appleAppLink:  App Store link to the push notification app, or `nil` when the server sends none.
    ///   - googleAppLink: Google Play link to the push notification app, or `nil` when the server sends none.
    case enrollPush(appleAppLink: String?, googleAppLink: String?)

    /// Server asks the user to get a recovery code: call ``EmbeddedAuth/enrollRecoveryCode()``.
    ///
    /// The server answers with ``confirmRecoveryCode(newCode:)``.
    case enrollRecoveryCode

    #if PASSKEYS_PLATFORM
    /// Server offers passkey sign-in: show the system passkey UI built from `options`, then call
    /// `verifyPasskey(_:)` with the resulting assertion.
    ///
    /// Offered in the first `nextActions`, alongside the identify steps. A passkey both identifies and verifies the
    /// user in one step. The offer is only valid until another step is submitted: after ``EmbeddedAuth/identify(_:type:)``
    /// it is gone, and only a new ``EmbeddedAuth/authorize(connection:capabilities:scope:audience:)`` offers it again.
    /// After ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidPasskey`` use the new options from the error,
    /// never the previous ones.
    ///
    /// This case only exists where passkeys are supported: iOS, macOS, Mac Catalyst and visionOS. `verifyPasskey(_:)`
    /// needs iOS 16.6+, macOS 13.5+ or visionOS 1.0+, so on an older OS offer another entry from `nextActions`.
    ///
    /// - Parameters:
    ///   - options: The main WebAuthn request options sent by the server, as the values the system passkey API takes.
    ///   - requestJson: The complete options object the server sent, as a JSON string. Use it if your app runs the
    ///     passkey ceremony with its own WebAuthn code instead of building the system request from `options`. It holds
    ///     the challenge, so don't log it, and use it for one attempt only.
    case verifyPasskey(options: PasskeyRequestOptions, requestJson: String)

    #endif

    /// An action string the SDK does not recognise — preserved for forward compatibility.
    case unknown(rawAction: String)

}

// MARK: - Printing

/// A next action prints without the secrets it carries, so a stray `print` or log line doesn't leak them: the `uri`
/// and `secret` of an authenticator app enrollment, the `uri` of a push enrollment, a new recovery code, the passkey
/// offer of a sign-up and the `requestJson` of a passkey sign-in. Reading the values from the cases is not affected.
/// `dump(_:)` and the debugger's variable view still show the stored values.
extension NextAction: CustomStringConvertible, CustomDebugStringConvertible {

    /// A description of this next action that leaves out the secrets it carries.
    public var description: String {
        switch self {
        case .identifyEmail:
            return "identifyEmail"
        case .identifyPhone:
            return "identifyPhone"
        case .identifyUsername:
            return "identifyUsername"
        case .challengeEmail(let index, let identifier):
            return "challengeEmail(index: \(shown(index)), identifier: \(shown(identifier)))"
        case .challengePhone(let index, let identifier, let deliveryMethods):
            return "challengePhone(index: \(shown(index)), identifier: \(shown(identifier)), deliveryMethods: \(shown(deliveryMethods)))"
        case .challengePush(let index, let name):
            return "challengePush(index: \(shown(index)), name: \(shown(name)))"
        case .verifyOTP(let channel, let identifier):
            return "verifyOTP(channel: \(shown(channel)), identifier: \(shown(identifier)))"
        case .verifyOob(let pollInMs, let uri):
            return "verifyOob(pollInMs: \(shown(pollInMs)), uri: \(hidden(uri)))"
        case .verifyPassword:
            return "verifyPassword"
        case .verifyRecoveryCode:
            return "verifyRecoveryCode"
        case .confirmRecoveryCode(let newCode):
            return "confirmRecoveryCode(newCode: \(hidden(newCode)))"
        case .signup(let identifiers, let passwordRequirement, let passkeyRequirement):
            return "signup(identifiers: \(shown(identifiers)), passwordRequirement: \(shown(passwordRequirement)), "
                + "passkeyRequirement: \(shown(passkeyRequirement)))"
        case .confirmSignup(let password, let passkey):
            return "confirmSignup(password: \(shown(password)), passkey: \(hidden(passkey)))"
        case .enrollTotp:
            return "enrollTotp"
        case .confirmTotp(let uri, let secret):
            return "confirmTotp(uri: \(hidden(uri)), secret: \(hidden(secret)))"
        case .enrollPhone(let deliveryMethods):
            return "enrollPhone(deliveryMethods: \(shown(deliveryMethods)))"
        case .enrollPush(let appleAppLink, let googleAppLink):
            return "enrollPush(appleAppLink: \(shown(appleAppLink)), googleAppLink: \(shown(googleAppLink)))"
        case .enrollRecoveryCode:
            return "enrollRecoveryCode"
        #if PASSKEYS_PLATFORM
        case .verifyPasskey(let options, let requestJson):
            return "verifyPasskey(options: \(shown(options)), requestJson: \(hidden(requestJson)))"
        #endif
        case .unknown(let rawAction):
            return "unknown(rawAction: \(shown(rawAction)))"
        }
    }

    /// The ``description`` with the type name in front, as Swift prints an enum case for debugging. It leaves out the
    /// secrets this next action carries.
    public var debugDescription: String {
        "\(String(reflecting: NextAction.self)).\(description)"
    }

    /// A value as Swift's own description of a case would print it.
    private func shown<Value>(_ value: Value) -> String {
        String(reflecting: value)
    }

    /// A secret: `nil` when there is none, so the text still says whether the value is there.
    private func hidden(_ value: Any?) -> String {
        value == nil ? "nil" : "<REDACTED>"
    }

}

// MARK: - SignupIdentifier

/// An identifier the server accepts when registering a new user, as offered by ``NextAction/signup(identifiers:passwordRequirement:passkeyRequirement:)``.
public struct SignupIdentifier: Sendable, Equatable {

    /// The kind of identifier. Never ``IdentifierType/username``: the server does not offer username sign-up.
    public let type: IdentifierType

    /// Whether the server requires this identifier for registration.
    public let isRequired: Bool

    /// Creates a sign-up identifier description.
    ///
    /// - Parameters:
    ///   - type:       The kind of identifier.
    ///   - isRequired: Whether the server requires this identifier for registration.
    public init(type: IdentifierType, isRequired: Bool) {
        self.type = type
        self.isRequired = isRequired
    }

}

// MARK: - CredentialRequirement

/// Whether a connection collects a credential, such as a password or a passkey, and whether the user must provide it.
///
/// - Note: Because this type has a `none` case, write `CredentialRequirement.none` (or rely on the type being known
///   from context) rather than `.none` where the value is wrapped in an `Optional`, which Swift reads as
///   `Optional.none`.
public enum CredentialRequirement: Sendable, Equatable {

    /// The connection does not collect this credential.
    case none

    /// The connection collects this credential, but the user can skip it.
    case optional

    /// The connection requires this credential.
    case required

}

// MARK: - SignupPassword

/// What the app needs to collect when the connection asks for a password at the last step of a sign-up, as offered by
/// ``NextAction/confirmSignup(password:passkey:)``.
///
/// The hints in ``complexity`` are advisory, so the app can guide the user as they type. The server is authoritative:
/// a password that satisfies the hints can still be rejected, in which case the request fails with
/// ``EmbeddedAuthErrorReason/InsufficientAuthorization/invalidPassword``.
public struct SignupPassword: Sendable, Equatable {

    /// Whether the user must provide a password.
    ///
    /// When `false` the user can skip it by calling ``EmbeddedAuth/confirmSignup(password:)`` with `nil`. When the
    /// next action carries a passkey offer, the user can sign up with `confirmSignup(passkey:)` instead, even if the
    /// password is required.
    ///
    /// The server does not repeat this flag when it offers ``NextAction/confirmSignup(password:passkey:)``. The SDK takes it from the
    /// flow so far: it is `true` only when the sign-up offer said the password is required, or when the server has
    /// already answered a confirmation with
    /// ``EmbeddedAuthErrorReason/InsufficientAuthorization/passwordRequired``. Otherwise it is `false`, and a skipped
    /// password that the connection needs is rejected with that same reason, which makes it `true` from then on.
    public let isRequired: Bool

    /// Advisory hints about the password rules.
    public let complexity: SignupPasswordComplexity

    /// Creates a description of the password to collect.
    ///
    /// - Parameters:
    ///   - isRequired: Whether the user must provide a password.
    ///   - complexity: Advisory hints about the password rules.
    public init(isRequired: Bool, complexity: SignupPasswordComplexity) {
        self.isRequired = isRequired
        self.complexity = complexity
    }

}

// MARK: - SignupPasswordComplexity

/// Advisory hints about the password rules of the connection, as offered by ``SignupPassword/complexity``.
///
/// The hints are never stricter than the server, but they can be looser: rules that cannot be expressed here, such as
/// "at least 3 of the 4 character types", are not included and are still enforced. The server is authoritative, so a
/// password that satisfies the hints can still be rejected.
public struct SignupPasswordComplexity: Sendable, Equatable {

    /// Minimum password length, counted in UTF-16 code units.
    ///
    /// Count with `password.utf16.count`, not `password.count`: the two differ for characters such as emoji.
    public let minLength: Int

    /// Character types the password must contain. All of them are required.
    ///
    /// Empty when the server lists none. Character types this SDK version does not recognise are left out.
    public let characterTypes: [CharacterType]

    /// Creates a description of the password rules.
    ///
    /// - Parameters:
    ///   - minLength:      Minimum password length, counted in UTF-16 code units.
    ///   - characterTypes: Character types the password must contain. All of them are required.
    public init(minLength: Int, characterTypes: [CharacterType]) {
        self.minLength = minLength
        self.characterTypes = characterTypes
    }

    /// A kind of character a password must contain.
    public enum CharacterType: String, Sendable, Equatable, CaseIterable {
        /// A lowercase letter.
        case lowercase
        /// An uppercase letter.
        case uppercase
        /// A digit.
        case number
        /// A special character, such as `!` or `#`.
        case special
    }

}

// MARK: - OtpChannel

/// The delivery channel for a one-time password.
public enum OtpChannel: String, Sendable, CaseIterable {
    /// Delivered via email.
    case email
    /// Delivered via SMS.
    case sms
    /// Delivered via voice call.
    case voice
    /// Time-based authenticator app code.
    case totp
}

// MARK: - PhoneDeliveryMethod

/// The delivery method of a phone OTP, for a challenge or when enrolling a phone.
public enum PhoneDeliveryMethod: String, Sendable, Equatable, CaseIterable {
    /// SMS text message.
    case text
    /// Voice call.
    case voice
}

// MARK: - EmbeddedAction

/// Wire strings used in request bodies and for parsing `next` menus.
enum EmbeddedAction: String, Sendable, CaseIterable {

    /// Identify by email.
    case identifyEmail  = "action:identify:email:v1"

    /// Identify by phone.
    case identifyPhone  = "action:identify:phone:v1"

    /// Identify by username.
    case identifyUsername = "action:identify:username:v1"

    /// Request an email OTP challenge.
    case challengeEmail = "action:challenge:email:v1"

    /// Request a phone OTP challenge.
    case challengePhone = "action:challenge:phone:v1"

    /// Request a push notification challenge.
    case challengePush  = "action:challenge:push:v1"

    /// Submit an OTP to verify identity.
    case verifyOTP      = "action:verify:otp:v1"

    /// Poll for push notification approval.
    case verifyOob      = "action:verify:oob:v1"

    /// Submit the user's password.
    case verifyPassword = "action:verify:password:v1"

    /// Submit a recovery code.
    case verifyRecoveryCode  = "action:verify:recovery-code:v1"

    /// Confirm the rotated recovery code has been recorded.
    case confirmRecoveryCode = "action:confirm:recovery-code:v1"

    /// Start registering a new user.
    case signup = "action:signup:v1"

    /// Confirm the registration and complete the flow.
    case confirmSignup = "action:signup:confirm:v1"

    /// Start enrolling an authenticator app.
    case enrollTotp = "action:enroll:totp:v1"

    /// Submit the code of the authenticator app being enrolled.
    case confirmTotp = "action:confirm:totp:v1"

    /// Start enrolling a phone.
    case enrollPhone = "action:enroll:phone:v1"

    /// Start enrolling push notifications.
    case enrollPush = "action:enroll:push:v1"

    /// Ask the server for a recovery code.
    case enrollRecoveryCode = "action:enroll:recovery-code:v1"

    #if PASSKEYS_PLATFORM
    /// Submit a passkey assertion to sign the user in.
    case verifyPasskey = "action:verify:passkey:v1"
    #endif

}

// MARK: - OtpType

/// The type of one-time password used in ``EmbeddedAuth/verifyOtp(_:type:)``.
public enum OtpType: String, Sendable {

    /// An out-of-band code delivered over email, SMS, or voice.
    case oob

    /// A time-based code from an authenticator app (TOTP).
    case totp

}
