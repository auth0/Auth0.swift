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

private struct StubLogger: Logger {
    func trace(request: URLRequest, session: URLSession) {}
    func trace(response: URLResponse, data: Data?) {}
    func trace(url: URL, source: String?) {}
}

struct MyAccountConsentSigningKeysDefaultTests {

    private let url = URL(string: "https://tenant.auth0.com/me/v1")! // swiftlint:disable:this force_unwrapping

    @Test func externalConformerGetsDefaultImplementationWithSameConfiguration() throws {
        var external = ExternalMyAccount(url: url, token: "token")
        external.dpop = DPoP(keychainIdentifier: "com.auth0.tests.consent-signing-keys")
        external.logger = StubLogger()
        external.tracking(enabled: false)

        let subClient = try #require(external.consentSigningKeys as? Auth0MyAccountConsentSigningKeys)

        #expect(subClient.url == url)
        #expect(subClient.token == "token")
        #expect(subClient.dpop != nil)
        #expect(subClient.logger != nil)
        #expect(subClient.auth0ClientInfo.enabled == false)
        #expect(subClient.session === URLSession.shared)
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
