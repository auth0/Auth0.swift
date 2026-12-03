import Testing
import Foundation
@testable import Auth0

private let totpSecret = "SHARED-TOTP-SECRET"
private let totpUri = "otpauth://totp/Auth0:alice@example.com?secret=\(totpSecret)&issuer=Auth0"

/// Every way a next action reaches text without a debugger: `String(describing:)`, interpolation, `print`,
/// `String(reflecting:)` and `debugPrint`.
private func renderings(of value: Any) -> [String] {
    var printed = ""
    print(value, to: &printed)
    var debugPrinted = ""
    debugPrint(value, to: &debugPrinted)
    return [String(describing: value), "\(value)", printed, String(reflecting: value), debugPrinted]
}

private func base64URL(_ text: String) -> String {
    Data(text.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

@Suite struct EmbeddedAuthNextActionDescriptionTests {

    @Test func confirmTotpHidesTheUriAndTheSecret() {
        for text in renderings(of: NextAction.confirmTotp(uri: totpUri, secret: totpSecret)) {
            #expect(!text.contains(totpSecret))
            #expect(!text.contains("otpauth"))
            #expect(text.contains("confirmTotp"))
            #expect(text.contains("<REDACTED>"))
        }
    }

    @Test func confirmTotpWithoutASecretPrintsNilForIt() {
        let text = String(describing: NextAction.confirmTotp(uri: "otpauth://totp/Auth0:alice?issuer=Auth0", secret: nil))
        #expect(text == "confirmTotp(uri: <REDACTED>, secret: nil)")
    }

    @Test func verifyOobHidesTheEnrollmentUriAndKeepsTheInterval() {
        for text in renderings(of: NextAction.verifyOob(pollInMs: 2000, uri: "otpauth://guardian?enrollment_tx_id=PUSH-ENROLLMENT-SECRET")) {
            #expect(!text.contains("PUSH-ENROLLMENT-SECRET"))
            #expect(!text.contains("otpauth"))
            #expect(text.contains("2000"))
            #expect(text.contains("<REDACTED>"))
        }
    }

    @Test func verifyOobOfAPushChallengePrintsNoUri() {
        #expect(String(describing: NextAction.verifyOob(pollInMs: 2000, uri: nil)) == "verifyOob(pollInMs: 2000, uri: nil)")
    }

    @Test func confirmRecoveryCodeHidesTheNewCode() {
        for text in renderings(of: NextAction.confirmRecoveryCode(newCode: "NEW-RECOVERY-CODE")) {
            #expect(!text.contains("NEW-RECOVERY-CODE"))
            #expect(text.contains("confirmRecoveryCode"))
            #expect(text.contains("<REDACTED>"))
        }
    }

    @Test func confirmSignupHidesThePasskeyOffer() throws {
        let json: [String: Any] = [
            "challenge": base64URL("CHALLENGE-SECRET"),
            "rp": ["id": "login.example.com", "name": "Example"],
            "user": ["id": base64URL("USER-HANDLE"), "name": "alice@example.com", "displayName": "Alice"],
            "pubKeyCredParams": [["type": "public-key", "alg": -7]],
            "authenticatorSelection": ["residentKey": "required", "userVerification": "preferred"],
            "timeout": 900000
        ]
        let offer = try #require(SignupPasskeyOffer(json: json))
        for text in renderings(of: NextAction.confirmSignup(password: nil, passkey: offer)) {
            #expect(!text.contains(base64URL("CHALLENGE-SECRET")))
            #expect(!text.contains("alice@example.com"))
            #expect(text.contains("confirmSignup"))
            #expect(text.contains("<REDACTED>"))
        }
    }

    @Test func confirmSignupWithoutAPasskeyOfferPrintsNilForIt() {
        let password = SignupPassword(isRequired: true, complexity: SignupPasswordComplexity(minLength: 8, characterTypes: [.number]))
        let text = String(describing: NextAction.confirmSignup(password: password, passkey: nil))
        #expect(text.hasPrefix("confirmSignup(password: "))
        #expect(text.hasSuffix(", passkey: nil)"))
        #expect(text.contains("minLength: 8"))
    }

    #if PASSKEYS_PLATFORM
    @Test func verifyPasskeyHidesTheRequestJson() throws {
        let json: [String: Any] = [
            "rpId": "login.example.com",
            "challenge": base64URL("CHALLENGE-SECRET"),
            "timeout": 60000,
            "userVerification": "preferred"
        ]
        let options = try #require(PasskeyRequestOptions(json: json))
        let requestJson = try #require(PasskeyRequestOptions.requestJson(from: json))
        #expect(requestJson.contains(base64URL("CHALLENGE-SECRET")))
        for text in renderings(of: NextAction.verifyPasskey(options: options, requestJson: requestJson)) {
            #expect(!text.contains(base64URL("CHALLENGE-SECRET")))
            #expect(text.contains("verifyPasskey"))
            #expect(text.contains("login.example.com"))
            #expect(text.contains("<REDACTED>"))
        }
    }
    #endif

    @Test func actionsWithoutSecretsPrintTheirValues() {
        #expect(String(describing: NextAction.identifyEmail) == "identifyEmail")
        #expect(String(describing: NextAction.enrollTotp) == "enrollTotp")
        #expect(String(describing: NextAction.enrollRecoveryCode) == "enrollRecoveryCode")
        #expect(String(describing: NextAction.challengeEmail(index: 1, identifier: "al**@example.com")).contains("al**@example.com"))
        #expect(String(describing: NextAction.challengeEmail(index: 1, identifier: "al**@example.com")).contains("index: 1"))
        #expect(String(describing: NextAction.challengePhone(index: 0, identifier: "+1*****123", deliveryMethods: [.text, .voice])).contains("+1*****123"))
        #expect(String(describing: NextAction.challengePush(index: 2, name: "Diego iPhone")).contains("Diego iPhone"))
        #expect(String(describing: NextAction.verifyOTP(channel: .sms, identifier: "+1*****123")).contains("sms"))
        #expect(String(describing: NextAction.enrollPhone(deliveryMethods: [.voice])).contains("voice"))
        #expect(String(describing: NextAction.enrollPush(appleAppLink: "https://apps.apple.com/app/guardian", googleAppLink: nil))
            .contains("https://apps.apple.com/app/guardian"))
        #expect(String(describing: NextAction.unknown(rawAction: "action:future:v1")).contains("action:future:v1"))
    }

    @Test func debugOutputKeepsTheTypePrefixSwiftPrintsForAnEnum() {
        let prefix = String(reflecting: NextAction.self)
        #expect(String(reflecting: NextAction.identifyEmail) == "\(prefix).identifyEmail")
        #expect(String(reflecting: NextAction.challengeEmail(index: 1, identifier: "al**@example.com"))
            == "\(prefix).challengeEmail(index: 1, identifier: \"al**@example.com\")")
        #expect(String(reflecting: [NextAction.identifyEmail, .enrollTotp]) == "[\(prefix).identifyEmail, \(prefix).enrollTotp]")
        #expect(NextAction.enrollTotp.debugDescription == "\(prefix).enrollTotp")
        // Without the debug prefix, as for a case without a custom description.
        #expect(String(describing: NextAction.enrollTotp) == "enrollTotp")
    }

    @Test func anErrorReasonPrintsItsNextActionsWithoutSecrets() {
        let reason = EmbeddedAuthErrorReason.insufficientAuthorization(reason: .none, nextActions: [
            .confirmTotp(uri: totpUri, secret: totpSecret),
            .confirmRecoveryCode(newCode: "NEW-RECOVERY-CODE"),
            .verifyOob(pollInMs: 2000, uri: "otpauth://guardian?enrollment_tx_id=PUSH-ENROLLMENT-SECRET")
        ])
        for text in renderings(of: reason) {
            #expect(!text.contains(totpSecret))
            #expect(!text.contains("NEW-RECOVERY-CODE"))
            #expect(!text.contains("PUSH-ENROLLMENT-SECRET"))
            #expect(text.contains("insufficientAuthorization"))
        }
    }

    @Test func hidingTheSecretsDoesNotChangeEquality() {
        #expect(NextAction.confirmTotp(uri: "a", secret: nil) == .confirmTotp(uri: "a", secret: nil))
        #expect(NextAction.confirmTotp(uri: "a", secret: nil) != .confirmTotp(uri: "b", secret: nil))
        #expect(NextAction.confirmRecoveryCode(newCode: "one") != .confirmRecoveryCode(newCode: "two"))
    }
}
