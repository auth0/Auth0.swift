import Foundation
import Quick
import Nimble

@testable import Auth0

class ConsentSignatureSpec: QuickSpec {

    override class func spec() {

        describe("ConsentSignature") {

            it("should store the values") {
                let signature = ConsentSignature(jws: "a.b.c", kid: "csk_1")
                expect(signature.jws) == "a.b.c"
                expect(signature.kid) == "csk_1"
            }

            it("should be equal when values are equal") {
                expect(ConsentSignature(jws: "a.b.c", kid: "csk_1")) == ConsentSignature(jws: "a.b.c", kid: "csk_1")
                expect(ConsentSignature(jws: "a.b.c", kid: "csk_1")) != ConsentSignature(jws: "a.b.d", kid: "csk_1")
                expect(ConsentSignature(jws: "a.b.c", kid: "csk_1")) != ConsentSignature(jws: "a.b.c", kid: "csk_2")
            }

        }

    }

}
