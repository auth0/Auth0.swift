#if WEB_AUTH_PLATFORM
import Foundation

/// My Account API sub-client for retrieving the current user's consents and approving or denying them.
///
/// A ``Consent`` is a pending request that the user can approve or deny. To approve a consent that requires
/// proof of the user's approval, sign it first with ``ConsentSigningKey/sign(_:reason:)``, then pass the
/// ``ConsentSignature`` to ``approve(_:signature:)``. A consent whose audience requires signed consent can only be
/// approved with a signature. Denying a consent needs no signature.
///
/// - Note: ``Logger`` implementations receive the requests as they are, including the signature in the body of the
///   approval request.
///
/// This API is currently in Early Access and might change before General Availability.
///
/// ## See Also
/// - ``MyAccount``
/// - ``MyAccountError``
/// - ``Consent``
/// - ``ConsentDecision``
/// - ``ConsentSigningKey``
public protocol MyAccountConsents: MyAccountClient {

    /// Retrieves the consents of the current user.
    ///
    /// The request fails if the response can't be decoded, including when any of the consents in it is invalid. No
    /// consent is dropped silently.
    ///
    /// ## Scopes Required
    ///
    /// `read:me:consents`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consents
    ///     .getConsents()
    ///     .start { result in
    ///         switch result {
    ///         case .success(let consents):
    ///             print("Obtained consents: \(consents)")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Returns: A request that will yield the consents.
    func getConsents() -> any Requestable<[Consent], MyAccountError>

    /// Retrieves a consent of the current user.
    ///
    /// The request fails with a ``MyAccountError`` whose `statusCode` is `404` if there is no consent with that
    /// identifier.
    ///
    /// ## Scopes Required
    ///
    /// `read:me:consents`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consents
    ///     .getConsent(by: "cns_a39aZZt4Vh7KRMbxZt8wVE")
    ///     .start { result in
    ///         switch result {
    ///         case .success(let consent):
    ///             print("Obtained consent: \(consent)")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Parameter id: The identifier of the consent, for example `cns_a39aZZt4Vh7KRMbxZt8wVE`.
    /// - Returns: A request that will yield the consent.
    func getConsent(by id: String) -> any Requestable<Consent, MyAccountError>

    /// Approves a consent with a signature made by a consent signing key registered by the current user.
    ///
    /// The request fails before it is sent if the access token has no `sub` claim, or if the signing key is not
    /// registered on this device, has expired, or belongs to another user or domain, if the registration can't be
    /// read, or if the signature was made for a different consent. In those cases the ``MyAccountError`` has a
    /// ``ConsentSigningError`` as its `cause`: ``ConsentSigningError/invalidAccessToken``,
    /// ``ConsentSigningError/keyNotRegistered``, ``ConsentSigningError/keyBelongsToAnotherUser``,
    /// ``ConsentSigningError/keychainOperationFailed`` or ``ConsentSigningError/signatureForAnotherConsent``.
    ///
    /// Approving a consent that was already decided, or that has expired, fails with a ``MyAccountError`` whose
    /// `statusCode` is `409`. An unknown consent fails with `404`.
    ///
    /// ## Scopes Required
    ///
    /// `create:me:consents`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// do {
    ///     let signature = try await key.sign(consent, reason: "Approve payment")
    ///     let decision = try await Auth0
    ///         .myAccount(token: apiCredentials.accessToken)
    ///         .consents
    ///         .approve(consent, signature: signature)
    ///         .start()
    ///     print("Decision: \(decision.status)")
    /// } catch {
    ///     print("Failed with: \(error)")
    /// }
    /// ```
    ///
    /// - Warning: Don't override `decision`, `signature` or `kid` with ``Requestable/parameters(_:)``.
    ///
    /// - Parameters:
    ///   - consent:   The consent to approve.
    ///   - signature: The signature over the consent, made with ``ConsentSigningKey/sign(_:reason:)``.
    /// - Returns: A request that will yield the recorded decision.
    func approve(_ consent: Consent, signature: ConsentSignature) -> any Requestable<ConsentDecision, MyAccountError>

    /// Denies a consent. Denying needs no signature.
    ///
    /// Denying a consent that was already decided, or that has expired, fails with a ``MyAccountError`` whose
    /// `statusCode` is `409`. An unknown consent fails with `404`.
    ///
    /// ## Scopes Required
    ///
    /// `create:me:consents`
    ///
    /// ## Usage
    ///
    /// ```swift
    /// Auth0
    ///     .myAccount(token: apiCredentials.accessToken)
    ///     .consents
    ///     .deny(consent)
    ///     .start { result in
    ///         switch result {
    ///         case .success(let decision):
    ///             print("Decision: \(decision.status)")
    ///         case .failure(let error):
    ///             print("Failed with: \(error)")
    ///         }
    ///     }
    /// ```
    ///
    /// - Parameter consent: The consent to deny.
    /// - Returns: A request that will yield the recorded decision.
    func deny(_ consent: Consent) -> any Requestable<ConsentDecision, MyAccountError>

}
#endif
