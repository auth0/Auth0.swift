import Testing
import Foundation
@testable import Auth0

struct RegisteredConsentSigningKeyTests {

    private let decoder = JSONDecoder()
    private let json = "{\"kid\":\"csk_72jbvv7LfRKYp59gtRLtkn\",\"device_identifier\":\"Bob's iPhone 15\",\"created_at\":\"2026-04-14T12:00:00.000Z\",\"expires_at\":\"2028-01-01T12:00:00.000Z\"}"

    private func decode(_ json: String) throws -> RegisteredConsentSigningKey {
        return try decoder.decode(RegisteredConsentSigningKey.self, from: Data(json.utf8))
    }

    @Test func decodesEveryField() throws {
        let key = try decode(json)
        #expect(key.kid == "csk_72jbvv7LfRKYp59gtRLtkn")
        #expect(key.id == "csk_72jbvv7LfRKYp59gtRLtkn")
        #expect(key.deviceIdentifier == "Bob's iPhone 15")
        #expect(key.createdAt == Date(timeIntervalSince1970: 1776168000))
        #expect(key.expiresAt == Date(timeIntervalSince1970: 1830340800))
    }

    @Test func ignoresTheJwkOfARegistrationResponse() throws {
        let withJwk = "{\"kid\":\"csk_1\",\"jwk\":{\"kty\":\"EC\",\"crv\":\"P-256\",\"x\":\"a\",\"y\":\"b\"},\"created_at\":\"2026-04-14T12:00:00.000Z\",\"expires_at\":\"2028-01-01T12:00:00.000Z\"}"
        let key = try decode(withJwk)
        #expect(key.kid == "csk_1")
        #expect(key.deviceIdentifier == nil)
    }

    @Test func decodesDatesWithoutFractionalSeconds() throws {
        let key = try decode("{\"kid\":\"csk_1\",\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2028-01-01T12:00:00Z\"}")
        #expect(key.createdAt == Date(timeIntervalSince1970: 1776168000))
        #expect(key.expiresAt == Date(timeIntervalSince1970: 1830340800))
    }

    @Test func throwsOnAnInvalidDate() {
        #expect(throws: (any Error).self) {
            try decode("{\"kid\":\"csk_1\",\"created_at\":\"nope\",\"expires_at\":\"2028-01-01T12:00:00Z\"}")
        }
    }

    @Test func throwsWhenKidIsMissing() {
        #expect(throws: (any Error).self) {
            try decode("{\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2028-01-01T12:00:00Z\"}")
        }
    }

}
