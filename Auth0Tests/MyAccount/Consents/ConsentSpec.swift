import Foundation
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

        let decoder = JSONDecoder()

        func decode(_ json: String) throws -> Consent {
            return try decoder.decode(Consent.self, from: Data(json.utf8))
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
                expect(details?.first?["type"]) == .string("money_transfer")
                guard case .object(let amount)? = details?.first?["instructedAmount"],
                      case .string(let value)? = amount["amount"] else {
                    fail("Expected instructedAmount.amount to be a string")
                    return
                }
                expect(value) == "123.50"
            }

            it("should decode dates without fractional seconds and keep the raw string") {
                let consent = try decode(consentJSON(createdAt: "2026-04-14T12:00:00Z", expiresAt: "2026-04-14T13:00:00Z"))
                expect(consent.createdAt) == Date(timeIntervalSince1970: 1776168000)
                expect(consent.expiresAt) == Date(timeIntervalSince1970: 1776171600)
                expect(consent.rawCreatedAt) == "2026-04-14T12:00:00Z"
            }

            it("should throw on an invalid created_at") {
                expect { try decode(consentJSON(createdAt: "yesterday")) }.to(throwError())
            }

            it("should throw on an invalid expires_at") {
                expect { try decode(consentJSON(expiresAt: "tomorrow")) }.to(throwError())
            }

            it("should throw when id is missing") {
                let json = "{\"requested_details\":{},\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2026-04-14T13:00:00Z\"}"
                expect { try decode(json) }.to(throwError())
            }

            it("should throw when requested_details is missing") {
                let json = "{\"id\":\"cns_1\",\"created_at\":\"2026-04-14T12:00:00Z\",\"expires_at\":\"2026-04-14T13:00:00Z\"}"
                expect { try decode(json) }.to(throwError())
            }

            it("should decode when authorization_details is a string reference") {
                let consent = try decode(consentJSON(details: "{\"binding_message\":\"hi\",\"authorization_details\":\"ref_123\"}"))
                expect(consent.requestedDetails.authorizationDetails).to(beNil())
                expect(consent.requestedDetails.bindingMessage) == "hi"
            }

        }

        describe("ConsentRequestedDetails") {

            func details(_ json: String) throws -> ConsentRequestedDetails {
                return try decoder.decode(ConsentRequestedDetails.self, from: Data(json.utf8))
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
