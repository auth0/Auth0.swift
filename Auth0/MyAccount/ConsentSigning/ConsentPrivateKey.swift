#if WEB_AUTH_PLATFORM
import Foundation
import CryptoKit
@preconcurrency import LocalAuthentication

// A private key that can sign a consent. The production implementation is backed by the Secure Enclave. Tests inject
// their own implementation.
protocol ConsentPrivateKey: Sendable {
    var publicKey: P256.Signing.PublicKey { get }
    var dataRepresentation: Data { get }

    /// Signs `data` and returns the raw `r || s` signature. The user is asked to authenticate, with `reason` as the
    /// prompt text. This blocks until the user is done. Calling `cancellation.cancel()` dismisses the prompt.
    func signature(for data: Data,
                   reason: String,
                   cancellation: ConsentSigningCancellation) throws(ConsentSigningError) -> Data
}

// Lets a cancelled `sign` call dismiss the authentication prompt from another thread.
final class ConsentSigningCancellation: @unchecked Sendable {

    private let lock = NSLock()
    private var cancelled = false
    private var handler: (@Sendable () -> Void)?

    var isCancelled: Bool { lock.withLock { cancelled } }

    /// Runs `handler` on cancellation. Returns `false` without storing it if the signing is already cancelled.
    func onCancel(_ handler: @escaping @Sendable () -> Void) -> Bool {
        return lock.withLock {
            guard !cancelled else { return false }
            self.handler = handler
            return true
        }
    }

    func cancel() {
        let handler: (@Sendable () -> Void)? = lock.withLock {
            cancelled = true
            defer { self.handler = nil }
            return self.handler
        }
        handler?()
    }

}

protocol ConsentKeyProvider: Sendable {
    var isAvailable: Bool { get }
    func checkCanUse(_ protection: ConsentSigningProtection) throws(ConsentSigningError)
    func generate(_ protection: ConsentSigningProtection) throws(ConsentSigningError) -> ConsentPrivateKey
    func restore(_ data: Data) throws(ConsentSigningError) -> ConsentPrivateKey
}

// MARK: - Secure Enclave

struct SecureEnclaveConsentKeyProvider: ConsentKeyProvider {

    var isAvailable: Bool { SecureEnclave.isAvailable }

    func checkCanUse(_ protection: ConsentSigningProtection) throws(ConsentSigningError) {
        let context = LAContext()
        var error: NSError?
        let policy: LAPolicy = protection == .biometric ? .deviceOwnerAuthenticationWithBiometrics
                                                        : .deviceOwnerAuthentication

        guard !context.canEvaluatePolicy(policy, error: &error) else { return }

        guard protection == .biometric else {
            throw ConsentSigningError(code: .passcodeNotSet, cause: error)
        }
        let code = ConsentSigningError.laError(in: error).flatMap { LAError.Code(rawValue: $0.code) }
        switch code {
        case .passcodeNotSet: throw ConsentSigningError(code: .passcodeNotSet, cause: error)
        case .biometryLockout: return // The key can be created, the user can unlock biometrics later.
        default: throw ConsentSigningError(code: .biometricUnavailable, cause: error)
        }
    }

    func generate(_ protection: ConsentSigningProtection) throws(ConsentSigningError) -> ConsentPrivateKey {
        var accessError: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(nil,
                                                                  kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                                  protection.accessControlFlags,
                                                                  &accessError) else {
            let message = "Unable to create the access control for the key."
            throw ConsentSigningError(code: .cryptoOperationFailed(message), cause: accessError?.takeRetainedValue())
        }

        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: accessControl)
            return SecureEnclaveConsentPrivateKey(dataRepresentation: key.dataRepresentation,
                                                  publicKey: key.publicKey)
        } catch {
            let message = "Unable to create a key in the Secure Enclave."
            throw ConsentSigningError(code: .cryptoOperationFailed(message), cause: error)
        }
    }

    func restore(_ data: Data) throws(ConsentSigningError) -> ConsentPrivateKey {
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: data)
            return SecureEnclaveConsentPrivateKey(dataRepresentation: data, publicKey: key.publicKey)
        } catch {
            let message = "Unable to recreate the Secure Enclave key."
            throw ConsentSigningError(code: .cryptoOperationFailed(message), cause: error)
        }
    }

}

struct SecureEnclaveConsentPrivateKey: ConsentPrivateKey {

    let dataRepresentation: Data
    let publicKey: P256.Signing.PublicKey

    func signature(for data: Data,
                   reason: String,
                   cancellation: ConsentSigningCancellation) throws(ConsentSigningError) -> Data {
        do {
            let context = LAContext()
            context.localizedReason = reason
            context.localizedFallbackTitle = ""
            // Invalidating the context dismisses the prompt and fails the signature.
            guard cancellation.onCancel({ context.invalidate() }) else { throw ConsentSigningError.signingCancelled }
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: dataRepresentation,
                                                                authenticationContext: context)
            return try key.signature(for: data).rawRepresentation
        } catch {
            throw ConsentSigningError.mapSigningError(error)
        }
    }

}

// MARK: - Error mapping

// `TKError` domain and codes, from CryptoTokenKit.
private let tokenErrorDomain = "CryptoTokenKit"
private let tokenErrorCorruptedData = -3
private let tokenErrorCanceledByUser = -4
private let tokenErrorAuthenticationFailed = -5
private let tokenErrorObjectNotFound = -6

extension ConsentSigningError {

    /// Finds an `LAError` in `error` or in its underlying errors. CryptoKit can wrap the original error.
    static func laError(in error: Error?) -> NSError? {
        var current = error as NSError?
        while let nsError = current {
            if nsError.domain == LAError.errorDomain { return nsError }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    /// Maps an error raised while signing to a ``ConsentSigningError``. The original error is kept as the cause.
    static func mapSigningError(_ error: Error) -> ConsentSigningError {
        if let error = error as? ConsentSigningError { return error }

        if let nsError = laError(in: error), let code = LAError.Code(rawValue: nsError.code) {
            switch code {
            case .userCancel, .appCancel, .systemCancel, .userFallback, .authenticationFailed:
                return ConsentSigningError(code: .signingCancelled, cause: error)
            case .biometryLockout:
                return ConsentSigningError(code: .lockedOut, cause: error)
            case .biometryNotAvailable, .biometryNotEnrolled:
                return ConsentSigningError(code: .biometricUnavailable, cause: error)
            case .passcodeNotSet:
                return ConsentSigningError(code: .passcodeNotSet, cause: error)
            default:
                break
            }
        }

        if let mapped = mapTokenError(error) { return mapped }

        let nsError = error as NSError
        if nsError.domain == NSOSStatusErrorDomain && nsError.code == Int(errSecItemNotFound) {
            return ConsentSigningError(code: .keyInvalidated, cause: error)
        }

        return ConsentSigningError(code: .cryptoOperationFailed("Unable to sign the consent."), cause: error)
    }

    // Maps the CryptoTokenKit codes we recognize. Any other code returns `nil`.
    private static func mapTokenError(_ error: Error) -> ConsentSigningError? {
        let nsError = error as NSError
        guard nsError.domain == tokenErrorDomain else { return nil }

        switch nsError.code {
        case tokenErrorCanceledByUser, tokenErrorAuthenticationFailed:
            return ConsentSigningError(code: .signingCancelled, cause: error)
        // Best effort: a missing or corrupted key most likely means the key was invalidated, for example after a
        // biometric enrollment change. Needs confirming on a device.
        case tokenErrorCorruptedData, tokenErrorObjectNotFound:
            return ConsentSigningError(code: .keyInvalidated, cause: error)
        default:
            return nil
        }
    }

}
#endif
