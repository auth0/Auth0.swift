import Foundation
import Quick
import Nimble

@testable import Auth0

class DPoPErrorSpec: QuickSpec {

    override class func spec() {

        describe("init") {

            it("should initialize with code") {
                let error = DPoPError(code: .other)

                expect(error.code) == DPoPError.Code.other
                expect(error.cause).to(beNil())
            }

            it("should initialize with code and cause") {
                let cause = MockError()
                let description = "An unexpected error occurred. CAUSE: \(cause.localizedDescription)."
                let error = DPoPError(code: .other, cause: cause)

                expect(error.localizedDescription) == description
                expect(error.cause).toNot(beNil())
            }

        }

        describe("operators") {

            it("should be equal by code") {
                let error = DPoPError(code: .other)
                expect(error) == DPoPError.other
            }

            it("should not be equal to an error with a different code") {
                let error = DPoPError(code: .other)
                expect(error) != DPoPError.unknown
            }

            it("should not be equal to an error with a different description") {
                let error = DPoPError(code: .unknown("foo"))
                expect(error) != DPoPError(code: .unknown("bar"))
            }

            it("should pattern match by code") {
                let error = DPoPError(code: .other)
                expect(error ~= DPoPError.other) == true
            }

            it("should not pattern match by code with a different error") {
                let error = DPoPError(code: .other)
                expect(error ~= DPoPError.unknown) == false
            }

            it("should pattern match by code with a generic error") {
                let error = DPoPError(code: .other)
                expect(error ~= (DPoPError.other) as Error) == true
            }

            it("should not pattern match by code with a different generic error") {
                let error = DPoPError(code: .other)
                expect(error ~= (DPoPError.unknown) as Error) == false
            }

        }

        describe("debug description") {

            it("should match the localized message") {
                let error = DPoPError(code: .other)
                expect(error.debugDescription) == DPoPError.other.debugDescription
            }

            it("should match the error description") {
                let error = DPoPError(code: .other)
                expect(error.debugDescription) == DPoPError.other.errorDescription
            }

        }

        describe("error message") {

            it("should return message for secure enclave operation failed") {
                let message = "foo"
                let error = DPoPError(code: .secureEnclaveOperationFailed(message))

                expect(error.localizedDescription) == message
            }

            it("should return message for keychain operation failed") {
                let message = "foo"
                let error = DPoPError(code: .keychainOperationFailed(message))

                expect(error.localizedDescription) == message
            }

            it("should return message for cryptokit operation failed") {
                let message = "foo"
                let error = DPoPError(code: .cryptoKitOperationFailed(message))

                expect(error.localizedDescription) == message
            }

            it("should return message for seckey operation failed") {
                let message = "foo"
                let error = DPoPError(code: .secKeyOperationFailed(message))

                expect(error.localizedDescription) == message
            }

            it("should return message for other") {
                let message = "An unexpected error occurred."
                let error = DPoPError(code: .other)

                expect(error.localizedDescription) == message
            }

            it("should return message for unknown") {
                let message = "foo"
                let error = DPoPError(code: .unknown(message))

                expect(error.localizedDescription) == message
            }

            it("should append the cause error message") {
                let description = "foo."
                let cause = MockError(message: "foo bar.")
                let message = "\(description) CAUSE: \(cause.localizedDescription)"
                let error = DPoPError(code: .unknown(description), cause: cause)

                expect(error.localizedDescription) == message
            }

            it("should append the cause error message adding periods") {
                let description = "foo"
                let cause = MockError(message: "foo bar")
                let message = "\(description). CAUSE: \(cause.localizedDescription)."
                let error = DPoPError(code: .unknown(description), cause: cause)

                expect(error.localizedDescription) == message
            }

        }

        describe("key invalidation") {

            func signingError(domain: String = "CryptoTokenKit", code: Int) -> DPoPError {
                return DPoPError(code: .cryptoKitOperationFailed("foo"), cause: NSError(domain: domain, code: code))
            }

            it("should be invalidated when the Secure Enclave reports corrupted data") {
                expect(signingError(code: -3).isKeyInvalidated) == true
            }

            it("should be invalidated when the Secure Enclave reports an invalidated device key") {
                expect(signingError(code: -10).isKeyInvalidated) == true
            }

            it("should not be invalidated for another CryptoTokenKit error code") {
                expect(signingError(code: -2).isKeyInvalidated) == false
            }

            it("should not be invalidated for the same error code in another domain") {
                expect(signingError(domain: "com.example", code: -3).isKeyInvalidated) == false
            }

            it("should not be invalidated without a cause") {
                let error = DPoPError(code: .cryptoKitOperationFailed("foo"))

                expect(error.isKeyInvalidated) == false
            }

            it("should not be invalidated when the failure is not a signing failure") {
                let cause = NSError(domain: "CryptoTokenKit", code: -3)
                let error = DPoPError(code: .secureEnclaveOperationFailed("foo"), cause: cause)

                expect(error.isKeyInvalidated) == false
            }

        }

    }

}
