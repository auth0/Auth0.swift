import Testing
import Foundation
@testable import Auth0

private let totpSecret = "SHARED-TOTP-SECRET"
private let totpUri = "otpauth://totp/Fabrikam:alice@example.com?secret=\(totpSecret)&issuer=Fabrikam"
private let totpValues = TotpUri(uri: totpUri, secret: totpSecret, issuer: "Fabrikam", accountName: "alice@example.com")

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

    @Test func confirmTotpHidesEveryValueOfTheTotpUri() {
        for text in renderings(of: NextAction.confirmTotp(totp: totpValues)) {
            #expect(!text.contains(totpSecret))
            #expect(!text.contains("otpauth"))
            #expect(!text.contains("Fabrikam"))
            #expect(!text.contains("alice@example.com"))
            #expect(text.contains("confirmTotp"))
            #expect(text.contains("<REDACTED>"))
        }
    }

    @Test func confirmTotpPrintsNilForTheValuesItDoesNotHave() {
        let totp = TotpUri(uri: "otpauth://totp/Fabrikam:alice", secret: nil, issuer: nil, accountName: nil)
        let text = String(describing: NextAction.confirmTotp(totp: totp))
        #expect(text == "confirmTotp(totp: \(String(reflecting: TotpUri.self))(uri: <REDACTED>, secret: nil, issuer: nil, accountName: nil))")
    }

    @Test func aTotpUriHidesAllItsValues() {
        for text in renderings(of: totpValues) {
            #expect(!text.contains(totpSecret))
            #expect(!text.contains("otpauth"))
            #expect(!text.contains("Fabrikam"))
            #expect(!text.contains("alice@example.com"))
            #expect(text.contains("TotpUri"))
            #expect(text.contains("<REDACTED>"))
        }
    }

    @Test func aTotpUriPrintsWhichValuesItHas() {
        let allValues = "uri: <REDACTED>, secret: <REDACTED>, issuer: <REDACTED>, accountName: <REDACTED>"
        #expect(totpValues.description == "TotpUri(\(allValues))")
        #expect(String(describing: totpValues) == "TotpUri(\(allValues))")
        // As Swift prints a struct for debugging, with the module in front of the type.
        #expect(totpValues.debugDescription == "\(String(reflecting: TotpUri.self))(\(allValues))")
        #expect(String(reflecting: totpValues) == "\(String(reflecting: TotpUri.self))(\(allValues))")
        let onlyTheUri = TotpUri(uri: totpUri, secret: nil, issuer: nil, accountName: nil)
        #expect(onlyTheUri.description == "TotpUri(uri: <REDACTED>, secret: nil, issuer: nil, accountName: nil)")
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
        let enrollPush = String(describing: NextAction.enrollPush(appleAppLink: "https://apps.apple.com/app/guardian",
                                                                  googleAppLink: nil, appName: "Auth0 Guardian"))
        #expect(enrollPush.contains("https://apps.apple.com/app/guardian"))
        #expect(enrollPush.contains("Auth0 Guardian"))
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
            .confirmTotp(totp: totpValues),
            .confirmRecoveryCode(newCode: "NEW-RECOVERY-CODE"),
            .verifyOob(pollInMs: 2000, uri: "otpauth://guardian?enrollment_tx_id=PUSH-ENROLLMENT-SECRET")
        ])
        for text in renderings(of: reason) {
            #expect(!text.contains(totpSecret))
            #expect(!text.contains("alice@example.com"))
            #expect(!text.contains("NEW-RECOVERY-CODE"))
            #expect(!text.contains("PUSH-ENROLLMENT-SECRET"))
            #expect(text.contains("insufficientAuthorization"))
            // The actions are still listed, with their secrets hidden: all three print `<REDACTED>`.
            #expect(text.contains("confirmTotp"))
            #expect(text.contains("confirmRecoveryCode"))
            #expect(text.contains("verifyOob"))
            #expect(text.components(separatedBy: "<REDACTED>").count - 1 >= 3)
        }
    }

    @Test func anErrorPrintsWithoutTheSecretsOfItsResponse() {
        let error = EmbeddedAuthError(info: [
            "error": "insufficient_authorization",
            "error_description": "invalid_code",
            "auth_session": "SESSION-SECRET",
            "next": [
                ["action": "action:confirm:totp:v1", "uri": totpUri],
                ["action": "action:confirm:recovery-code:v1", "new_code": "NEW-RECOVERY-CODE"],
                ["action": "action:verify:oob:v1", "poll_in_ms": 2000, "uri": "otpauth://guardian?enrollment_tx_id=PUSH-ENROLLMENT-SECRET"]
            ]
        ], statusCode: 403)
        // The raw response keeps the secrets, so their absence from the text of the error means something.
        #expect(String(describing: error.info).contains("PUSH-ENROLLMENT-SECRET"))

        for text in renderings(of: error) + [error.debugDescription, error.localizedDescription] {
            #expect(!text.contains("SESSION-SECRET"))
            #expect(!text.contains(totpSecret))
            #expect(!text.contains("alice@example.com"))
            #expect(!text.contains("NEW-RECOVERY-CODE"))
            #expect(!text.contains("PUSH-ENROLLMENT-SECRET"))
            #expect(text.contains("insufficient_authorization"))
        }
    }

    @Test func hidingTheSecretsDoesNotChangeEquality() {
        let base = TotpUri(uri: "a", secret: nil, issuer: nil, accountName: nil)
        #expect(NextAction.confirmTotp(totp: base) == .confirmTotp(totp: TotpUri(uri: "a", secret: nil, issuer: nil, accountName: nil)))
        #expect(NextAction.confirmTotp(totp: base) != .confirmTotp(totp: TotpUri(uri: "b", secret: nil, issuer: nil, accountName: nil)))
        #expect(NextAction.confirmRecoveryCode(newCode: "one") != .confirmRecoveryCode(newCode: "two"))
    }

    @Test func everyValueOfATotpUriTakesPartInItsEquality() {
        let base = TotpUri(uri: "a", secret: nil, issuer: nil, accountName: nil)
        #expect(base == TotpUri(uri: "a", secret: nil, issuer: nil, accountName: nil))
        #expect(base != TotpUri(uri: "b", secret: nil, issuer: nil, accountName: nil))
        #expect(base != TotpUri(uri: "a", secret: "s", issuer: nil, accountName: nil))
        #expect(base != TotpUri(uri: "a", secret: nil, issuer: "i", accountName: nil))
        #expect(base != TotpUri(uri: "a", secret: nil, issuer: nil, accountName: "n"))
    }
}
