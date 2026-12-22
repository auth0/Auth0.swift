#if WEB_AUTH_PLATFORM
import Foundation

// The default consents sub-client for types outside the SDK that conform to MyAccount. Every request fails before it
// is sent, so nothing reaches the network, the Keychain or the metadata store, and the signature is never read.
struct NotImplementedConsents: MyAccountConsents {

    let url: URL
    let token: String

    var auth0ClientInfo: Auth0ClientInfo
    var logger: Logger?
    var dpop: DPoP?

    private func notImplemented<T: Sendable>(method: String) -> any Requestable<T, MyAccountError> {
        return notImplementedObjectRequest(method: method, requirement: "consents", conformance: "MyAccount")
    }

    func getConsents() -> any Requestable<[Consent], MyAccountError> {
        return notImplemented(method: "GET")
    }

    func getConsent(by id: String) -> any Requestable<Consent, MyAccountError> {
        return notImplemented(method: "GET")
    }

    func approve(_ consent: Consent, signature: ConsentSignature) -> any Requestable<ConsentDecision, MyAccountError> {
        return notImplemented(method: "POST")
    }

    func deny(_ consent: Consent) -> any Requestable<ConsentDecision, MyAccountError> {
        return notImplemented(method: "POST")
    }

}
#endif
