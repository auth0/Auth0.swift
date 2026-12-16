import Testing
import Foundation
@testable import Auth0

private let ConsentJSON = """
{"id":"cns_a39aZZt4Vh7KRMbxZt8wVE","client_id":"UBctaI9SVh5FZ3PIuN8rzCeyD0gp82R1","requested_details":{"binding_message":"confirm payment","audience":"https://tenant.auth0.com/userinfo","scope":["openid","profile"],"authorization_details":[{"type":"money_transfer","instructedAmount":{"amount":"123.50","currency":"EUR"}}]},"created_at":"2026-04-14T12:00:00.000Z","expires_at":"2026-04-14T13:00:00.000Z"}
"""

private func consentJSON(details: String = "{}",
                         createdAt: String = "2026-04-14T12:00:00.000Z",
                         expiresAt: String = "2026-04-14T13:00:00.000Z") -> String {
    return "{\"id\":\"cns_1\",\"requested_details\":\(details),\"created_at\":\"\(createdAt)\",\"expires_at\":\"\(expiresAt)\"}"
}

private func jsonObject(_ json: String) -> [String: Any] {
    return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
}

struct ConsentTests {

    private func decode(_ json: String) throws -> Consent {
        return try #require(Consent(json: jsonObject(json)))
    }

    @Test func decodesEveryField() throws {
        let consent = try decode(ConsentJSON)
        #expect(consent.id == "cns_a39aZZt4Vh7KRMbxZt8wVE")
        #expect(consent.createdAt == Date(timeIntervalSince1970: 1776168000))
        #expect(consent.expiresAt == Date(timeIntervalSince1970: 1776171600))
        #expect(consent.rawCreatedAt == "2026-04-14T12:00:00.000Z")
        #expect(consent.requestedDetails.bindingMessage == "confirm payment")
        #expect(consent.requestedDetails.audience == "https://tenant.auth0.com/userinfo")
        #expect(consent.requestedDetails.scope == ["openid", "profile"])
        #expect(consent.requestedDetails.authorizationDetails?.count == 1)
    }

    @Test func isIdentifiableById() throws {
        #expect(try decode(ConsentJSON).id == "cns_a39aZZt4Vh7KRMbxZt8wVE")
    }

    @Test func exposesNestedAuthorizationDetails() throws {
        let details = try decode(ConsentJSON).requestedDetails.authorizationDetails
        #expect(details?.first?["type"] as? String == "money_transfer")
        let amount = details?.first?["instructedAmount"] as? [String: Any]
        #expect(amount?["amount"] as? String == "123.50")
        #expect(amount?["currency"] as? String == "EUR")
    }

    @Test func decodesNumbersBoolsArraysAndNullAsNativeTypes() throws {
        let json = "{\"authorization_details\":[{\"n\":1,\"f\":1.5,\"t\":true,\"z\":0,\"a\":[1,\"x\",false],\"nil\":null}]}"
        let item = try decode(consentJSON(details: json)).requestedDetails.authorizationDetails?.first
        #expect(item?["n"] as? Int == 1)
        #expect(item?["f"] as? Double == 1.5)
        #expect(item?["z"] as? Int == 0)
        #expect(item?["t"] as? Bool == true)
        let array = item?["a"] as? [Any]
        #expect(array?.count == 3)
        #expect(array?[0] as? Int == 1)
        #expect(array?[1] as? String == "x")
        #expect(array?[2] as? Bool == false)
        #expect(item?.keys.contains("nil") == true)
        #expect(item?["nil"] is NSNull)
    }

    @Test func decodesDatesWithoutFractionalSecondsAndKeepsTheRawString() throws {
        let consent = try decode(consentJSON(createdAt: "2026-04-14T12:00:00Z", expiresAt: "2026-04-14T13:00:00Z"))
        #expect(consent.createdAt == Date(timeIntervalSince1970: 1776168000))
        #expect(consent.expiresAt == Date(timeIntervalSince1970: 1776171600))
        #expect(consent.rawCreatedAt == "2026-04-14T12:00:00Z")
    }

    @Test func returnsNilOnAnInvalidCreatedAt() {
        #expect(Consent(json: jsonObject(consentJSON(createdAt: "yesterday"))) == nil)
    }

    @Test func returnsNilOnAnInvalidExpiresAt() {
        #expect(Consent(json: jsonObject(consentJSON(expiresAt: "tomorrow"))) == nil)
    }

    @Test func returnsNilWhenIdIsMissing() {
        let json = "{\"requested_details\":{},\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2026-04-14T13:00:00Z\"}"
        #expect(Consent(json: jsonObject(json)) == nil)
    }

    @Test func returnsNilWhenRequestedDetailsIsMissing() {
        let json = "{\"id\":\"cns_1\",\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2026-04-14T13:00:00Z\"}"
        #expect(Consent(json: jsonObject(json)) == nil)
    }

    @Test func decodesWhenAuthorizationDetailsIsAStringReference() throws {
        let consent = try decode(consentJSON(details: "{\"binding_message\":\"hi\",\"authorization_details\":\"ref_123\"}"))
        #expect(consent.requestedDetails.authorizationDetails == nil)
        #expect(consent.requestedDetails.bindingMessage == "hi")
    }

    // MARK: - ConsentRequestedDetails

    @Suite("ConsentRequestedDetails")
    struct RequestedDetailsTests {

        private func details(_ json: String) throws -> ConsentRequestedDetails {
            return try #require(ConsentRequestedDetails(json: jsonObject(json)))
        }

        @Test func decodesAnEmptyObjectAsAllNil() throws {
            let value = try details("{}")
            #expect(value.bindingMessage == nil)
            #expect(value.audience == nil)
            #expect(value.scope == nil)
            #expect(value.authorizationDetails == nil)
        }

        @Test func decodesASubsetOfFields() throws {
            let value = try details("{\"scope\":[\"openid\"]}")
            #expect(value.scope == ["openid"])
            #expect(value.bindingMessage == nil)
            #expect(value.audience == nil)
            #expect(value.authorizationDetails == nil)
        }

        @Test func decodesAuthorizationDetailsAsNilWhenNotAnArrayOfObjects() throws {
            #expect(try details("{\"authorization_details\":[1,2]}").authorizationDetails == nil)
            #expect(try details("{\"authorization_details\":\"ref_123\"}").authorizationDetails == nil)
        }

    }

}
