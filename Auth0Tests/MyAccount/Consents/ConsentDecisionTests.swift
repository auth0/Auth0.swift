import Testing
import Foundation
@testable import Auth0

struct ConsentDecisionTests {

    private let decoder = JSONDecoder()

    private func decode(_ json: String) throws -> ConsentDecision {
        return try decoder.decode(ConsentDecision.self, from: Data(json.utf8))
    }

    // MARK: - ConsentDecision

    @Test func decodesEveryField() throws {
        let decision = try decode("{\"consent_id\":\"cns_a39aZZt4Vh7KRMbxZt8wVE\",\"status\":\"approved\"}")
        #expect(decision.consentId == "cns_a39aZZt4Vh7KRMbxZt8wVE")
        #expect(decision.status == .approved)
    }

    @Test func decodesADeniedStatus() throws {
        #expect(try decode("{\"consent_id\":\"cns_1\",\"status\":\"denied\"}").status == .denied)
    }

    @Test func decodesAnUnknownStatus() throws {
        #expect(try decode("{\"consent_id\":\"cns_1\",\"status\":\"pending\"}").status == .unknown("pending"))
    }

    @Test func throwsWhenConsentIdIsMissing() {
        #expect(throws: (any Error).self) {
            try decode("{\"status\":\"approved\"}")
        }
    }

    @Test func throwsWhenStatusIsMissing() {
        #expect(throws: (any Error).self) {
            try decode("{\"consent_id\":\"cns_1\"}")
        }
    }

    // MARK: - ConsentDecisionStatus

    @Suite("ConsentDecisionStatus")
    struct StatusTests {

        @Test func exposesRawValues() {
            #expect(ConsentDecisionStatus.approved.rawValue == "approved")
            #expect(ConsentDecisionStatus.denied.rawValue == "denied")
            #expect(ConsentDecisionStatus.unknown("pending").rawValue == "pending")
        }

        @Test func roundTripsThroughRawValue() {
            for status in [ConsentDecisionStatus.approved, .denied, .unknown("pending")] {
                #expect(ConsentDecisionStatus(rawValue: status.rawValue) == status)
            }
        }

        @Test func mapsUnrecognizedRawValuesToUnknown() throws {
            guard case .unknown(let value) = ConsentDecisionStatus(rawValue: "pending") else {
                Issue.record("Expected .unknown")
                return
            }
            #expect(value == "pending")
        }

        @Test func comparesByRawValueAndHashesConsistently() {
            #expect(ConsentDecisionStatus.unknown("approved") == .approved)
            #expect(ConsentDecisionStatus.approved != .denied)
            #expect(ConsentDecisionStatus.unknown("approved").hashValue == ConsentDecisionStatus.approved.hashValue)
        }

    }

}
