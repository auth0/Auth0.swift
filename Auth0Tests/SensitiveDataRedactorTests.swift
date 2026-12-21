import Testing
import Foundation
@testable import Auth0

private final class RedactorSpyOutput: LoggerOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var _messages: [String] = []
    var messages: [String] { lock.withLock { _messages } }
    private var continuation: CheckedContinuation<Void, Never>?
    private var newLines = 0
    private var expectedNewLines = 1

    func log(message: String) { lock.withLock { _messages.append(message) } }

    func newLine() {
        lock.withLock {
            newLines += 1
            if newLines >= expectedNewLines { resume() }
        }
    }

    /// Suspends until the trace has emitted `newLines` calls to newLine(), or the timeout elapses.
    /// A request trace ends with one newLine(), plus one before the body when the request has a body.
    func waitForTrace(newLines count: Int, timeout: TimeInterval = 5) async {
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self?.lock.withLock { self?.resume() }
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.withLock {
                expectedNewLines = count
                if newLines >= count {
                    cont.resume()
                } else {
                    continuation = cont
                }
            }
        }
        timeoutTask.cancel()
    }

    // Call with the lock held.
    private func resume() {
        continuation?.resume()
        continuation = nil
    }
}

struct SensitiveDataRedactorTests {

    private func redact(_ json: String) throws -> String {
        return try #require(SensitiveDataRedactor.redact(Data(json.utf8)))
    }

    @Test func redactsJWKAndDeviceIdentifierInRequestBody() throws {
        let result = try redact("""
        {"jwk":{"kty":"EC","x":"secret-x","y":"secret-y"},"device_identifier":"secret-device"}
        """)

        #expect(result.contains("<REDACTED>"))
        #expect(!result.contains("secret-x"))
        #expect(!result.contains("secret-y"))
        #expect(!result.contains("secret-device"))
    }

    @Test func redactsInResponseBody() throws {
        let result = try redact("""
        {"kid":"csk_1","device_identifier":"secret-device","access_token":"secret-token"}
        """)

        #expect(!result.contains("secret-device"))
        #expect(!result.contains("secret-token"))
        #expect(result.contains("csk_1"))
    }

    @Test func redactsInsideArraysAndNestedObjects() throws {
        let result = try redact("""
        [{"kid":"csk_1","device_identifier":"secret-device"},{"nested":{"refresh_token":"secret-refresh"}}]
        """)

        #expect(!result.contains("secret-device"))
        #expect(!result.contains("secret-refresh"))
        #expect(result.contains("csk_1"))
        #expect(result.contains("nested"))
    }

    @Test func arraysAreNoLongerLoggedAsEmptyObjects() throws {
        let result = try redact("[{\"kid\":\"csk_1\"}]")
        #expect(result.contains("csk_1"))
    }

    @Test func preservesOtherFields() throws {
        let result = try redact("""
        {"kid":"csk_1","count":3,"enabled":true,"list":[1,2],"jwk":{"kty":"EC"}}
        """)
        let parsed = try #require(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])

        #expect(parsed["kid"] as? String == "csk_1")
        #expect(parsed["count"] as? Int == 3)
        #expect(parsed["enabled"] as? Bool == true)
        #expect(parsed["list"] as? [Int] == [1, 2])
        #expect(parsed["jwk"] as? String == "<REDACTED>")
    }

    @Test(arguments: ["password", "client_secret", "otp", "mfa_token", "code_verifier", "recovery_code",
                      "subject_token", "token", "oob_code", "binding_code", "auth_session", "signature"])
    func redactsAuthenticationSecrets(key: String) throws {
        let result = try redact("{\"\(key)\":\"secret-value\",\"audience\":\"visible\"}")

        #expect(!result.contains("secret-value"))
        #expect(result.contains("visible"))
    }

    @Test func redactsNewKeysWhenNested() throws {
        let result = try redact("""
        {"outer":{"password":"secret-pw"},"items":[{"otp":"secret-otp","name":"visible"}]}
        """)

        #expect(!result.contains("secret-pw"))
        #expect(!result.contains("secret-otp"))
        #expect(result.contains("visible"))
    }

    @Test func keepsErrorCodeVisible() throws {
        let result = try redact("{\"code\":\"invalid_password\",\"description\":\"x\"}")

        #expect(result.contains("invalid_password"))
    }

    @Test func nonJSONIsReturnedAsIs() throws {
        #expect(try redact("not json") == "not json")
    }

    @Test func defaultLoggerRedactsRequestBody() async throws {
        let output = RedactorSpyOutput()
        let logger = DefaultLogger(output: output)
        var request = URLRequest(url: try #require(URL(string: "https://tenant.auth0.com/me/v1/consent-signing-keys")))
        request.httpMethod = "POST"
        request.httpBody = Data("""
        {"jwk":{"kty":"EC","x":"secret-x"},"device_identifier":"secret-device","refresh_token":"secret-refresh"}
        """.utf8)

        logger.trace(request: request, session: .shared)
        await output.waitForTrace(newLines: 2)

        let logged = output.messages.joined(separator: "\n")
        #expect(logged.contains("POST https://tenant.auth0.com/me/v1/consent-signing-keys"))
        #expect(logged.contains("<REDACTED>"))
        #expect(!logged.contains("secret-x"))
        #expect(!logged.contains("secret-device"))
        #expect(!logged.contains("secret-refresh"))
    }

    @Test func defaultLoggerMasksSensitiveHeaders() async throws {
        let output = RedactorSpyOutput()
        let logger = DefaultLogger(output: output)
        var request = URLRequest(url: try #require(URL(string: "https://tenant.auth0.com/me/v1/x")))
        request.httpMethod = "GET"
        request.setValue("Bearer secret-at", forHTTPHeaderField: "Authorization")
        request.setValue("secret-proof", forHTTPHeaderField: "DPoP")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        logger.trace(request: request, session: .shared)
        await output.waitForTrace(newLines: 1)

        let logged = output.messages.joined(separator: "\n")
        #expect(!logged.contains("secret-at"))
        #expect(!logged.contains("secret-proof"))
        #expect(logged.contains("Authorization: <REDACTED>"))
        #expect(logged.contains("DPoP: <REDACTED>"))
        #expect(logged.contains("Content-Type: application/json"))
    }

    @Test func defaultLoggerMasksSensitiveSessionHeaders() async throws {
        let output = RedactorSpyOutput()
        let logger = DefaultLogger(output: output)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["authorization": "Bearer secret-session-at", "X-Visible": "visible"]
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: try #require(URL(string: "https://tenant.auth0.com/me/v1/x")))
        request.httpMethod = "GET"

        logger.trace(request: request, session: session)
        await output.waitForTrace(newLines: 1)

        let logged = output.messages.joined(separator: "\n")
        #expect(!logged.contains("secret-session-at"))
        #expect(logged.contains("authorization: <REDACTED>"))
        #expect(logged.contains("X-Visible: visible"))
    }

}
