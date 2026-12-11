#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

struct ConsentSigningKeyBindingTests {

    @Test func ownerHasLowercasedHostAndSub() throws {
        let token = generateJWT(sub: "auth0|abc").string
        let owner = try KeyOwner(token: token, url: #require(URL(string: "https://Tenant.Auth0.com/me/v1")))
        #expect(owner == KeyOwner(domain: "tenant.auth0.com", sub: "auth0|abc"))
    }

    @Test func ownerThrowsInvalidAccessTokenForOpaqueToken() throws {
        let url = try #require(URL(string: "https://tenant.auth0.com/me/v1"))
        #expect(throws: ConsentSigningError.invalidAccessToken) { try KeyOwner(token: "opaque", url: url) }
    }

    @Test func ownerThrowsInvalidAccessTokenWithoutSub() throws {
        let url = try #require(URL(string: "https://tenant.auth0.com/me/v1"))
        let token = generateJWT(sub: nil).string
        #expect(throws: ConsentSigningError.invalidAccessToken) { try KeyOwner(token: token, url: url) }
    }

    @Test func ownerOwnsOnlyMatchingMetadata() {
        let metadata = ConsentKeyMetadataStore.Metadata(kid: "k", domain: "a.com", sub: "s", thumbprint: "t", expiresAt: nil)
        #expect(KeyOwner(domain: "a.com", sub: "s").owns(metadata))
        #expect(!KeyOwner(domain: "b.com", sub: "s").owns(metadata))
        #expect(!KeyOwner(domain: "a.com", sub: "other").owns(metadata))
    }

    @Test func jwkHasExpectedMembersAndNoKid() throws {
        let key = try TestEnvironment().generateKey()
        let jwk = ConsentSigningKeyJWK(from: key.publicKey)
        let raw = key.publicKey.rawRepresentation
        #expect(jwk.jsonObject.count == 6)
        #expect(jwk.jsonObject["kty"] as? String == "EC")
        #expect(jwk.jsonObject["crv"] as? String == "P-256")
        #expect(jwk.jsonObject["use"] as? String == "sig")
        #expect(jwk.jsonObject["alg"] as? String == "ES256")
        #expect(jwk.jsonObject["kid"] == nil)
        #expect(jwk.x == raw.prefix(32).encodeBase64URLSafe())
        #expect(jwk.y == raw.suffix(32).encodeBase64URLSafe())

        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(jwk)) as? [String: String]
        #expect(encoded == jwk.jsonObject as? [String: String])
    }

}
#endif
