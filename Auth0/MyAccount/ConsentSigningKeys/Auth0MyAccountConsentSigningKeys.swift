#if WEB_AUTH_PLATFORM
import Foundation

struct Auth0MyAccountConsentSigningKeys: MyAccountConsentSigningKeys {

    let url: URL
    let session: URLSession
    let token: String
    let environment: ConsentSigningEnvironment

    var auth0ClientInfo: Auth0ClientInfo
    var logger: Logger?
    var dpop: DPoP?

    init(token: String,
         url: URL,
         session: URLSession = .shared,
         auth0ClientInfo: Auth0ClientInfo = Auth0ClientInfo(),
         logger: Logger? = nil,
         dpop: DPoP? = nil,
         environment: ConsentSigningEnvironment = .live) {
        self.token = token
        self.url = url
        self.session = session
        self.auth0ClientInfo = auth0ClientInfo
        self.logger = logger
        self.dpop = dpop
        self.environment = environment
    }

    // MARK: - Register

    func registerKey(_ key: ConsentSigningKey,
                     deviceIdentifier: String) -> any Requestable<RegisteredConsentSigningKey, MyAccountError> {
        let payload: [String: Any] = ["jwk": ConsentSigningKeyJWK(from: key.publicKey).jsonObject,
                                      "device_identifier": deviceIdentifier]
        let claim = ConsentRegistrationClaim(label: key.label)
        let validator = RegisterConsentSigningKeyValidator(token: token,
                                                           url: url,
                                                           key: key,
                                                           environment: environment,
                                                           claim: claim)
        let environment = self.environment
        let label = key.label
        let owner = try? KeyOwner(token: token, url: url)
        let thumbprint = ECPublicKey(from: key.publicKey).thumbprint()

        return Request(session: session,
                       url: self.url.appending("consent-signing-keys"),
                       method: "POST",
                       requestValidator: [validator],
                       handle: { @Sendable result, callback in
                           myAcccountDecodable(result: result) { (decoded: Result<RegisteredConsentSigningKey, MyAccountError>) in
                               let outcome = Self.storeRegistration(decoded,
                                                                    owner: owner,
                                                                    thumbprint: thumbprint,
                                                                    label: label,
                                                                    environment: environment)
                               // Held until the registration is stored or rolled back.
                               claim.release()
                               callback(outcome)
                           }
                       },
                       parameters: payload,
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    // MARK: - Get

    func getKeys() -> any Requestable<[RegisteredConsentSigningKey], MyAccountError> {
        return Request(session: session,
                       url: url.appending("consent-signing-keys"),
                       method: "GET",
                       handle: { @Sendable result, callback in getConsentSigningKeysDecodable(from: result, callback: callback) },
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    func getKey(by kid: String) -> any Requestable<RegisteredConsentSigningKey, MyAccountError> {
        return Request(session: session,
                       url: url.appending("consent-signing-keys").appending(pathSegment: kid),
                       method: "GET",
                       handle: { @Sendable result, callback in myAcccountDecodable(result: result, callback: callback) },
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    // Stores the registration on this device. If that fails, removes what was written and reports the kid, so the
    // app can delete the key from Auth0.
    private static func storeRegistration(_ decoded: Result<RegisteredConsentSigningKey, MyAccountError>,
                                          owner: KeyOwner?,
                                          thumbprint: String,
                                          label: String,
                                          environment: ConsentSigningEnvironment)
        -> Result<RegisteredConsentSigningKey, MyAccountError> {
        guard case .success(let registered) = decoded else { return decoded }
        guard let owner else { return .failure(MyAccountError(cause: ConsentSigningError.invalidAccessToken)) }
        do throws(ConsentSigningError) {
            let metadata = ConsentKeyMetadataStore.Metadata(kid: registered.kid,
                                                             domain: owner.domain,
                                                             sub: owner.sub,
                                                             thumbprint: thumbprint,
                                                             expiresAt: registered.expiresAt)
            try environment.metadataStore.save(metadata, forLabel: label)
            return .success(registered)
        } catch {
            // Don't leave a half-written registration behind.
            try? environment.metadataStore.delete(forLabel: label)
            let message = "The key was registered with Auth0 as \(registered.kid), but storing " +
                "its registration on this device failed."
            return .failure(MyAccountError(cause: ConsentSigningError(code: .keychainOperationFailed(message),
                                                                      cause: error)))
        }
    }

    // MARK: - Delete

    func deleteKey(by kid: String) -> any Requestable<Void, MyAccountError> {
        let token = self.token
        let url = self.url
        let environment = self.environment

        return Request(session: session,
                       url: self.url.appending("consent-signing-keys").appending(pathSegment: kid),
                       method: "DELETE",
                       handle: { @Sendable result, callback in
                           myAccountDecodableNoBody(from: result) { deleted in
                               guard case .success = deleted else { return callback(deleted) }
                               do throws(ConsentSigningError) {
                                   // Without a user to check the key against, the local key is left alone.
                                   if let owner = try? KeyOwner(token: token, url: url) {
                                       try Self.removeLocalKey(kid: kid, owner: owner, environment: environment)
                                   }
                                   callback(.success(()))
                               } catch {
                                   let message = "The key \(kid) was deleted from Auth0, but removing it from this " +
                                       "device failed. Call ConsentSigningKey.delete(label:)."
                                   callback(.failure(MyAccountError(cause: ConsentSigningError(
                                       code: .keychainOperationFailed(message),
                                       cause: error))))
                               }
                           }
                       },
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    // Removes the key on this device only if it is the one registered as `kid` by the same user and domain.
    private static func removeLocalKey(kid: String,
                                       owner: KeyOwner,
                                       environment: ConsentSigningEnvironment) throws(ConsentSigningError) {
        guard let label = try environment.metadataStore.label(forKid: kid),
              let metadata = try environment.metadataStore.metadata(forLabel: label),
              metadata.kid == kid,
              owner.owns(metadata) else { return }
        try ConsentSigningKey.delete(label: label, environment: environment)
    }

}
#endif
