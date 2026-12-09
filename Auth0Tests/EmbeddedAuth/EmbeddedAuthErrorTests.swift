import Testing
import Foundation
@testable import Auth0

@Suite
struct EmbeddedAuthErrorTests {

    // MARK: - init(info:statusCode:)

    @Test func readsErrorCodeFromErrorKey() {
        let error = EmbeddedAuthError(info: ["error": "invalid_request", "error_description": "bad input"], statusCode: 400)
        #expect(error.code == "invalid_request")
    }

    @Test func fallsBackToUnknownWhenErrorKeyAbsent() {
        let error = EmbeddedAuthError(info: [:], statusCode: 400)
        #expect(error.code == unknownError)
    }

    @Test func storesStatusCode() {
        let error = EmbeddedAuthError(info: ["error": "invalid_client"], statusCode: 401)
        #expect(error.statusCode == 401)
    }

    @Test func storesRawInfo() {
        let error = EmbeddedAuthError(info: ["error": "server_error", "error_description": "oops"], statusCode: 500)
        #expect(error.info["error"] as? String == "server_error")
    }

    // MARK: - debugDescription

    @Test func debugDescriptionContainsErrorCode() {
        let error = EmbeddedAuthError(info: ["error": "invalid_client", "error_description": "Unknown client"], statusCode: 401)
        #expect(error.debugDescription.contains("invalid_client"))
    }

    // MARK: - Custom error of an Action

    @Test func readsTheCustomErrorOfAnAccessDeniedAnswer() {
        let error = EmbeddedAuthError(info: ["error": "access_denied",
                                             "error_description": "denied",
                                             "custom_error_code": "blocked",
                                             "custom_error_message": "Your account is blocked."],
                                      statusCode: 403)
        #expect(error.customErrorCode == "blocked")
        #expect(error.customErrorMessage == "Your account is blocked.")
    }

    @Test func readsTheCustomErrorOfAnInsufficientAuthorizationAnswer() {
        let error = EmbeddedAuthError(info: ["error": "insufficient_authorization",
                                             "error_description": "validation_error",
                                             "auth_session": "sess_2",
                                             "next": [["action": "action:signup:confirm:v1"]],
                                             "custom_error_code": "bad_name",
                                             "custom_error_message": "Name is invalid."],
                                      statusCode: 403)
        #expect(error.customErrorCode == "bad_name")
        #expect(error.customErrorMessage == "Name is invalid.")
    }

    @Test func readsACustomMessageWithoutACode() {
        let error = EmbeddedAuthError(info: ["error": "access_denied",
                                             "error_description": "denied",
                                             "custom_error_message": "Your account is blocked."],
                                      statusCode: 403)
        #expect(error.customErrorCode == nil)
        #expect(error.customErrorMessage == "Your account is blocked.")
    }

    @Test func readsACustomCodeWithoutAMessage() {
        let error = EmbeddedAuthError(info: ["error": "access_denied",
                                             "error_description": "validation_error",
                                             "custom_error_code": "bad_name"],
                                      statusCode: 403)
        #expect(error.customErrorCode == "bad_name")
        #expect(error.customErrorMessage == nil)
    }

    @Test func hasNoCustomErrorWhenTheServerSendsNone() {
        let error = EmbeddedAuthError(info: ["error": "access_denied", "error_description": "no_next_steps"], statusCode: 403)
        #expect(error.customErrorCode == nil)
        #expect(error.customErrorMessage == nil)
    }

    // The values go through the same JSON parsing as a real answer, so `true` and `5` arrive as `NSNumber`.
    @Test(arguments: ["5", "true", "null", #"["a"]"#, #"{"k": "v"}"#])
    func ignoresCustomErrorValuesThatAreNotStrings(value: String) throws {
        let body = Data(#"{"error": "access_denied", "custom_error_code": \#(value), "custom_error_message": \#(value)}"#.utf8)
        let info = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let error = EmbeddedAuthError(info: info, statusCode: 403)
        #expect(error.customErrorCode == nil)
        #expect(error.customErrorMessage == nil)
    }

    @Test func keepsTheCustomErrorOutOfTheDescriptions() {
        let error = EmbeddedAuthError(info: ["error": "access_denied",
                                             "error_description": "denied",
                                             "custom_error_code": "dummy_policy_code",
                                             "custom_error_message": "Dummy message from an Action."],
                                      statusCode: 403)
        // The message is there for the app to show, so it must not leak into text meant for logs.
        #expect(error.customErrorMessage == "Dummy message from an Action.")
        for text in [error.debugDescription, error.localizedDescription, error.errorDescription ?? ""] {
            #expect(!text.contains("Dummy message from an Action."))
            #expect(!text.contains("dummy_policy_code"))
        }
    }

    // MARK: - Equatable

    @Test func equalsAnotherErrorWithSameCodeAndStatus() {
        let a = EmbeddedAuthError(info: ["error": "invalid_request"], statusCode: 400)
        let b = EmbeddedAuthError(info: ["error": "invalid_request"], statusCode: 400)
        #expect(a == b)
    }

    @Test func differsWhenStatusCodesDiffer() {
        let a = EmbeddedAuthError(info: ["error": "invalid_request"], statusCode: 400)
        let b = EmbeddedAuthError(info: ["error": "invalid_request"], statusCode: 401)
        #expect(a != b)
    }
}
