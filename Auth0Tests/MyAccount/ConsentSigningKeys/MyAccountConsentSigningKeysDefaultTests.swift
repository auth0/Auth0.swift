#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

// A MyAccount implementation outside the SDK, which doesn't know about `consentSigningKeys`.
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
private let defaultTestsHost = "consent-signing-keys-default-tests.auth0.com"

// Counts the requests to `defaultTestsHost` that reach the network. It has its own state, so it can't interfere with
// the suites that use `ConsentSigningKeysMockURLProtocol` in parallel.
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
struct MyAccountConsentSigningKeysDefaultTests {

    private let url = URL(string: "https://\(defaultTestsHost)/me/v1")! // swiftlint:disable:this force_unwrapping
    private let env = TestEnvironment()

    init() {
        RequestCountingURLProtocol.reset()
    }

    // Keeps the mock registered only while a test runs, so other suites that use `URLSession.shared` are not affected.
    private func withMockRegistered<T>(_ body: () async -> T) async -> T {
        URLProtocol.registerClass(RequestCountingURLProtocol.self)
        defer { URLProtocol.unregisterClass(RequestCountingURLProtocol.self) }
        return await body()
    }

    private var subClient: MyAccountConsentSigningKeys {
        return ExternalMyAccount(url: url, token: "token").consentSigningKeys
    }

    private func expectNotImplemented<T: Sendable>(_ request: any Requestable<T, MyAccountError>,
                                                   requirement: String = "consentSigningKeys",
                                                   sourceLocation: SourceLocation = #_sourceLocation) async {
        await withMockRegistered {
            do {
                _ = try await request.start()
                Issue.record("Expected the request to fail", sourceLocation: sourceLocation)
            } catch let error as MyAccountError {
                #expect(error.code == notImplementedCode, sourceLocation: sourceLocation)
                #expect(error.statusCode == 0, sourceLocation: sourceLocation)
                #expect(error.localizedDescription.contains("consentSigningKeys is not implemented by this MyAccount conformance."),
                        sourceLocation: sourceLocation)
            } catch {
                Issue.record("Unexpected error \(error)", sourceLocation: sourceLocation)
            }
        }
        #expect(RequestCountingURLProtocol.requestCount == 0, sourceLocation: sourceLocation)
    }

    @Test func registerKeyFailsWithNotImplemented() async throws {
        let key = try env.generateKey()

        await expectNotImplemented(subClient.registerKey(key, deviceIdentifier: "my-phone"))
    }

    @Test func getKeysFailsWithNotImplemented() async {
        await expectNotImplemented(subClient.getKeys())
    }

    @Test func getKeyFailsWithNotImplemented() async {
        await expectNotImplemented(subClient.getKey(by: "csk_123"))
    }

    @Test func deleteKeyFailsWithNotImplemented() async {
        await expectNotImplemented(subClient.deleteKey(by: "csk_123"))
    }

    @Test func callbackFailsWithNotImplemented() async {
        let request = subClient.getKeys()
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

        let subClient = try #require(myAccount.consentSigningKeys as? Auth0MyAccountConsentSigningKeys)

        #expect(subClient.session === session)
        #expect(subClient.url.absoluteString == "https://tenant.auth0.com/me/v1")
        #expect(subClient.token == "token")
    }

    @Test func globalFactoryExposesTheSubClient() throws {
        let subClient = try #require(Auth0.myAccount(token: "token", domain: "tenant.auth0.com").consentSigningKeys
                                     as? Auth0MyAccountConsentSigningKeys)

        #expect(subClient.url.absoluteString == "https://tenant.auth0.com/me/v1")
    }

}
#endif
