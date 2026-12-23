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
        #expect(jwk.jsonObject["x"] as? String == raw.prefix(32).encodeBase64URLSafe())
        #expect(jwk.jsonObject["y"] as? String == raw.suffix(32).encodeBase64URLSafe())
    }

    @Test func ownerKeepsTheDecodeCauseOfAnInvalidToken() throws {
        let url = try #require(URL(string: "https://tenant.auth0.com/me/v1"))
        do {
            _ = try KeyOwner(token: "opaque", url: url)
            Issue.record("Expected an error")
        } catch {
            #expect(error == .invalidAccessToken)
            #expect(error.cause != nil)
        }
    }

    @Test func ownerWithoutSubHasNoCause() throws {
        let url = try #require(URL(string: "https://tenant.auth0.com/me/v1"))
        do {
            _ = try KeyOwner(token: generateJWT(sub: nil).string, url: url)
            Issue.record("Expected an error")
        } catch {
            #expect(error == .invalidAccessToken)
            #expect(error.cause == nil)
        }
    }

    @Test func claimIsExclusivePerLabelAndIdempotentForTheHolder() throws {
        let label = "claim-\(UUID().uuidString)"
        let first = ConsentRegistrationClaim(label: label)
        let second = ConsentRegistrationClaim(label: label)
        try first.acquire()
        try first.acquire()
        #expect(throws: ConsentSigningError.registrationInProgress) { try second.acquire() }
        first.release()
        try second.acquire()
        second.release()
    }

    @Test func claimsOfOtherLabelsDontConflict() throws {
        let first = ConsentRegistrationClaim(label: "claim-a-\(UUID().uuidString)")
        let second = ConsentRegistrationClaim(label: "claim-b-\(UUID().uuidString)")
        try first.acquire()
        try second.acquire()
        first.release()
        second.release()
    }

    @Test func validatorIsIdempotentForTheSameClaimAndReleaseFreesTheLabel() throws {
        let env = TestEnvironment()
        let key = try env.generateKey(label: "validator-\(UUID().uuidString)")
        let token = generateJWT(sub: TestSub).string
        let url = try #require(URL(string: "https://\(TestDomain)/me/v1"))
        let claim = ConsentRegistrationClaim(label: key.label)
        let validator = RegisterConsentSigningKeyValidator(token: token, url: url, key: key,
                                                           environment: env.environment, claim: claim)
        let rival = RegisterConsentSigningKeyValidator(token: token, url: url, key: key, environment: env.environment,
                                                       claim: ConsentRegistrationClaim(label: key.label))

        try validator.validate()
        try validator.validate()
        #expect(throws: ConsentSigningError.registrationInProgress) { try rival.validate() }
        claim.release()
        try rival.validate()
        rival.claim.release()
    }

    @Test func validatorReleasesTheClaimWhenACheckFails() throws {
        let env = TestEnvironment()
        let key = try env.generateRegisteredKey(label: "validator-\(UUID().uuidString)")
        let token = generateJWT(sub: TestSub).string
        let url = try #require(URL(string: "https://\(TestDomain)/me/v1"))
        let validator = RegisterConsentSigningKeyValidator(token: token, url: url, key: key, environment: env.environment,
                                                           claim: ConsentRegistrationClaim(label: key.label))
        let other = ConsentRegistrationClaim(label: key.label)

        #expect(throws: ConsentSigningError.keyAlreadyRegistered) { try validator.validate() }
        try other.acquire()
        other.release()
    }

}
#endif
