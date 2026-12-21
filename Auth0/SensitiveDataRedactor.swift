import Foundation

/// Utility for redacting sensitive data from JSON responses.
struct SensitiveDataRedactor {
    
    /// List of sensitive keys that should be redacted.
    private static let sensitiveKeys: Set<String> = [
        "access_token", "id_token", "refresh_token", "jwk", "device_identifier",
        "password", "client_secret", "otp", "mfa_token", "code_verifier", "recovery_code", "subject_token",
        "token", "oob_code", "binding_code", "auth_session", "signature"
    ]

    /// Header names (lowercased) whose values must never be logged.
    private static let sensitiveHeaders: Set<String> = ["authorization", "dpop"]

    /// Returns the header value to log, masking it when the header carries credentials.
    ///
    /// - Parameters:
    ///   - headerName: The HTTP header name (case-insensitive).
    ///   - value: The HTTP header value.
    /// - Returns: `<REDACTED>` for sensitive headers, otherwise the original value.
    static func redact(headerName: String, value: String) -> String {
        return sensitiveHeaders.contains(headerName.lowercased()) ? "<REDACTED>" : value
    }
    
    /// Redacts sensitive fields from a JSON string in the response body.
    ///
    /// This is an additional safety check - even when debugger is connected, we don't log
    /// access tokens, id tokens, and refresh tokens on Xcode console and live Console.app.
    ///
    /// Note: These logs are only for debugging purposes and never persisted in production.
    ///
    /// - Parameter data: The response data to redact.
    /// - Returns: A JSON string with sensitive fields replaced by `<REDACTED>` if valid JSON, otherwise returns the data decoded as a UTF-8 string, or `nil` if decoding fails.
    static func redact(_ data: Data) -> String? {
        do {
            // Attempt to parse as JSON
            let jsonObject = try JSONSerialization.jsonObject(with: data, options: [])

            // Redact any sensitive keys present, at any depth
            let redacted = redact(jsonObject)

            // Convert back to pretty-printed JSON string
            let redactedData = try JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted])
            return String(data: redactedData, encoding: .utf8) ?? "<REDACTED>"
            
        } catch {
            // If not JSON, return try converting data to  string
            return String(data: data, encoding: .utf8)
        }
    }

    private static func redact(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            return dictionary.reduce(into: [String: Any]()) { result, element in
                result[element.key] = sensitiveKeys.contains(element.key) ? "<REDACTED>" : redact(element.value)
            }
        }
        if let array = value as? [Any] {
            return array.map { redact($0) }
        }
        return value
    }
}
