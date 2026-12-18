#if WEB_AUTH_PLATFORM
import Foundation

struct Auth0MyAccountConsents: MyAccountConsents {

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

    // MARK: - Get

    func getConsents() -> any Requestable<[Consent], MyAccountError> {
        return Request(session: session,
                       url: url.appending("consents"),
                       method: "GET",
                       handle: { @Sendable result, callback in getConsentsDecodable(from: result, callback: callback) },
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    func getConsent(by id: String) -> any Requestable<Consent, MyAccountError> {
        return Request(session: session,
                       url: consentURL(id),
                       method: "GET",
                       handle: { @Sendable result, callback in getConsentDecodable(from: result, callback: callback) },
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    // MARK: - Decide

    func approve(_ consent: Consent, signature: ConsentSignature) -> any Requestable<ConsentDecision, MyAccountError> {
        let validator = ConsentApprovalValidator(token: token,
                                                 url: url,
                                                 kid: signature.kid,
                                                 consentId: consent.id,
                                                 signatureConsentId: signature.consentId,
                                                 environment: environment)
        let payload: [String: Any] = ["decision": "approve", "signature": signature.jws, "kid": signature.kid]
        return decide(consent, payload: payload, requestValidator: [validator])
    }

    func deny(_ consent: Consent) -> any Requestable<ConsentDecision, MyAccountError> {
        return decide(consent, payload: ["decision": "deny"], requestValidator: [])
    }

    private func decide(_ consent: Consent,
                        payload: [String: Any],
                        requestValidator: [RequestValidator]) -> any Requestable<ConsentDecision, MyAccountError> {
        return Request(session: session,
                       url: consentURL(consent.id).appending(pathSegment: "decide"),
                       method: "POST",
                       requestValidator: requestValidator,
                       handle: { @Sendable result, callback in myAcccountDecodable(result: result, callback: callback) },
                       parameters: payload,
                       headers: defaultHeaders,
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo,
                       dpop: self.dpop)
    }

    // `{url}/consents/{id}`, with the id percent-encoded as a single path segment.
    private func consentURL(_ id: String) -> URL {
        return url.appending("consents").appending(pathSegment: id)
    }

}

// Checks, before a consent is approved, that the signing key is registered on this device by the current user.
struct ConsentApprovalValidator: RequestValidator {

    let token: String
    let url: URL
    let kid: String
    let consentId: String
    let signatureConsentId: String?
    let environment: ConsentSigningEnvironment

    func validate() throws {
        if let signatureConsentId, signatureConsentId != consentId { throw ConsentSigningError.signatureForAnotherConsent }

        let owner = try KeyOwner(token: token, url: url)

        guard let label = try environment.metadataStore.label(forKid: kid),
              let metadata = try environment.metadataStore.metadata(forLabel: label),
              metadata.kid == kid,
              !metadata.isExpired(at: environment.now()) else { throw ConsentSigningError.keyNotRegistered }

        guard owner.owns(metadata) else { throw ConsentSigningError.keyBelongsToAnotherUser }
    }

}
#endif
