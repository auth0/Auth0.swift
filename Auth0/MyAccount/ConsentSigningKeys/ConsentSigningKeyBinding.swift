#if WEB_AUTH_PLATFORM
import Foundation
import JWTDecode

// Who a registered key belongs to: the domain the My Account API client talks to, and the `sub` of its access token.
struct KeyOwner: Equatable, Sendable {

    let domain: String
    let sub: String

    init(domain: String, sub: String) {
        self.domain = domain
        self.sub = sub
    }

    init(token: String, url: URL) throws(ConsentSigningError) {
        guard let host = url.host?.lowercased(),
              let jwt = try? decode(jwt: token),
              let sub = jwt.subject, !sub.isEmpty else {
            throw ConsentSigningError.invalidAccessToken
        }
        self.domain = host
        self.sub = sub
    }

    func owns(_ metadata: ConsentKeyMetadataStore.Metadata) -> Bool {
        return metadata.domain == domain && metadata.sub == sub
    }

}

struct RegisterConsentSigningKeyValidator: RequestValidator {

    let token: String
    let url: URL
    let key: ConsentSigningKey
    let environment: ConsentSigningEnvironment

    func validate() throws {
        let owner = try KeyOwner(token: token, url: url)

        // The key must still be on this device, and be the one that was passed in.
        guard let blob = try environment.keyStore.get(label: key.label),
              try environment.keyProvider.restore(blob.data).publicKey.rawRepresentation == key.publicKey.rawRepresentation
        else { throw ConsentSigningError.keyNotFound }

        if let metadata = try environment.metadataStore.metadata(forLabel: key.label),
           metadata.thumbprint == ECPublicKey(from: key.publicKey).thumbprint() {
            throw owner.owns(metadata) ? ConsentSigningError.keyAlreadyRegistered : ConsentSigningError.keyBelongsToAnotherUser
        }
    }

}

struct DeleteConsentSigningKeyValidator: RequestValidator {

    let token: String
    let url: URL

    func validate() throws {
        _ = try KeyOwner(token: token, url: url)
    }

}
#endif
