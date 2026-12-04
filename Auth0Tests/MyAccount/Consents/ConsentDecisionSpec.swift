import Foundation
import Quick
import Nimble

@testable import Auth0

class ConsentDecisionSpec: QuickSpec {

    override class func spec() {

        let decoder = JSONDecoder()

        func decode(_ json: String) throws -> ConsentDecision {
            return try decoder.decode(ConsentDecision.self, from: Data(json.utf8))
        }

        describe("ConsentDecision") {

            it("should decode every field") {
                let decision = try decode("{\"consent_id\":\"cns_a39aZZt4Vh7KRMbxZt8wVE\",\"status\":\"approved\"}")
                expect(decision.consentId) == "cns_a39aZZt4Vh7KRMbxZt8wVE"
                expect(decision.status) == .approved
            }

            it("should decode a denied status") {
                expect(try decode("{\"consent_id\":\"cns_1\",\"status\":\"denied\"}").status) == .denied
            }

            it("should decode an unknown status") {
                expect(try decode("{\"consent_id\":\"cns_1\",\"status\":\"pending\"}").status) == .unknown("pending")
            }

            it("should throw when consent_id is missing") {
                expect { try decode("{\"status\":\"approved\"}") }.to(throwError())
            }

            it("should throw when status is missing") {
                expect { try decode("{\"consent_id\":\"cns_1\"}") }.to(throwError())
            }

        }

        describe("ConsentDecisionStatus") {

            it("should expose raw values") {
                expect(ConsentDecisionStatus.approved.rawValue) == "approved"
                expect(ConsentDecisionStatus.denied.rawValue) == "denied"
                expect(ConsentDecisionStatus.unknown("pending").rawValue) == "pending"
            }

            it("should round trip through rawValue") {
                for status in [ConsentDecisionStatus.approved, .denied, .unknown("pending")] {
                    expect(ConsentDecisionStatus(rawValue: status.rawValue)) == status
                }
            }

            it("should map unrecognized raw values to unknown") {
                if case .unknown(let value) = ConsentDecisionStatus(rawValue: "pending") {
                    expect(value) == "pending"
                } else {
                    fail("Expected .unknown")
                }
            }

            it("should compare by raw value and hash consistently") {
                expect(ConsentDecisionStatus.unknown("approved")) == .approved
                expect(ConsentDecisionStatus.approved) != .denied
                expect(ConsentDecisionStatus.unknown("approved").hashValue) == ConsentDecisionStatus.approved.hashValue
            }

        }

    }

}
