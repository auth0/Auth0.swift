import Foundation
import XCTest
import Quick
import Nimble

@testable import Auth0

private let ConsentJSON = """
{"id":"cns_a39aZZt4Vh7KRMbxZt8wVE","client_id":"UBctaI9SVh5FZ3PIuN8rzCeyD0gp82R1","requested_details":{"binding_message":"confirm payment","audience":"https://tenant.auth0.com/userinfo","scope":["openid","profile"],"authorization_details":[{"type":"money_transfer","instructedAmount":{"amount":"123.50","currency":"EUR"}}]},"created_at":"2026-04-14T12:00:00.000Z","expires_at":"2026-04-14T13:00:00.000Z"}
"""

private func consentJSON(details: String = "{}",
                         createdAt: String = "2026-04-14T12:00:00.000Z",
                         expiresAt: String = "2026-04-14T13:00:00.000Z") -> String {
    return "{\"id\":\"cns_1\",\"requested_details\":\(details),\"created_at\":\"\(createdAt)\",\"expires_at\":\"\(expiresAt)\"}"
}

class ConsentSpec: QuickSpec {

    override class func spec() {

        func jsonObject(_ json: String) -> [String: Any] {
            return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        }

        func decode(_ json: String) throws -> Consent {
            return try XCTUnwrap(Consent(json: jsonObject(json)))
        }

        describe("Consent") {

            it("should decode every field") {
                let consent = try decode(ConsentJSON)
                expect(consent.id) == "cns_a39aZZt4Vh7KRMbxZt8wVE"
                expect(consent.createdAt) == Date(timeIntervalSince1970: 1776168000)
                expect(consent.expiresAt) == Date(timeIntervalSince1970: 1776171600)
                expect(consent.rawCreatedAt) == "2026-04-14T12:00:00.000Z"
                expect(consent.requestedDetails.bindingMessage) == "confirm payment"
                expect(consent.requestedDetails.audience) == "https://tenant.auth0.com/userinfo"
                expect(consent.requestedDetails.scope) == ["openid", "profile"]
                expect(consent.requestedDetails.authorizationDetails?.count) == 1
            }

            it("should be identifiable by id") {
                expect(try decode(ConsentJSON).id) == "cns_a39aZZt4Vh7KRMbxZt8wVE"
            }

            it("should expose nested authorization details") {
                let details = try decode(ConsentJSON).requestedDetails.authorizationDetails
                expect(details?.first?["type"] as? String) == "money_transfer"
                let amount = details?.first?["instructedAmount"] as? [String: Any]
                expect(amount?["amount"] as? String) == "123.50"
                expect(amount?["currency"] as? String) == "EUR"
            }

            it("should decode numbers, bools, arrays and null as native types") {
                let json = "{\"authorization_details\":[{\"n\":1,\"f\":1.5,\"t\":true,\"z\":0,\"a\":[1,\"x\",false],\"nil\":null}]}"
                let item = try decode(consentJSON(details: json)).requestedDetails.authorizationDetails?.first
                expect(item?["n"] as? Int) == 1
                expect(item?["f"] as? Double) == 1.5
                expect(item?["z"] as? Int) == 0
                expect(item?["t"] as? Bool) == true
                let array = item?["a"] as? [Any]
                expect(array?.count) == 3
                expect(array?[0] as? Int) == 1
                expect(array?[1] as? String) == "x"
                expect(array?[2] as? Bool) == false
                expect(item?.keys.contains("nil")) == true
                expect(item?["nil"] is NSNull) == true
            }

            it("should decode dates without fractional seconds and keep the raw string") {
                let consent = try decode(consentJSON(createdAt: "2026-04-14T12:00:00Z", expiresAt: "2026-04-14T13:00:00Z"))
                expect(consent.createdAt) == Date(timeIntervalSince1970: 1776168000)
                expect(consent.expiresAt) == Date(timeIntervalSince1970: 1776171600)
                expect(consent.rawCreatedAt) == "2026-04-14T12:00:00Z"
            }

            it("should return nil on an invalid created_at") {
                expect(Consent(json: jsonObject(consentJSON(createdAt: "yesterday")))).to(beNil())
            }

            it("should return nil on an invalid expires_at") {
                expect(Consent(json: jsonObject(consentJSON(expiresAt: "tomorrow")))).to(beNil())
            }

            it("should return nil when id is missing") {
                let json = "{\"requested_details\":{},\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2026-04-14T13:00:00Z\"}"
                expect(Consent(json: jsonObject(json))).to(beNil())
            }

            it("should return nil when requested_details is missing") {
                let json = "{\"id\":\"cns_1\",\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2026-04-14T13:00:00Z\"}"
                expect(Consent(json: jsonObject(json))).to(beNil())
            }

            it("should decode when authorization_details is a string reference") {
                let consent = try decode(consentJSON(details: "{\"binding_message\":\"hi\",\"authorization_details\":\"ref_123\"}"))
                expect(consent.requestedDetails.authorizationDetails).to(beNil())
                expect(consent.requestedDetails.bindingMessage) == "hi"
            }

        }

        describe("ConsentRequestedDetails") {

            func details(_ json: String) throws -> ConsentRequestedDetails {
                return try XCTUnwrap(ConsentRequestedDetails(json: jsonObject(json)))
            }

            it("should decode an empty object as all nil") {
                let value = try details("{}")
                expect(value.bindingMessage).to(beNil())
                expect(value.audience).to(beNil())
                expect(value.scope).to(beNil())
                expect(value.authorizationDetails).to(beNil())
            }

            it("should decode a subset of fields") {
                let value = try details("{\"scope\":[\"openid\"]}")
                expect(value.scope) == ["openid"]
                expect(value.bindingMessage).to(beNil())
                expect(value.audience).to(beNil())
                expect(value.authorizationDetails).to(beNil())
            }

            it("should decode authorization_details as nil when not an array of objects") {
                expect(try details("{\"authorization_details\":[1,2]}").authorizationDetails).to(beNil())
                expect(try details("{\"authorization_details\":\"ref_123\"}").authorizationDetails).to(beNil())
            }

        }

    }

}
