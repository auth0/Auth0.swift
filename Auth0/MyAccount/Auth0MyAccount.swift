import Foundation

struct Auth0MyAccount: MyAccount {

    let url: URL
    let session: URLSession
    let token: String

    var auth0ClientInfo: Auth0ClientInfo
    var logger: Logger?
    var dpop: DPoP?

    static let apiVersion = "v1"

    var authenticationMethods: MyAccountAuthenticationMethods {
        return Auth0MyAccountAuthenticationMethods(token: self.token,
                                                   url: self.url,
                                                   session: self.session,
                                                   auth0ClientInfo: self.auth0ClientInfo,
                                                   logger: self.logger,
                                                   dpop: self.dpop)
    }

    #if WEB_AUTH_PLATFORM
    var consentSigningKeys: MyAccountConsentSigningKeys {
        return Auth0MyAccountConsentSigningKeys(token: self.token,
                                                url: self.url,
                                                session: self.session,
                                                auth0ClientInfo: self.auth0ClientInfo,
                                                logger: self.logger,
                                                dpop: self.dpop)
    }

    var consents: MyAccountConsents {
        return Auth0MyAccountConsents(token: self.token,
                                      url: self.url,
                                      session: self.session,
                                      auth0ClientInfo: self.auth0ClientInfo,
                                      logger: self.logger,
                                      dpop: self.dpop)
    }
    #endif

    init(token: String,
         url: URL,
         session: URLSession = .shared,
         auth0ClientInfo: Auth0ClientInfo = Auth0ClientInfo(),
         logger: Logger? = nil) {
        self.url = url.appending("me/\(Self.apiVersion)")
        self.session = session
        self.token = token
        self.auth0ClientInfo = auth0ClientInfo
        self.logger = logger
    }

}
