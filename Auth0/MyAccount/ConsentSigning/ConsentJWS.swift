#if WEB_AUTH_PLATFORM
import Foundation

// Builds the compact ES256 JWS that is signed for a consent. Keys are sorted at every level so the same consent
// always produces the same bytes.
enum ConsentJWS {

    private static let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]

    static func header(kid: String) throws -> Data {
        return try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": kid], options: options)
    }

    static func payload(for consent: Consent, authorizationDetails: [[String: Any]]) throws -> Data {
        let payload: [String: Any] = [
            "authorization_details": authorizationDetails,
            "consent_id": consent.id,
            "created_at": consent.rawCreatedAt
        ]
        guard JSONSerialization.isValidJSONObject(payload) else {
            throw ConsentSigningError(code: .cryptoOperationFailed("The consent can't be serialized to JSON."))
        }
        return try JSONSerialization.data(withJSONObject: payload, options: options)
    }

    static func signingInput(header: Data, payload: Data) -> String {
        return "\(header.encodeBase64URLSafe()).\(payload.encodeBase64URLSafe())"
    }

    static func compact(signingInput: String, signature: Data) -> String {
        return "\(signingInput).\(signature.encodeBase64URLSafe())"
    }

}
#endif
