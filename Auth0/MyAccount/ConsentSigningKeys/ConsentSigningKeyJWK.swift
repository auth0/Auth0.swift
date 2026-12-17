#if WEB_AUTH_PLATFORM
import Foundation
import CryptoKit

// The public key of a consent signing key, as the JSON Web Key sent when registering it. It has no `kid`: Auth0
// assigns it.
struct ConsentSigningKeyJWK {

    let publicKey: P256.Signing.PublicKey

    init(from publicKey: P256.Signing.PublicKey) {
        self.publicKey = publicKey
    }

    var jsonObject: [String: Any] {
        var jwk = ECPublicKey(from: publicKey).jwk()
        jwk["use"] = "sig"
        jwk["alg"] = "ES256"
        return jwk
    }

}
#endif
