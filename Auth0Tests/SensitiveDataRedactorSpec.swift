import Foundation
import Quick
import Nimble

@testable import Auth0

class SensitiveDataRedactorSpec: QuickSpec {
    
    override class func spec() {
        
        describe("SensitiveDataRedactor") {
            
            context("redact()") {
                
                it("should redact access_token") {
                    let json = """
                    {
                        "access_token": "secret_access_token_value",
                        "token_type": "Bearer",
                        "expires_in": 86400
                    }
                    """
                    let data = json.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).toNot(beNil())
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).toNot(contain("secret_access_token_value"))
                    expect(result).to(contain("token_type"))
                    expect(result).to(contain("expires_in"))
                }
                
                it("should redact id_token") {
                    let json = """
                    {
                        "id_token": "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.payload.signature",
                        "token_type": "Bearer"
                    }
                    """
                    let data = json.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).toNot(beNil())
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).toNot(contain("eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9"))
                }
                
                it("should redact refresh_token") {
                    let json = """
                    {
                        "access_token": "access_value",
                        "refresh_token": "refresh_value"
                    }
                    """
                    let data = json.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).toNot(beNil())
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).toNot(contain("access_value"))
                    expect(result).toNot(contain("refresh_value"))
                }
                
                it("should redact multiple sensitive fields") {
                    let json = """
                    {
                        "access_token": "at_123",
                        "id_token": "it_456",
                        "refresh_token": "rt_789",
                        "scope": "openid profile email"
                    }
                    """
                    let data = json.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).toNot(beNil())
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).toNot(contain("at_123"))
                    expect(result).toNot(contain("it_456"))
                    expect(result).toNot(contain("rt_789"))
                    expect(result).to(contain("scope"))
                    expect(result).to(contain("openid profile email"))
                }
                
                it("should preserve non-sensitive fields") {
                    let json = """
                    {
                        "user_id": "auth0|123456",
                        "email": "user@example.com",
                        "access_token": "secret"
                    }
                    """
                    let data = json.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).toNot(beNil())
                    expect(result).to(contain("user_id"))
                    expect(result).to(contain("auth0|123456"))
                    expect(result).to(contain("email"))
                    expect(result).to(contain("user@example.com"))
                    expect(result).toNot(contain("secret"))
                }
                
                it("should return non-JSON String for non-JSON data") {
                    let plainText = "This is not JSON"
                    let data = plainText.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).to(contain(plainText))
                }
                
                it("should handle empty JSON") {
                    let json = "{}"
                    let data = json.data(using: .utf8)!
                    
                    let result = SensitiveDataRedactor.redact(data)
                    
                    expect(result).toNot(beNil())
                    let expectedJson = try! JSONSerialization.data(withJSONObject: [:], options: [.prettyPrinted])
                    let expected = String(data: expectedJson, encoding: .utf8)!
                    expect(result).to(equal(expected))
                }
                
                it("should handle JSON with no sensitive fields") {
                    let json = """
                    {
                        "username": "john",
                        "age": 30
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).to(contain("username"))
                    expect(result).to(contain("john"))
                    expect(result).to(contain("age"))
                    expect(result).toNot(contain("<REDACTED>"))
                }

                it("should redact code (recovery code in request body)") {
                    let json = """
                    {
                        "action": "action:verify:recovery-code:v1",
                        "code": "SUPER-SECRET-RECOVERY",
                        "auth_session": "sess_abc"
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("SUPER-SECRET-RECOVERY"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("action"))
                }

                for key in ["recovery_code", "password", "mfa_token", "oob_code", "binding_code", "code_verifier", "subject_token",
                            "custom_error_code", "custom_error_message"] {
                    it("should redact \(key)") {
                        let json = "{\"\(key)\": \"secret-value-123\", \"client_id\": \"abc123\"}"
                        let data = json.data(using: .utf8)!

                        let result = SensitiveDataRedactor.redact(data)

                        expect(result).toNot(beNil())
                        expect(result).toNot(contain("secret-value-123"))
                        expect(result).to(contain("<REDACTED>"))
                        expect(result).to(contain("client_id"))
                    }
                }

                it("should redact the passkey verification codes") {
                    let json = """
                    {
                        "client_id": "abc123",
                        "auth_session": "session-value",
                        "verification": {"email": "123456", "phone": "654321"}
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("123456"))
                    expect(result).toNot(contain("654321"))
                    expect(result).to(contain("verification"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("client_id"))
                }

                it("should not redact verification_required") {
                    let json = """
                    {"verification_required": ["email", "phone"], "auth_session": "session-value"}
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).to(contain("verification_required"))
                    expect(result).to(contain("email"))
                    expect(result).to(contain("phone"))
                }

                it("should redact sensitive values inside objects of a top-level array") {
                    let json = """
                    [
                        {"password": "secret-in-array", "name": "visible-name"},
                        {"nested": {"recovery_code": "secret-nested"}}
                    ]
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("secret-in-array"))
                    expect(result).toNot(contain("secret-nested"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("visible-name"))
                }

                it("should preserve a top-level array of plain values") {
                    let data = "[1, 2, 3]".data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("<REDACTED>"))
                    expect(result).to(contain("1"))
                    expect(result).to(contain("3"))
                }

                it("should redact new_code nested inside next array") {
                    let json = """
                    {
                        "error": "insufficient_authorization",
                        "next": [
                            {
                                "action": "action:confirm:recovery-code:v1",
                                "new_code": "NEW-SECRET-CODE"
                            }
                        ]
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("NEW-SECRET-CODE"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("action:confirm:recovery-code:v1"))
                }

                it("should redact the uri of an authenticator app enrollment nested inside next array") {
                    let json = """
                    {
                        "error": "insufficient_authorization",
                        "next": [
                            {
                                "action": "action:confirm:totp:v1",
                                "uri": "otpauth://totp/Auth0:alice?secret=SHARED-TOTP-SECRET&issuer=Auth0"
                            }
                        ]
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("SHARED-TOTP-SECRET"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("action:confirm:totp:v1"))
                }

                it("should redact the uri of a push enrollment and keep the poll interval") {
                    let json = """
                    {
                        "next": [
                            {
                                "action": "action:verify:oob:v1",
                                "poll_in_ms": 2000,
                                "uri": "otpauth://guardian?enrollment_tx_id=PUSH-ENROLLMENT-SECRET"
                            }
                        ]
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("PUSH-ENROLLMENT-SECRET"))
                    expect(result).to(contain("poll_in_ms"))
                }

                it("should redact a uri at the top level of the body") {
                    let json = """
                    {
                        "uri": "otpauth://guardian?enrollment_tx_id=TOP-LEVEL-SECRET",
                        "poll_in_ms": 2000
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("TOP-LEVEL-SECRET"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("poll_in_ms"))
                }

                it("should redact auth_session nested in a dict") {
                    let json = """
                    {
                        "context": {
                            "auth_session": "nested_session_token"
                        },
                        "client_id": "abc123"
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("nested_session_token"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("client_id"))
                }

                it("should redact authn_response and everything inside it") {
                    let json = """
                    {
                        "action": "action:verify:passkey:v1",
                        "authn_response": {
                            "id": "credential-id-value",
                            "response": {
                                "signature": "signature-value",
                                "userHandle": "user-handle-value"
                            }
                        }
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).toNot(contain("credential-id-value"))
                    expect(result).toNot(contain("signature-value"))
                    expect(result).toNot(contain("user-handle-value"))
                    expect(result).to(contain("action:verify:passkey:v1"))
                }

                it("should redact the challenge nested in a response") {
                    let json = """
                    {
                        "next": [
                            {
                                "action": "action:verify:passkey:v1",
                                "authn_params_public_key": {
                                    "challenge": "challenge-value",
                                    "rpId": "login.example.com"
                                }
                            }
                        ]
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("challenge-value"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("login.example.com"))
                }

                it("should redact the passkey registration and everything inside it") {
                    let json = """
                    {
                        "action": "action:signup:confirm:v1",
                        "passkey": {
                            "id": "credential-id-value",
                            "response": {
                                "clientDataJSON": "client-data-value",
                                "attestationObject": "attestation-value"
                            }
                        }
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).toNot(contain("credential-id-value"))
                    expect(result).toNot(contain("client-data-value"))
                    expect(result).toNot(contain("attestation-value"))
                    expect(result).to(contain("action:signup:confirm:v1"))
                }

                it("should redact the user of a sign-up passkey offer and keep the relying party") {
                    let json = """
                    {
                        "next": [{
                            "action": "action:signup:confirm:v1",
                            "authn_params_public_key": {
                                "challenge": "challenge-value",
                                "rp": { "id": "login.example.com", "name": "Example" },
                                "user": { "id": "user-handle-value", "name": "user-name-value", "displayName": "display-name-value" },
                                "pubKeyCredParams": [{ "type": "public-key", "alg": -7 }],
                                "timeout": 900000
                            }
                        }]
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("challenge-value"))
                    expect(result).toNot(contain("user-handle-value"))
                    expect(result).toNot(contain("user-name-value"))
                    expect(result).toNot(contain("display-name-value"))
                    expect(result).to(contain("login.example.com"))
                    expect(result).to(contain("public-key"))
                    expect(result).to(contain("900000"))
                }

                it("should keep a user object outside a passkey offer") {
                    let json = """
                    { "user": { "name": "visible-user-name" } }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).to(contain("visible-user-name"))
                }

                it("should redact the custom fields of a sign-up and everything inside them") {
                    let json = """
                    {
                        "client_id": "abc123",
                        "action": "action:signup:confirm:v1",
                        "custom_fields": { "ulp_name": "custom-field-value", "ulp_plan": "plan-field-value" }
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("custom-field-value"))
                    expect(result).toNot(contain("plan-field-value"))
                    expect(result).toNot(contain("ulp_name"))
                    expect(result).to(contain("<REDACTED>"))
                    expect(result).to(contain("action:signup:confirm:v1"))
                    expect(result).to(contain("abc123"))
                }

                it("should keep the rest of an error that carries the custom error of an Action") {
                    let json = """
                    {
                        "error": "access_denied",
                        "error_description": "validation_error",
                        "custom_error_code": "custom-code-value",
                        "custom_error_message": "custom-message-value"
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("custom-code-value"))
                    expect(result).toNot(contain("custom-message-value"))
                    expect(result).to(contain("access_denied"))
                    expect(result).to(contain("validation_error"))
                }

                it("should keep the passkey requirement of a sign-up offer") {
                    let json = """
                    {
                        "action": "action:signup:v1",
                        "authentication_methods": { "password": { "required": true }, "passkey": { "required": false } }
                    }
                    """
                    let data = json.data(using: .utf8)!

                    let result = SensitiveDataRedactor.redact(data)

                    expect(result).toNot(beNil())
                    expect(result).toNot(contain("<REDACTED>"))
                    expect(result).to(contain("\"passkey\""))
                    expect(result).to(contain("\"password\""))
                    expect(result).to(contain("\"required\""))
                }
            }
        }
    }
}
