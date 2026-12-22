#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

// A MyAccount implementation outside the SDK, which doesn't know about `consents`.
private struct ExternalMyAccount: MyAccount {
    let url: URL
    let token: String
    var auth0ClientInfo = Auth0ClientInfo()
    var logger: Logger?
    var dpop: DPoP?

    static let apiVersion = "v1"

    var authenticationMethods: MyAccountAuthenticationMethods {
        return Auth0MyAccountAuthenticationMethods(token: token, url: url)
    }
}

// Host used only by this suite, so requests from other suites on `URLSession.shared` are not counted.
private let defaultTestsHost = "consents-default-tests.auth0.com"

// Counts the requests to `defaultTestsHost` that reach the network. It has its own state, so it can't interfere with
// the suites that use `the consents mock URL protocols` in parallel.
private final class RequestCountingURLProtocol: URLProtocol {

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _count = 0

    static var requestCount: Int { lock.withLock { _count } }

    static func reset() { lock.withLock { _count = 0 } }

    override static func canInit(with request: URLRequest) -> Bool {
        if request.url?.host == defaultTestsHost { lock.withLock { _count += 1 } }
        return false
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {}

    override func stopLoading() {}

}

private let notImplementedCode = "a0.sdk.internal_error.not_implemented"

// Requests of the default sub-client use `URLSession.shared`. Registering the mock there lets the tests show that
// nothing reaches the network.
@Suite(.serialized)
struct MyAccountConsentsDefaultTests {

    private let url = URL(string: "https://\(defaultTestsHost)/me/v1")! // swiftlint:disable:this force_unwrapping

    init() {
        RequestCountingURLProtocol.reset()
    }

    // Keeps the mock registered only while a test runs, so other suites that use `URLSession.shared` are not affected.
    private func withMockRegistered<T>(_ body: () async -> T) async -> T {
        URLProtocol.registerClass(RequestCountingURLProtocol.self)
        defer { URLProtocol.unregisterClass(RequestCountingURLProtocol.self) }
        return await body()
    }

    private var subClient: MyAccountConsents {
        return ExternalMyAccount(url: url, token: "token").consents
    }

    private func consent() throws -> Consent {
        let json = """
        {"id":"cns_1","requested_details":{"binding_message":"Pay","audience":"https://api.example.com"},\
        "created_at":"2026-04-14T12:00:00.000Z","expires_at":"2026-04-14T13:00:00.000Z"}
        """
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try #require(Consent(json: object))
    }

    private func expectNotImplemented<T: Sendable>(_ request: any Requestable<T, MyAccountError>,
                                                   sourceLocation: SourceLocation = #_sourceLocation) async {
        await withMockRegistered {
            do {
                _ = try await request.start()
                Issue.record("Expected the request to fail", sourceLocation: sourceLocation)
            } catch let error as MyAccountError {
                #expect(error.code == notImplementedCode, sourceLocation: sourceLocation)
                #expect(error.statusCode == 0, sourceLocation: sourceLocation)
                #expect(error.localizedDescription.contains("consents is not implemented by this MyAccount conformance."),
                        sourceLocation: sourceLocation)
            } catch {
                Issue.record("Unexpected error \(error)", sourceLocation: sourceLocation)
            }
        }
        #expect(RequestCountingURLProtocol.requestCount == 0, sourceLocation: sourceLocation)
    }

    @Test func getConsentsFailsWithNotImplemented() async {
        await expectNotImplemented(subClient.getConsents())
    }

    @Test func getConsentFailsWithNotImplemented() async {
        await expectNotImplemented(subClient.getConsent(by: "cns_1"))
    }

    @Test func approveFailsWithNotImplemented() async throws {
        let consent = try consent()

        await expectNotImplemented(subClient.approve(consent, signature: ConsentSignature(jws: "a.b.c", kid: "csk_123")))
    }

    @Test func denyFailsWithNotImplemented() async throws {
        let consent = try consent()

        await expectNotImplemented(subClient.deny(consent))
    }

    @Test func callbackFailsWithNotImplemented() async {
        let request = subClient.getConsents()
        let error: MyAccountError? = await withMockRegistered {
            await withCheckedContinuation { continuation in
                request.start { result in
                    if case .failure(let error) = result {
                        continuation.resume(returning: error)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
        }

        #expect(error?.code == notImplementedCode)
        #expect(error?.statusCode == 0)
        #expect(RequestCountingURLProtocol.requestCount == 0)
    }

    @Test func auth0MyAccountUsesItsOwnSession() throws {
        let session = URLSession(configuration: .ephemeral)
        let myAccount = Auth0MyAccount(token: "token", url: URL(string: "https://tenant.auth0.com")!, session: session) // swiftlint:disable:this force_unwrapping

        let subClient = try #require(myAccount.consents as? Auth0MyAccountConsents)

        #expect(subClient.session === session)
        #expect(subClient.url.absoluteString == "https://tenant.auth0.com/me/v1")
        #expect(subClient.token == "token")
    }

    @Test func globalFactoryExposesTheSubClient() throws {
        let subClient = try #require(Auth0.myAccount(token: "token", domain: "tenant.auth0.com").consents
                                     as? Auth0MyAccountConsents)

        #expect(subClient.url.absoluteString == "https://tenant.auth0.com/me/v1")
    }

}
#endif
