import Foundation

/// Utility for redacting sensitive data from JSON request/response bodies.
struct SensitiveDataRedactor {

    /// List of sensitive keys that should be redacted at any nesting depth.
    private static let sensitiveKeys: Set<String> = [
        "access_token", "id_token", "refresh_token", "auth_session",
        "authorization_code", "otp", "code", "new_code", "recovery_code",
        "password", "mfa_token", "oob_code", "binding_code",
        "code_verifier", "subject_token", "verification",
        "authn_response", "challenge", "passkey", "uri",
        "custom_fields", "custom_error_code", "custom_error_message",
        // The link to the page of a bot detection challenge identifies the challenge of the session.
        "href"
    ]

    /// Keys that are redacted only inside an object under a given key, because the same name is harmless elsewhere.
    ///
    /// The `user` of a passkey offer holds the user handle, the name (usually the email) and the display name.
    private static let scopedSensitiveKeys: [String: Set<String>] = [
        "authn_params_public_key": ["user"]
    ]

    /// Keys that are never redacted inside an object under a given key, because there they hold no secret.
    ///
    /// `authentication_methods.password` and `authentication_methods.passkey` of a sign-up offer only say whether
    /// that credential is required.
    private static let scopedSafeKeys: [String: Set<String>] = [
        "authentication_methods": ["password", "passkey"]
    ]

    /// Redacts sensitive fields from a JSON body (request or response).
    ///
    /// This is an additional safety check - even when debugger is connected, we don't log
    /// tokens, codes, or other sensitive values on Xcode console and live Console.app.
    ///
    /// Note: These logs are only for debugging purposes and never persisted in production.
    ///
    /// - Parameter data: The body data to redact.
    /// - Returns: A JSON string with sensitive fields replaced by `<REDACTED>` if valid JSON,
    ///   otherwise the data decoded as a UTF-8 string, or `nil` if decoding fails.
    static func redact(_ data: Data) -> String? {
        do {
            let parsed = try JSONSerialization.jsonObject(with: data, options: [])
            let redacted: Any
            if let dict = parsed as? [String: Any] {
                redacted = redactDictionary(dict)
            } else if let array = parsed as? [Any] {
                redacted = redactArray(array)
            } else {
                redacted = parsed
            }
            let redactedData = try JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted])
            return String(data: redactedData, encoding: .utf8) ?? "<REDACTED>"
        } catch {
            return String(data: data, encoding: .utf8)
        }
    }

    /// A copy of `info` with the sensitive values replaced by `<REDACTED>`, at any depth, for text that can end up in a log.
    ///
    /// Unlike ``redact(_:)``, it takes a dictionary of any values, so a value that isn't JSON can't make it fail.
    static func redacted(_ info: [String: Any]) -> [String: Any] {
        redactDictionary(info)
    }

    private static func redactDictionary(_ dict: [String: Any], parentKey: String? = nil) -> [String: Any] {
        var result = dict
        let scopedSensitive = parentKey.flatMap { scopedSensitiveKeys[$0] } ?? []
        let scopedSafe = parentKey.flatMap { scopedSafeKeys[$0] } ?? []
        for (key, value) in result {
            if (sensitiveKeys.contains(key) && !scopedSafe.contains(key)) || scopedSensitive.contains(key) {
                result[key] = "<REDACTED>"
            } else if let nested = value as? [String: Any] {
                result[key] = redactDictionary(nested, parentKey: key)
            } else if let array = value as? [Any] {
                result[key] = redactArray(array)
            }
        }
        return result
    }

    private static func redactArray(_ array: [Any]) -> [Any] {
        return array.map { element -> Any in
            if let dict = element as? [String: Any] { return redactDictionary(dict) }
            if let arr = element as? [Any] { return redactArray(arr) }
            return element
        }
    }
}
