#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

struct ConsentSigningErrorTests {

    private static let allErrors: [ConsentSigningError] = [
        .hardwareUnavailable, .biometricUnavailable, .passcodeNotSet, .keyNotFound, .keyAlreadyExists,
        .keyNotRegistered, .keyInvalidated, .signingCancelled, .lockedOut, .consentExpired, .nothingToSign,
        .keyAlreadyRegistered, .keyBelongsToAnotherUser, .invalidAccessToken, .signatureForAnotherConsent,
        .registrationInProgress,
        .keychainOperationFailed, .cryptoOperationFailed, .unknown
    ]

    @Test(arguments: allErrors)
    func everyCodeHasAMessage(error: ConsentSigningError) {
        #expect(!error.message.isEmpty)
        #expect(error.debugDescription == error.localizedDescription)
        #expect(error.errorDescription == error.debugDescription)
    }

    @Test func customMessageReplacesTheDefault() {
        let error = ConsentSigningError(code: .keychainOperationFailed("OSStatus: -1."))
        #expect(error.debugDescription == "OSStatus: -1.")
    }

    @Test func causeIsAppended() {
        struct Cause: Error, CustomStringConvertible { var description: String { "boom" } }
        let error = ConsentSigningError(code: .cryptoOperationFailed("Unable to sign."), cause: Cause())
        #expect(error.debugDescription == "Unable to sign. CAUSE: boom.")
        #expect(error.cause is Cause)
    }

    @Test func noCauseByDefault() {
        #expect(ConsentSigningError.keyNotFound.cause == nil)
    }

    @Test func patternMatchesRegardlessOfMessageAndCause() {
        let error = ConsentSigningError(code: .keychainOperationFailed("detail"), cause: ConsentSigningError.unknown)
        #expect(ConsentSigningError.keychainOperationFailed ~= error)
        #expect(ConsentSigningError.keychainOperationFailed ~= (error as Error))
        #expect(!(ConsentSigningError.keyNotFound ~= error))
        #expect(!(ConsentSigningError.keyNotFound ~= (NSError(domain: "x", code: 1) as Error)))
    }

    @Test func patternMatchesInSwitch() {
        let error: Error = ConsentSigningError.lockedOut
        switch error {
        case ConsentSigningError.lockedOut: break
        default: Issue.record("Expected lockedOut to match")
        }
    }

    @Test func equalityIgnoresTheCause() {
        #expect(ConsentSigningError(code: .invalidAccessToken, cause: URLError(.badURL)) == .invalidAccessToken)
        #expect(ConsentSigningError(code: .keyNotFound, cause: URLError(.badURL)) != .keyAlreadyExists)
    }

    @Test func equalityComparesCodeAndMessage() {
        #expect(ConsentSigningError.keyNotFound == .keyNotFound)
        #expect(ConsentSigningError.keyNotFound != .keyAlreadyExists)
        #expect(ConsentSigningError(code: .unknown("a")) != ConsentSigningError(code: .unknown("b")))
    }

}
#endif
