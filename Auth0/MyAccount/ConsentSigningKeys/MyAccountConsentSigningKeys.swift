#if WEB_AUTH_PLATFORM
import Foundation

/// My Account API sub-client for managing the current user's consent signing keys.
///
/// A consent signing key lets the user approve consents from this device: the private key stays in the Secure
/// Enclave, and Auth0 holds the public key. Generate a key with ``ConsentSigningKey/generate(label:protection:)``,
/// then register it with ``registerKey(_:deviceIdentifier:)``.
///
/// - Important: Registering a key needs an access token with a `sub` claim. Other tokens fail with
///   ``ConsentSigningError/invalidAccessToken``, wrapped in a ``MyAccountError`` as its `cause`.
///
/// - Note: ``Logger`` implementations receive the requests as they are, including the public key and the device
///   identifier in the body of the registration request.
///
/// This API is currently in Early Access and might change before General Availability.
///
/// ## See Also
/// - ``MyAccount``
/// - ``MyAccountError``
/// - ``ConsentSigningKey``
/// - ``ConsentSigningError``
public protocol MyAccountConsentSigningKeys: MyAccountClient {

    /// Registers the public key of a consent signing key with Auth0.
    ///
    /// On success, the key stores its registration, so ``ConsentSigningKey/registeredKid`` returns the key
    /// identifier and the key can sign consents.
    ///
    /// The request fails before it is sent if the access token has no `sub` claim, if the key is no longer on
    /// this device, if the key is already registered from this device, or if a registration for the same key label
    /// is already in progress in this app. In those cases the ``MyAccountError`` has a ``ConsentSigningError`` as
    /// its `cause`: ``ConsentSigningError/invalidAccessToken``, ``ConsentSigningError/keyNotFound``,
    /// ``ConsentSigningError/keyAlreadyRegistered``, ``ConsentSigningError/keyBelongsToAnotherUser`` or
    /// ``ConsentSigningError/registrationInProgress``. A registration that has expired counts as not registered, so
    /// the key can be registered again.
    ///
    /// Before sending the request, this reads the key from the Keychain and the Secure Enclave on the thread that
    /// starts the request, which is the main actor when you use the `async` `start()`.
    ///
    /// ## Scopes Required
    ///
    /// `create:me:consent_signing_keys`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// let label = "consent-\(userID)"
    /// let key = try ConsentSigningKey.load(label: label)
    ///     ?? ConsentSigningKey.generate(label: label, protection: .biometric)
    /// guard key.registeredKid == nil else { return } // Already registered from this device
    ///
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consentSigningKeys
    ///     .registerKey(key, deviceIdentifier: "my-iphone")
    ///     .start { result in
    ///         switch result {
    ///         case .success(let registeredKey):
    ///             print("Registered key: \(registeredKey.kid)")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Important: A second call for the same key, while the first is still running, fails with
    ///   ``ConsentSigningError/registrationInProgress``. This covers separate calls only: don't start the same
    ///   returned request more than once. Don't call ``deleteKey(by:)`` or any method that changes
    ///   the key from multiple threads for the same key at the same time. There is no locking for those.
    ///
    /// - Warning: Don't override `jwk` or `device_identifier` with ``Requestable/parameters(_:)``. Pass the device
    ///   identifier as `deviceIdentifier`. Overriding `jwk` registers a different public key than the one this
    ///   device stores, so every signature with this key fails.
    ///
    /// - Note: If Auth0 registers the key but this device fails to store the registration, the request fails with
    ///   a ``MyAccountError`` whose `cause` is ``ConsentSigningError/keychainOperationFailed`` and whose
    ///   description includes the `kid`. The registration is not stored on this device, so `registeredKid` is
    ///   `nil` and the key can't sign yet. Delete that key with ``deleteKey(by:)``, then call
    ///   this method again. If you call it again without deleting the key first, the first key stays on Auth0 and
    ///   counts toward the key limit. Keys also expire.
    ///
    /// - Parameters:
    ///   - key:              The key to register.
    ///   - deviceIdentifier: An identifier for this device, shown when listing the registered keys.
    /// - Returns: A request that will yield the registered key.
    func registerKey(_ key: ConsentSigningKey,
                     deviceIdentifier: String) -> any Requestable<RegisteredConsentSigningKey, MyAccountError>

    /// Retrieves the consent signing keys registered for the current user.
    ///
    /// ## Scopes Required
    ///
    /// `read:me:consent_signing_keys`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consentSigningKeys
    ///     .getKeys()
    ///     .start { result in
    ///         switch result {
    ///         case .success(let keys):
    ///             print("Obtained keys: \(keys)")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Returns: A request that will yield the registered keys.
    func getKeys() -> any Requestable<[RegisteredConsentSigningKey], MyAccountError>

    /// Retrieves a registered consent signing key.
    ///
    /// ## Scopes Required
    ///
    /// `read:me:consent_signing_keys`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consentSigningKeys
    ///     .getKey(by: "csk_72jbvv7LfRKYp59gtRLtkn")
    ///     .start { result in
    ///         switch result {
    ///         case .success(let key):
    ///             print("Obtained key: \(key)")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Parameter kid: The identifier of the key, for example `csk_72jbvv7LfRKYp59gtRLtkn`.
    /// - Returns: A request that will yield the registered key.
    func getKey(by kid: String) -> any Requestable<RegisteredConsentSigningKey, MyAccountError>

    /// Deletes a registered consent signing key from Auth0, and from this device if it is the key registered
    /// here for the same user.
    ///
    /// Auth0 deletes the key first. If that fails, the key on this device is left untouched. Deleting a key that
    /// doesn't exist succeeds. The device is only cleaned up when the access token has a `sub` claim, which is
    /// needed to check that the local key belongs to the same user. Without it, the request still succeeds and
    /// the key on this device is left untouched.
    ///
    /// ## Scopes Required
    ///
    /// `delete:me:consent_signing_keys`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consentSigningKeys
    ///     .deleteKey(by: "csk_72jbvv7LfRKYp59gtRLtkn")
    ///     .start { result in
    ///         switch result {
    ///         case .success:
    ///             print("Deleted key")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Important: Don't call this method, ``registerKey(_:deviceIdentifier:)`` or any method that changes the
    ///   key from multiple threads for the same key at the same time. There is no locking.
    ///
    /// - Note: If Auth0 deletes the key but removing it from this device fails, the request fails with a
    ///   ``MyAccountError`` whose `cause` is ``ConsentSigningError/keychainOperationFailed``. The key is gone from
    ///   Auth0: call ``ConsentSigningKey/delete(label:)`` to remove it from this device.
    ///
    /// - Parameter kid: The identifier of the key, for example `csk_72jbvv7LfRKYp59gtRLtkn`.
    /// - Returns: A request that will yield `Void` on success.
    func deleteKey(by kid: String) -> any Requestable<Void, MyAccountError>

}
#endif
