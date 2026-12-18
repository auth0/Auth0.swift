#if WEB_AUTH_PLATFORM
import Foundation

/// Represents an error during a consent signing operation.
///
/// The ``ConsentSigningKey`` API only produces `ConsentSigningError` values.
///
/// This API is currently in Early Access and might change before General Availability.
public struct ConsentSigningError: Auth0Error, Sendable {

    enum Code: Equatable {
        case hardwareUnavailable
        case biometricUnavailable
        case passcodeNotSet
        case keyNotFound
        case keyAlreadyExists
        case keyNotRegistered
        case keyInvalidated
        case signingCancelled
        case lockedOut
        case consentExpired
        case nothingToSign
        case keyAlreadyRegistered
        case keyBelongsToAnotherUser
        case invalidAccessToken
        case signatureForAnotherConsent
        case registrationInProgress
        case keychainOperationFailed(String)
        case cryptoOperationFailed(String)
        case unknown(String)
    }

    let code: Code

    init(code: Code, cause: Error? = nil) {
        self.code = code
        self.cause = cause
    }

    /// The underlying `Error` value, if any. Defaults to `nil`.
    public let cause: Error?

    /// Description of the error.
    ///
    /// - Important: You should avoid displaying the error description to the user, it's meant for **debugging** only.
    public var debugDescription: String {
        self.appendCause(to: self.message)
    }

    /// The device has no Secure Enclave. This is always the case on the iOS Simulator.
    public static let hardwareUnavailable: ConsentSigningError = .init(code: .hardwareUnavailable)

    /// Biometrics are not available or not enrolled on this device, so a biometric-protected key can't be created.
    public static let biometricUnavailable: ConsentSigningError = .init(code: .biometricUnavailable)

    /// No passcode is set on this device.
    public static let passcodeNotSet: ConsentSigningError = .init(code: .passcodeNotSet)

    /// There is no key on this device for the label.
    public static let keyNotFound: ConsentSigningError = .init(code: .keyNotFound)

    /// A key with the label already exists on this device.
    public static let keyAlreadyExists: ConsentSigningError = .init(code: .keyAlreadyExists)

    /// The key is not registered with Auth0 from this device.
    public static let keyNotRegistered: ConsentSigningError = .init(code: .keyNotRegistered)

    /// The key can no longer be used, for example because the biometric enrollment changed.
    /// Delete the key and generate a new one.
    public static let keyInvalidated: ConsentSigningError = .init(code: .keyInvalidated)

    /// The user cancelled the authentication prompt, or the authentication failed.
    public static let signingCancelled: ConsentSigningError = .init(code: .signingCancelled)

    /// Biometrics are locked out after too many failed attempts.
    public static let lockedOut: ConsentSigningError = .init(code: .lockedOut)

    /// The consent has expired.
    public static let consentExpired: ConsentSigningError = .init(code: .consentExpired)

    /// The consent has no authorization details to sign.
    public static let nothingToSign: ConsentSigningError = .init(code: .nothingToSign)

    /// The key is already registered with Auth0 from this device, for the user of the access token.
    public static let keyAlreadyRegistered: ConsentSigningError = .init(code: .keyAlreadyRegistered)

    /// The key is registered with Auth0 from this device for a different user, or a different domain.
    public static let keyBelongsToAnotherUser: ConsentSigningError = .init(code: .keyBelongsToAnotherUser)

    /// The access token is not a JWT, or it has no `sub` claim. When the token can't be decoded, the underlying
    /// error is available as the ``Auth0Error/cause-9wuyi``.
    public static let invalidAccessToken: ConsentSigningError = .init(code: .invalidAccessToken)

    /// The signature was made for a different consent than the one being approved.
    public static let signatureForAnotherConsent: ConsentSigningError = .init(code: .signatureForAnotherConsent)

    /// A registration for the key is already in progress in this app.
    public static let registrationInProgress: ConsentSigningError = .init(code: .registrationInProgress)

    /// A Keychain operation failed.
    /// The underlying `Error` value, if any, can be accessed via the ``Auth0Error/cause-9wuyi`` property.
    public static let keychainOperationFailed: ConsentSigningError = .init(code: .keychainOperationFailed(""))

    /// A cryptographic operation failed.
    /// The underlying `Error` value, if any, can be accessed via the ``Auth0Error/cause-9wuyi`` property.
    public static let cryptoOperationFailed: ConsentSigningError = .init(code: .cryptoOperationFailed(""))

    /// An unexpected error occurred.
    public static let unknown: ConsentSigningError = .init(code: .unknown(""))

}

extension ConsentSigningError {

    var message: String {
        switch self.code {
        case .hardwareUnavailable: return "The Secure Enclave is not available on this device."
        case .biometricUnavailable: return "Biometric authentication is not available or not enrolled on this device."
        case .passcodeNotSet: return "A passcode is not set on this device."
        case .keyNotFound: return "No consent signing key was found on this device."
        case .keyAlreadyExists: return "A consent signing key with this label already exists on this device."
        case .keyNotRegistered: return "The consent signing key is not registered with Auth0 from this device."
        case .keyInvalidated: return "The consent signing key is no longer valid. Generate a new key."
        case .signingCancelled: return "The user cancelled the authentication, or the authentication failed."
        case .lockedOut: return "Biometric authentication is locked out."
        case .consentExpired: return "The consent has expired."
        case .nothingToSign: return "The consent has no authorization details to sign."
        case .keyAlreadyRegistered: return "The consent signing key is already registered with Auth0 from this device."
        case .keyBelongsToAnotherUser: return "The consent signing key is registered with Auth0 for a different user or domain."
        case .invalidAccessToken: return "The access token is not a JWT, or it has no sub claim."
        case .signatureForAnotherConsent: return "The signature was made for a different consent."
        case .registrationInProgress: return "A registration for this consent signing key is already in progress."
        case .keychainOperationFailed(let message): return message.isEmpty ? "A Keychain operation failed." : message
        case .cryptoOperationFailed(let message): return message.isEmpty ? "A cryptographic operation failed." : message
        case .unknown(let message): return message.isEmpty ? "An unexpected error occurred." : message
        }
    }

}

// MARK: - Equatable

extension ConsentSigningError: Equatable {

    /// Conformance to `Equatable`. Two errors are equal when their codes are equal, including the message of the
    /// codes that carry one. The `cause` is ignored.
    public static func == (lhs: ConsentSigningError, rhs: ConsentSigningError) -> Bool {
        return lhs.code == rhs.code
    }

}

// MARK: - Pattern Matching Operator

public extension ConsentSigningError {

    /// Matches `ConsentSigningError` values in a switch statement.
    static func ~= (lhs: ConsentSigningError, rhs: ConsentSigningError) -> Bool {
        return lhs.code.kind == rhs.code.kind
    }

    /// Matches `Error` values in a switch statement.
    static func ~= (lhs: ConsentSigningError, rhs: Error) -> Bool {
        guard let rhs = rhs as? ConsentSigningError else { return false }
        return lhs.code.kind == rhs.code.kind
    }

}

extension ConsentSigningError.Code {

    // The code without its message, so that `~=` matches regardless of the message.
    var kind: String {
        switch self {
        case .keychainOperationFailed: return "keychainOperationFailed"
        case .cryptoOperationFailed: return "cryptoOperationFailed"
        case .unknown: return "unknown"
        default: return String(describing: self)
        }
    }

}
#endif
