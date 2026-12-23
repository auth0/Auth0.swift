#if WEB_AUTH_PLATFORM
import Foundation

// The default consent signing keys sub-client for types outside the SDK that conform to MyAccount. Every request
// fails before it is sent, so nothing reaches the network, the Keychain or the Secure Enclave.
struct NotImplementedConsentSigningKeys: MyAccountConsentSigningKeys {

    let url: URL
    let token: String

    var auth0ClientInfo: Auth0ClientInfo
    var logger: Logger?
    var dpop: DPoP?

    private func notImplemented<T: Decodable & Sendable>(method: String,
                                                         requirement: String) -> any Requestable<T, MyAccountError> {
        return notImplementedRequest(method: method, requirement: requirement, conformance: "MyAccount")
    }

    func registerKey(_ key: ConsentSigningKey,
                     deviceIdentifier: String) -> any Requestable<RegisteredConsentSigningKey, MyAccountError> {
        return notImplemented(method: "POST", requirement: "consentSigningKeys")
    }

    func getKeys() -> any Requestable<[RegisteredConsentSigningKey], MyAccountError> {
        return notImplemented(method: "GET", requirement: "consentSigningKeys")
    }

    func getKey(by kid: String) -> any Requestable<RegisteredConsentSigningKey, MyAccountError> {
        return notImplemented(method: "GET", requirement: "consentSigningKeys")
    }

    func deleteKey(by kid: String) -> any Requestable<Void, MyAccountError> {
        return notImplementedVoidRequest(method: "DELETE", requirement: "consentSigningKeys", conformance: "MyAccount")
    }

}
#endif
