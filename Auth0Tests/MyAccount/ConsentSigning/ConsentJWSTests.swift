#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

struct ConsentJWSTests {

    private func string(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func headerIsAlgAndKidOnly() throws {
        let header = try ConsentJWS.header(kid: "csk_1")
        #expect(string(header) == "{\"alg\":\"ES256\",\"kid\":\"csk_1\"}")
    }

    @Test func payloadHasSortedKeysAndRawCreatedAt() throws {
        let consent = try makeConsent(details: "[{\"type\":\"t\"}]", createdAt: "2026-04-14T12:00:00Z")
        let details = try #require(consent.requestedDetails.authorizationDetails)
        let payload = try ConsentJWS.payload(for: consent, authorizationDetails: details)
        #expect(string(payload) == "{\"authorization_details\":[{\"type\":\"t\"}],\"consent_id\":\"cns_1\",\"created_at\":\"2026-04-14T12:00:00Z\"}")
    }

    @Test func nestedAuthorizationDetailsAreSortedKeys() throws {
        let consent = try makeConsent(details: "[{\"b\":{\"z\":1,\"a\":2},\"a\":\"x\"}]")
        let details = try #require(consent.requestedDetails.authorizationDetails)
        let payload = string(try ConsentJWS.payload(for: consent, authorizationDetails: details))
        #expect(payload.contains("[{\"a\":\"x\",\"b\":{\"a\":2,\"z\":1}}]"))
    }

    @Test func slashesNotEscaped() throws {
        let consent = try makeConsent(details: "[{\"url\":\"https://example.com/a\"}]")
        let details = try #require(consent.requestedDetails.authorizationDetails)
        let payload = string(try ConsentJWS.payload(for: consent, authorizationDetails: details))
        #expect(payload.contains("https://example.com/a"))
        #expect(!payload.contains("\\/"))
    }

    @Test func segmentsAreBase64URLWithoutPadding() throws {
        // 0xFB 0xFF encodes to "+/8=" in standard base64.
        let input = ConsentJWS.signingInput(header: Data([0xFB, 0xFF]), payload: Data([0xFB, 0xFF, 0xFE]))
        #expect(input == "-_8.-__-")
        let jws = ConsentJWS.compact(signingInput: input, signature: Data([0xFB, 0xFF]))
        #expect(jws == "-_8.-__-.-_8")
        #expect(!jws.contains("="))
        #expect(!jws.contains("+"))
        #expect(!jws.contains("/"))
    }

    @Test func numbersAndBooleansRoundTrip() throws {
        let consent = try makeConsent(details: "[{\"n\":1,\"f\":123.50,\"t\":true,\"z\":0,\"a\":[1,\"x\",false],\"nil\":null}]")
        let details = try #require(consent.requestedDetails.authorizationDetails)
        let payload = string(try ConsentJWS.payload(for: consent, authorizationDetails: details))
        // 123.50 is signed as 123.5: JSON normalizes numbers.
        #expect(payload.contains("\"a\":[1,\"x\",false]"))
        #expect(payload.contains("\"f\":123.5"))
        #expect(payload.contains("\"n\":1"))
        #expect(payload.contains("\"nil\":null"))
        #expect(payload.contains("\"t\":true"))
        #expect(payload.contains("\"z\":0"))
    }

}
#endif
