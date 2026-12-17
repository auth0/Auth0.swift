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
        let jwt: JWT
        do {
            jwt = try decode(jwt: token)
        } catch {
            throw ConsentSigningError(code: .invalidAccessToken, cause: error)
        }
        guard let host = url.host?.lowercased(), let sub = jwt.subject, !sub.isEmpty else {
            throw ConsentSigningError.invalidAccessToken
        }
        self.domain = host
        self.sub = sub
    }

    func owns(_ metadata: ConsentKeyMetadataStore.Metadata) -> Bool {
        return metadata.domain == domain && metadata.sub == sub
    }

}

// The key labels with a registration in progress in this process.
// @unchecked is safe here: `heldLabels` is only accessed on `queue`.
final class ConsentRegistrationRegistry: @unchecked Sendable {

    static let shared = ConsentRegistrationRegistry()

    private let queue = DispatchQueue(label: "com.auth0.sdk.consent-registration")
    private var heldLabels = Set<String>()

    // Runs `body` on the serial queue, so claims for the same label can't interleave.
    func sync<T>(_ body: (inout Set<String>) -> T) -> T {
        return queue.sync { body(&heldLabels) }
    }

}

// Allows one registration at a time per key label in this process. Each `registerKey` call has its own claim: its
// validator acquires it and its handler releases it.
// @unchecked is safe here: `isHeld` is only accessed on the registry's queue.
final class ConsentRegistrationClaim: @unchecked Sendable {

    private let label: String
    private let registry: ConsentRegistrationRegistry
    private var isHeld = false

    init(label: String, registry: ConsentRegistrationRegistry = .shared) {
        self.label = label
        self.registry = registry
    }

    // Acquiring a claim that this instance already holds succeeds, because a request validates again when it is
    // retried.
    func acquire() throws(ConsentSigningError) {
        let acquired = registry.sync { heldLabels in
            if isHeld { return true }
            guard heldLabels.insert(label).inserted else { return false }
            isHeld = true
            return true
        }
        guard acquired else { throw ConsentSigningError.registrationInProgress }
    }

    func release() {
        registry.sync { heldLabels in
            guard isHeld else { return }
            heldLabels.remove(label)
            isHeld = false
        }
    }

}

struct RegisterConsentSigningKeyValidator: RequestValidator {

    let token: String
    let url: URL
    let key: ConsentSigningKey
    let environment: ConsentSigningEnvironment
    let claim: ConsentRegistrationClaim

    // Acquires the claim before reading the stored registration, so another registration for the same label can't
    // store its registration in between. The claim is released if a check fails, otherwise the handler releases it.
    func validate() throws {
        try claim.acquire()
        do {
            let owner = try KeyOwner(token: token, url: url)

            // The key must still be on this device, and be the one that was passed in.
            guard let blob = try environment.keyStore.get(label: key.label),
                  try environment.keyProvider.restore(blob.data).publicKey.rawRepresentation == key.publicKey.rawRepresentation
            else { throw ConsentSigningError.keyNotFound }

            if let metadata = try environment.metadataStore.metadata(forLabel: key.label),
               metadata.thumbprint == ECPublicKey(from: key.publicKey).thumbprint(),
               !metadata.isExpired(at: environment.now()) {
                throw owner.owns(metadata) ? ConsentSigningError.keyAlreadyRegistered : ConsentSigningError.keyBelongsToAnotherUser
            }
        } catch {
            claim.release()
            throw error
        }
    }

}
#endif
