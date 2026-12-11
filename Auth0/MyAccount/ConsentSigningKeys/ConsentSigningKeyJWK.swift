#if WEB_AUTH_PLATFORM
import Foundation
import CryptoKit

// The public key of a consent signing key, as the JSON Web Key sent when registering it. It has no `kid`: Auth0
// assigns it.
struct ConsentSigningKeyJWK: Encodable, Equatable {

    enum CodingKeys: String, CodingKey {
        case type = "kty"
        case curve = "crv"
        case x // swiftlint:disable:this identifier_name
        case y // swiftlint:disable:this identifier_name
        case use
        case algorithm = "alg"
    }

    let type = "EC"
    let curve = "P-256"
    let x: String // swiftlint:disable:this identifier_name
    let y: String // swiftlint:disable:this identifier_name
    let use = "sig"
    let algorithm = "ES256"

    init(from publicKey: P256.Signing.PublicKey) {
        let bytes = publicKey.rawRepresentation
        self.x = bytes.prefix(32).encodeBase64URLSafe()
        self.y = bytes.suffix(32).encodeBase64URLSafe()
    }

    var jsonObject: [String: Any] {
        return [
            CodingKeys.type.rawValue: type,
            CodingKeys.curve.rawValue: curve,
            CodingKeys.x.rawValue: x,
            CodingKeys.y.rawValue: y,
            CodingKeys.use.rawValue: use,
            CodingKeys.algorithm.rawValue: algorithm
        ]
    }

}
#endif
