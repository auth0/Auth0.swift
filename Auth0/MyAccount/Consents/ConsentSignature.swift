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
        self.jws = jws
        self.kid = kid
    }

}
