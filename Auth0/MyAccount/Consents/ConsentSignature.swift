import Foundation

/// A signature over a consent decision.
public struct ConsentSignature: Sendable, Equatable {

    /// The compact ES256 JWS.
    public let jws: String

    /// The identifier of the registered signing key, e.g. `csk_72jbvv7LfRKYp59gtRLtkn`.
    public let kid: String

    /// Creates a ``ConsentSignature``.
    ///
    /// - Parameters:
    ///   - jws: The compact ES256 JWS.
    ///   - kid: The identifier of the registered signing key.
    public init(jws: String, kid: String) {
        self.init(jws: jws, kid: kid, consentId: nil)
    }

    // The consent this signature was made for, when known. Signatures made by ``ConsentSigningKey`` always have it.
    let consentId: String?

    init(jws: String, kid: String, consentId: String?) {
        self.jws = jws
        self.kid = kid
        self.consentId = consentId
    }

}
