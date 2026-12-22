import Foundation

// MARK: - Factory Methods

/// Auth0 My Account API client for managing the current user's account.
///
/// ## Usage
///
/// ```swift
/// Auth0.myAccount(token: apiCredentials.accessToken, domain: "samples.us.auth0.com")
/// ```
///
/// You can use the refresh token to get an access token for the My Account API. Refer to
/// ``CredentialsManager/apiCredentials(forAudience:scope:minTTL:parameters:headers:callback:)``,
/// or alternatively ``Authentication/renew(withRefreshToken:audience:scope:)`` if you are not using the
/// ``CredentialsManager``.
///
/// > Note: See [Get a refresh token](https://github.com/auth0/Auth0.swift/blob/master/EXAMPLES.md#get-a-refresh-token)
/// to learn how to obtain a refresh token.
///
/// - Parameters:
///   - token:   Access token for the My Account API with the correct scopes to perform the desired action.
///   - domain:  Domain of your Auth0 account, for example `samples.us.auth0.com`.
///   - session: `URLSession` instance used for networking. Defaults to `URLSession.shared`.
/// - Returns: My Account API client.
public func myAccount(token: String, domain: String, session: URLSession = .shared) -> MyAccount {
    return Auth0MyAccount(token: token, url: .httpsURL(from: domain), session: session)
}

/// Auth0 My Account API client for managing the current user's account.
///
/// ## Usage
///
/// ```swift
/// Auth0.myAccount(token: apiCredentials.accessToken)
/// ```
///
/// You can use the refresh token to get an access token for the My Account API. Refer to
/// ``CredentialsManager/apiCredentials(forAudience:scope:minTTL:parameters:headers:callback:)``,
/// or alternatively ``Authentication/renew(withRefreshToken:audience:scope:)`` if you are not using the
/// ``CredentialsManager``.
///
/// > Note: See [Get a refresh token](https://github.com/auth0/Auth0.swift/blob/master/EXAMPLES.md#get-a-refresh-token)
/// to learn how to obtain a refresh token.
///
/// The Auth0 Domain is loaded from the `Auth0.plist` file in your main bundle. It should have the following content:
///
/// ```xml
/// <?xml version="1.0" encoding="UTF-8"?>
/// <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
/// <plist version="1.0">
/// <dict>
///     <key>ClientId</key>
///     <string>YOUR_AUTH0_CLIENT_ID</string>
///     <key>Domain</key>
///     <string>YOUR_AUTH0_DOMAIN</string>
/// </dict>
/// </plist>
/// ```
///
/// - Parameters:
///   - token:   Access token for the My Account API with the correct scopes to perform the desired action.
///   - session: `URLSession` instance used for networking. Defaults to `URLSession.shared`.
///   - bundle:  Bundle used to locate the `Auth0.plist` file. Defaults to `Bundle.main`
/// - Returns: My Account API client.
public func myAccount(token: String, session: URLSession = .shared, bundle: Bundle = .main) -> MyAccount {
    let values = plistValues(bundle: bundle)!
    return myAccount(token: token, domain: values.domain, session: session)
}

// MARK: - MyAccountClient

/// A client for the My Account API.
/// Adopting types could be either the root client or a leaf sub-client.
///
/// ## See Also
/// - ``MyAccountError``
public protocol MyAccountClient: Trackable, Loggable, SenderConstraining {

    /// URL of the My Account API.
    var url: URL { get }

    /// An access token for My Account API.
    var token: String { get }

}

extension MyAccountClient {

    var defaultHeaders: [String: String] {
        return baseHeaders(accessToken: token, tokenType: dpop != nil ? "DPoP" : "Bearer")
    }

    /// A request that fails before it is sent, because the conforming type does not implement `requirement`.
    func notImplementedRequest<T: Decodable & Sendable>(method: String,
                                                        requirement: String,
                                                        conformance: String) -> any Requestable<T, MyAccountError> {
        // The validator throws before the data task is created, so the session is never used.
        return Request(session: .shared,
                       url: url,
                       method: method,
                       requestValidator: [NotImplementedValidator(requirement: requirement, conformance: conformance)],
                       handle: { @Sendable result, callback in myAccountValidatedDecodable(result: result, callback: callback) },
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo)
    }

    /// Same as ``notImplementedRequest(method:requirement:conformance:)``, for response types that are not `Decodable`,
    /// like ``Consent``, which the SDK builds from JSON.
    func notImplementedObjectRequest<T: Sendable>(method: String,
                                                  requirement: String,
                                                  conformance: String) -> any Requestable<T, MyAccountError> {
        let validator = NotImplementedValidator(requirement: requirement, conformance: conformance)
        return Request(session: .shared,
                       url: url,
                       method: method,
                       requestValidator: [validator],
                       handle: { @Sendable result, callback in
                           // The validator always throws before a request is sent, so there is never a response.
                           if case .failure(let error) = result, let validationError = error.cause as? MyAccountError {
                               return callback(.failure(validationError))
                           }
                           callback(.failure(validator.error))
                       },
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo)
    }

    /// Same as ``notImplementedRequest(method:requirement:conformance:)``, for requests without a response body.
    func notImplementedVoidRequest(method: String,
                                   requirement: String,
                                   conformance: String) -> any Requestable<Void, MyAccountError> {
        return Request(session: .shared,
                       url: url,
                       method: method,
                       requestValidator: [NotImplementedValidator(requirement: requirement, conformance: conformance)],
                       handle: { @Sendable result, callback in
                           if case .failure(let error) = result, let validationError = error.cause as? MyAccountError {
                               return callback(.failure(validationError))
                           }
                           myAccountDecodableNoBody(from: result, callback: callback)
                       },
                       logger: logger,
                       auth0ClientInfo: auth0ClientInfo)
    }

}

struct NotImplementedValidator: RequestValidator {

    let requirement: String
    let conformance: String

    var error: MyAccountError {
        return MyAccountError(info: ["type": notImplementedError,
                                     "title": "Not implemented",
                                     "detail": "\(requirement) is not implemented by this \(conformance) conformance."],
                              statusCode: 0)
    }

    func validate() throws {
        throw error
    }

}

// MARK: - MyAccount

/// My Account API client for managing the current user's account.
///
/// ## See Also
/// - ``MyAccountError``
public protocol MyAccount: MyAccountClient {

    /// My Account API sub-client for managing the current user's authentication methods.
    var authenticationMethods: MyAccountAuthenticationMethods { get }

    #if WEB_AUTH_PLATFORM
    /// My Account API sub-client for managing the current user's consent signing keys.
    ///
    /// The client returned by ``myAccount(token:domain:session:)`` implements this property. Types outside the
    /// SDK that conform to ``MyAccount`` get a default implementation whose requests fail with a ``MyAccountError``,
    /// without sending anything. They must implement this property to use it.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    var consentSigningKeys: MyAccountConsentSigningKeys { get }

    /// My Account API sub-client for retrieving the current user's consents and approving or denying them.
    ///
    /// The client returned by ``myAccount(token:domain:session:)`` implements this property. Types outside the
    /// SDK that conform to ``MyAccount`` get a default implementation whose requests fail with a ``MyAccountError``,
    /// without sending anything. They must implement this property to use it.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    var consents: MyAccountConsents { get }
    #endif

    /// Currently supported version of the My Account API.
    static var apiVersion: String { get }

}

#if WEB_AUTH_PLATFORM
public extension MyAccount {

    /// Default implementation of ``MyAccount/consentSigningKeys`` for types outside the SDK that conform to
    /// ``MyAccount``.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// The client returned by ``myAccount(token:domain:session:)`` implements this property and calls the
    /// My Account API. This default implementation sends no request: the requests of the returned client fail with a
    /// ``MyAccountError`` whose ``MyAccountError/code`` is `a0.sdk.internal_error.not_implemented`. Implement the
    /// property in your conforming type to support it.
    ///
    /// - Returns: A client whose requests fail with a ``MyAccountError``.
    var consentSigningKeys: MyAccountConsentSigningKeys {
        return NotImplementedConsentSigningKeys(url: url,
                                                token: token,
                                                auth0ClientInfo: auth0ClientInfo,
                                                logger: logger,
                                                dpop: dpop)
    }

    /// Default implementation of ``MyAccount/consents`` for types outside the SDK that conform to ``MyAccount``.
    ///
    /// This API is currently in Early Access and might change before General Availability.
    ///
    /// The client returned by ``myAccount(token:domain:session:)`` implements this property and calls the
    /// My Account API. This default implementation sends no request: the requests of the returned client fail with a
    /// ``MyAccountError`` whose ``MyAccountError/code`` is `a0.sdk.internal_error.not_implemented`. Implement the
    /// property in your conforming type to support it.
    ///
    /// - Returns: A client whose requests fail with a ``MyAccountError``.
    var consents: MyAccountConsents {
        return NotImplementedConsents(url: url,
                                      token: token,
                                      auth0ClientInfo: auth0ClientInfo,
                                      logger: logger,
                                      dpop: dpop)
    }

}
#endif
