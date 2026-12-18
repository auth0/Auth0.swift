#if WEB_AUTH_PLATFORM
import Foundation
import CryptoKit

/// A Secure Enclave P-256 key on this device, used to sign consent approvals.
///
/// The private key never leaves the Secure Enclave. Generating a key doesn't prompt the user, but every signature
/// does: the user must authenticate with the ``ConsentSigningProtection`` the key was generated with.
///
/// ```swift
/// let key = try ConsentSigningKey.generate(label: "default", protection: .biometric)
/// ```
///
/// - Note: Every method that `throws` only throws ``ConsentSigningError``.
///
/// ## Requirements
///
/// - Add `NSFaceIDUsageDescription` to your app's `Info.plist`, otherwise the system can't prompt for Face ID.
/// - A device with a Secure Enclave. The iOS Simulator doesn't have one, so ``generate(label:protection:)``
///   throws ``ConsentSigningError/hardwareUnavailable`` there.
///
/// This API is currently in Early Access and might change before General Availability.
///
/// ## See Also
/// - ``ConsentSigningProtection``
/// - ``ConsentSigningError``
public struct ConsentSigningKey: Sendable {

    /// The label that identifies the key on this device.
    public let label: String

    /// How the key is protected.
    public let protection: ConsentSigningProtection

    /// The public key.
    public let publicKey: P256.Signing.PublicKey

    let environment: ConsentSigningEnvironment

    /// The identifier Auth0 assigned to the key when it was registered from this device, or `nil` if the key is not
    /// registered. A registration that has expired counts as not registered.
    public var registeredKid: String? {
        return (try? registration())?.kid
    }

    // The stored registration, only if it belongs to this exact public key and has not expired. Throws if the
    // metadata can't be read.
    private func registration() throws(ConsentSigningError) -> ConsentKeyMetadataStore.Metadata? {
        guard let metadata = try environment.metadataStore.metadata(forLabel: label),
              metadata.thumbprint == ECPublicKey(from: publicKey).thumbprint(),
              !metadata.isExpired(at: environment.now()) else { return nil }
        return metadata
    }

    init(label: String,
         protection: ConsentSigningProtection,
         publicKey: P256.Signing.PublicKey,
         environment: ConsentSigningEnvironment) {
        self.label = label
        self.protection = protection
        self.publicKey = publicKey
        self.environment = environment
    }

    // MARK: - Generate, load, delete

    /// Generates a new Secure Enclave signing key and stores a reference to it in the Keychain.
    ///
    /// This doesn't prompt the user. Biometric protection requires biometrics to be available and enrolled, and
    /// both protections require a passcode to be set on the device.
    ///
    /// - Important: Don't call this method, ``delete(label:)`` or any other method that changes the key from
    ///   multiple threads for the same label at the same time. There is no locking.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// - Parameters:
    ///   - label:      The label that identifies the key on this device.
    ///   - protection: How the key is protected.
    /// - Returns: The new key.
    /// - Throws: A ``ConsentSigningError``. For example ``ConsentSigningError/hardwareUnavailable`` on the iOS
    ///   Simulator, ``ConsentSigningError/biometricUnavailable``, ``ConsentSigningError/passcodeNotSet`` or
    ///   ``ConsentSigningError/keyAlreadyExists``.
    public static func generate(label: String,
                                protection: ConsentSigningProtection) throws(ConsentSigningError) -> ConsentSigningKey {
        return try generate(label: label, protection: protection, environment: .live)
    }

    /// Loads an existing signing key. Only the public key is read, the user isn't prompted.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// - Parameter label: The label that identifies the key on this device.
    /// - Returns: The key, or `nil` if there is no key for the label.
    /// - Throws: A ``ConsentSigningError``.
    public static func load(label: String) throws(ConsentSigningError) -> ConsentSigningKey? {
        return try load(label: label, environment: .live)
    }

    /// Deletes the signing key and its stored registration data from this device. Deleting a key that doesn't
    /// exist does nothing.
    ///
    /// This only affects this device. It doesn't delete the key registered with Auth0.
    ///
    /// - Important: Don't call this method, ``generate(label:protection:)`` or any other method that changes the
    ///   key from multiple threads for the same label at the same time. There is no locking.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// - Parameter label: The label that identifies the key on this device.
    /// - Throws: A ``ConsentSigningError``.
    public static func delete(label: String) throws(ConsentSigningError) {
        try delete(label: label, environment: .live)
    }

    static func generate(label: String,
                         protection: ConsentSigningProtection,
                         environment: ConsentSigningEnvironment) throws(ConsentSigningError) -> ConsentSigningKey {
        guard environment.keyProvider.isAvailable else { throw ConsentSigningError.hardwareUnavailable }
        try environment.keyProvider.checkCanUse(protection)
        guard try environment.keyStore.get(label: label) == nil else { throw ConsentSigningError.keyAlreadyExists }

        // Registration data left behind by an earlier key with this label doesn't apply to the new key.
        try environment.metadataStore.delete(forLabel: label)

        let privateKey = try environment.keyProvider.generate(protection)
        try environment.keyStore.store(ConsentKeyBlob(data: privateKey.dataRepresentation, protection: protection),
                                       label: label)

        return ConsentSigningKey(label: label,
                                 protection: protection,
                                 publicKey: privateKey.publicKey,
                                 environment: environment)
    }

    static func load(label: String,
                     environment: ConsentSigningEnvironment) throws(ConsentSigningError) -> ConsentSigningKey? {
        guard let blob = try environment.keyStore.get(label: label) else { return nil }
        let privateKey = try environment.keyProvider.restore(blob.data)

        return ConsentSigningKey(label: label,
                                 protection: blob.protection,
                                 publicKey: privateKey.publicKey,
                                 environment: environment)
    }

    static func delete(label: String, environment: ConsentSigningEnvironment) throws(ConsentSigningError) {
        try environment.keyStore.remove(label: label)
        try environment.metadataStore.delete(forLabel: label)
    }

    // MARK: - Sign

    /// Signs a consent with this key. The user is asked to authenticate.
    ///
    /// The consent must not be expired, it must have authorization details, and this key must be registered with
    /// Auth0 from this device. These checks happen before the user is prompted.
    ///
    /// Cancelling the task that calls this method dismisses the prompt and throws
    /// ``ConsentSigningError/signingCancelled``.
    ///
    /// - Note: The signature covers the consent's `id`, `created_at` and `authorization_details`. Numbers in the
    ///   authorization details are signed in their normalized JSON form, for example `123.50` is signed as `123.5`.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// - Parameters:
    ///   - consent: The consent to sign.
    ///   - reason:  The text shown in the authentication prompt.
    /// - Returns: The signature.
    /// - Throws: A ``ConsentSigningError``. For example ``ConsentSigningError/consentExpired``,
    ///   ``ConsentSigningError/nothingToSign``, ``ConsentSigningError/keyNotRegistered``,
    ///   ``ConsentSigningError/signingCancelled``, ``ConsentSigningError/lockedOut`` or
    ///   ``ConsentSigningError/keyInvalidated``.
    public func sign(_ consent: Consent, reason: String) async throws(ConsentSigningError) -> ConsentSignature {
        guard consent.expiresAt > environment.now() else { throw ConsentSigningError.consentExpired }
        guard let details = consent.requestedDetails.authorizationDetails, !details.isEmpty else {
            throw ConsentSigningError.nothingToSign
        }
        guard let kid = try registration()?.kid else { throw ConsentSigningError.keyNotRegistered }
        guard let blob = try environment.keyStore.get(label: label) else { throw ConsentSigningError.keyNotFound }

        let signingInput: String
        do {
            let header = try ConsentJWS.header(kid: kid)
            let payload = try ConsentJWS.payload(for: consent, authorizationDetails: details)
            signingInput = ConsentJWS.signingInput(header: header, payload: payload)
        } catch {
            throw ConsentSigningError(code: .cryptoOperationFailed("Unable to build the consent payload."), cause: error)
        }

        let privateKey = try environment.keyProvider.restore(blob.data)

        guard !Task.isCancelled else { throw ConsentSigningError.signingCancelled }

        // Signing blocks while the authentication prompt is shown, so it runs on a dispatch queue instead of a
        // Swift concurrency thread. Cancelling the task dismisses the prompt.
        let cancellation = ConsentSigningCancellation()
        let data = Data(signingInput.utf8)
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Result<Data, ConsentSigningError>, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        continuation.resume(returning: .success(try privateKey.signature(for: data,
                                                                                         reason: reason,
                                                                                         cancellation: cancellation)))
                    } catch {
                        // A cancelled prompt can fail with any error, report it as a cancellation.
                        let mapped = ConsentSigningError.mapSigningError(error)
                        let cancelled = cancellation.isCancelled && !(ConsentSigningError.signingCancelled ~= mapped)
                        continuation.resume(returning: .failure(cancelled ? ConsentSigningError(code: .signingCancelled,
                                                                                                cause: error)
                                                                          : mapped))
                    }
                }
            }
        } onCancel: {
            cancellation.cancel()
        }

        switch result {
        case .success(let signature):
            return ConsentSignature(jws: ConsentJWS.compact(signingInput: signingInput, signature: signature),
                                    kid: kid,
                                    consentId: consent.id)
        case .failure(let error):
            throw error
        }
    }

    /// Signs a consent with this key. The user is asked to authenticate.
    ///
    /// See ``sign(_:reason:)`` for the checks and the signed content.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// - Parameters:
    ///   - consent:  The consent to sign.
    ///   - reason:   The text shown in the authentication prompt.
    ///   - callback: Called on the main actor with the signature, or a ``ConsentSigningError``.
    public func sign(_ consent: Consent,
                     reason: String,
                     callback: @escaping @MainActor @Sendable (Result<ConsentSignature, ConsentSigningError>) -> Void) {
        Task {
            do throws(ConsentSigningError) {
                let signature = try await self.sign(consent, reason: reason)
                await callback(.success(signature))
            } catch {
                await callback(.failure(error))
            }
        }
    }

}
#endif
