import Testing
import Foundation
@testable import Auth0

struct ConsentSignatureTests {

    @Test func storesTheValues() {
        let signature = ConsentSignature(jws: "a.b.c", kid: "csk_1")
        #expect(signature.jws == "a.b.c")
        #expect(signature.kid == "csk_1")
    }

    @Test func isEqualWhenValuesAreEqual() {
        #expect(ConsentSignature(jws: "a.b.c", kid: "csk_1") == ConsentSignature(jws: "a.b.c", kid: "csk_1"))
        #expect(ConsentSignature(jws: "a.b.c", kid: "csk_1") != ConsentSignature(jws: "a.b.d", kid: "csk_1"))
        #expect(ConsentSignature(jws: "a.b.c", kid: "csk_1") != ConsentSignature(jws: "a.b.c", kid: "csk_2"))
    }

}
