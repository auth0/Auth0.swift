import Foundation
import Combine
import Quick
import Nimble
import SimpleKeychain
#if WEB_AUTH_PLATFORM
import LocalAuthentication
#endif

@testable import Auth0

private let AccessToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let NewAccessToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let TokenType = "bearer"
private let NewTokenType = "DPoP"
private let IssuedTokenType = "urn:auth0:params:oauth:token-type:session_transfer_token"
private let IdToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let NewIdToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let RefreshToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let NewRefreshToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let Audience = "https://example.com/api"
private let Scope = "openid profile email"
private let NewScope = "openid profile email phone"
private let ExpiresIn: TimeInterval = 3600
private let ValidTTL = Int(ExpiresIn - 1000)
private let InvalidTTL = Int(ExpiresIn + 1000)
private let Timeout: NimbleTimeInterval = .seconds(2)
private let ClientId = "CLIENT_ID"
private let Domain = "samples.auth0.com"
private let SessionTransferAudience = "urn:\(Domain):session_transfer"
private let ExpiredToken = "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiIiLCJpYXQiOjE1NzE4NTI0NjMsImV4cCI6MTU0MDIzMDA2MywiYXVkIjoiYXVkaWVuY2UiLCJzdWIiOiIxMjM0NSJ9.Lcz79P1AFAZDI4Yr1teFapFVAmBbdfhGBGbj9dQVeRM"
private let ValidToken = "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJ0ZXN0IiwiaWF0IjoxNTcxOTExNTkyLCJleHAiOjE5MTg5ODAzOTIsImF1ZCI6ImF1ZGllbmNlIiwic3ViIjoic3VifDEyMyJ9.uLNF8IpY6cJTY-RyO3CcqLpCaKGaVekR-DTDoQTlnPk" // Token is valid until 2030
private let SessionExpiryLeeway = 30

/// Builds an unsigned JWT string containing a `session_expiry` claim.
/// JWTDecode does not validate signatures, so the signature part can be arbitrary for unit tests.
private func makeIdTokenWithSessionExpiry(_ sessionExpiry: Int) -> String {
    return makeIdToken(sessionExpiry: sessionExpiry)
}

/// Builds an unsigned JWT string containing a fractional (Double) `session_expiry` claim.
private func makeIdTokenWithFractionalSessionExpiry(_ sessionExpiry: Double) -> String {
    return makeIdToken(sessionExpiry: sessionExpiry)
}

private func makeIdToken(sessionExpiry: Any) -> String {
    let headerJSON = try! JSONSerialization.data(withJSONObject: ["typ": "JWT", "alg": "HS256"])
    let payloadJSON = try! JSONSerialization.data(withJSONObject: [
        "iss": "test", "sub": "sub|123", "aud": "audience",
        "iat": Int(Date().timeIntervalSince1970),
        "exp": Int(Date().timeIntervalSince1970) + 3600,
        "session_expiry": sessionExpiry
    ])
    let header = headerJSON.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    let payload = payloadJSON.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "\(header).\(payload).fakesig"
}

class CredentialsManagerSpec: QuickSpec {

    override class func spec() {

        let authentication = Auth0.authentication(clientId: ClientId, domain: Domain)
        var credentialsManager: CredentialsManager!
        var credentials: Credentials!
        var apiCredentials: APICredentials!

        beforeEach {
            credentialsManager = CredentialsManager(authentication: authentication)
            credentials = Credentials(accessToken: AccessToken,
                                      tokenType: TokenType,
                                      idToken: IdToken,
                                      refreshToken: RefreshToken,
                                      expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                      scope: Scope)
            apiCredentials = APICredentials(accessToken: AccessToken,
                                            tokenType: TokenType,
                                            expiresAt: Date(timeIntervalSinceNow: -ExpiresIn),
                                            scope: Scope)

            URLProtocol.registerClass(StubURLProtocol.self)
        }

        afterEach {
            NetworkStub.clearStubs()
            URLProtocol.unregisterClass(StubURLProtocol.self)
        }

        describe("storage under the default key") {

            afterEach {
                try? credentialsManager.clear()
            }

            it("should store credentials in keychain") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
            }

            it("should clear credentials in keychain") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect { try credentialsManager.clear() }.toNot(throwError())
            }

            it("should fail to clear credentials") {
                expect { try credentialsManager.clear() }.to(throwError())
            }

        }

        describe("storage under multiple keys") {
            let audiences = ["https://example.com/api1", "https://example.com/api2"]

            beforeEach {
                apiCredentials = APICredentials(accessToken: AccessToken,
                                                tokenType: TokenType,
                                                expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                                scope: "scope")
            }

            afterEach {
                audiences.forEach { audience in
                    try? credentialsManager.clear(forAudience: audience)
                }
            }

            it("should store credentials in keychain") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                audiences.forEach { audience in
                    expect { try credentialsManager.store(apiCredentials: apiCredentials, forAudience: audience) }.toNot(throwError())
                    expect(fetchAPICredentials(forAudience: audience, from: store)).toNot(beNil())
                    expect(fetchCredentials(from: store)).to(beNil())
                }
            }

            it("should clear credentials in keychain") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                audiences.forEach { audience in
                    expect { try credentialsManager.store(apiCredentials: apiCredentials, forAudience: audience) }.toNot(throwError())
                    expect { try credentialsManager.clear(forAudience: audience) }.toNot(throwError())
                    expect(fetchAPICredentials(forAudience: audience, from: store)).to(beNil())
                }
            }

            it("should fail to clear credentials") {
                audiences.forEach { audience in
                    expect { try credentialsManager.clear(forAudience: audience) }.to(throwError())
                }
            }

        }

        describe("storage with scoped keys") {

            afterEach {
                try? credentialsManager.clear(forAudience: Audience)
                try? credentialsManager.clear(forAudience: Audience, scope: Scope)
                try? credentialsManager.clear(forAudience: Audience, scope: NewScope)
                try? credentialsManager.clear(forAudience: Audience, scope: "read write")
                try? credentialsManager.clear(forAudience: Audience, scope: "read")
            }

            it("should store api credentials without scope using audience as key") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                expect { try credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience) }.toNot(throwError())
                expect(fetchAPICredentials(forAudience: Audience, from: store)).toNot(beNil())
            }

            it("should store api credentials with scope using compound key") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                expect { try credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: "read write") }.toNot(throwError())
              
                expect(fetchAPICredentials(forAudience: Audience, forScope: "read write", from: store)).toNot(beNil())
            }

            it("should store credentials for same audience with different scopes separately") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                let apiCredentials1 = APICredentials(accessToken: "token1", tokenType: TokenType, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: "read")
                let apiCredentials2 = APICredentials(accessToken: "token2", tokenType: TokenType, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: "write")

                expect { try credentialsManager.store(apiCredentials: apiCredentials1, forAudience: Audience, forScope: "read") }.toNot(throwError())
                expect { try credentialsManager.store(apiCredentials: apiCredentials2, forAudience: Audience, forScope: "write") }.toNot(throwError())

                // Both should exist
                let retrieved1 = fetchAPICredentials(forAudience: Audience, forScope: "read", from: store)
                let retrieved2 = fetchAPICredentials(forAudience: Audience, forScope: "write", from: store)
                expect(retrieved1?.accessToken) == "token1"
                expect(retrieved2?.accessToken) == "token2"
            }

            it("should clear api credentials only for specified scope") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: "read")

                try? credentialsManager.clear(forAudience: Audience, scope: "read")

                expect(fetchAPICredentials(forAudience: Audience, from: store)).toNot(beNil())
                
                expect(fetchAPICredentials(forAudience: Audience, forScope: "read", from: store)).to(beNil())
            }

            it("should not clear scoped credentials when clearing without scope") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: "read")

                try? credentialsManager.clear(forAudience: Audience)

                expect(fetchAPICredentials(forAudience: Audience, from: store)).to(beNil())
                expect(fetchAPICredentials(forAudience: Audience, forScope: "read", from: store)).toNot(beNil())
            }

        }

        describe("clearAll") {

            afterEach {
                try? credentialsManager.clearAll()
            }

            it("should clear all credentials from keychain") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect { try credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience) }.toNot(throwError())

                expect { try credentialsManager.clearAll() }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beFalse())
                expect(fetchAPICredentials(forAudience: Audience, from: store)).to(beNil())
            }

            it("should not throw when keychain is already empty") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)

                expect { try credentialsManager.clearAll() }.toNot(throwError())
            }

            it("should throw when storage fails") {
                class FailingStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data { throw SimpleKeychainError.itemNotFound }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                    func deleteAllEntries() throws {
                        throw NSError(domain: "test", code: -1)
                    }
                }

                credentialsManager = CredentialsManager(authentication: authentication, storage: FailingStore())
                expect { try credentialsManager.clearAll() }.to(throwError())
            }

        }

        describe("custom storage") {

            class CustomStore: CredentialsStorage {
                var store: [String: Data] = [:]
                func getEntry(forKey key: String) throws -> Data {
                    guard let data = store[key] else {
                        throw SimpleKeychainError.itemNotFound
                    }
                    return data
                }
                func setEntry(_ data: Data, forKey key: String) throws {
                    store[key] = data
                }
                func deleteEntry(forKey key: String) throws {
                    store[key] = nil
                }
                func deleteAllEntries() throws {
                    store.removeAll()
                }
            }

            beforeEach {
                credentialsManager = CredentialsManager(authentication: authentication, storage: CustomStore());
            }

            afterEach {
                try? credentialsManager.clear()
            }

            it("should store credentials in custom store") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beTrue())
            }

            it("should clear credentials from custom store") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect { try credentialsManager.clear() }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beFalse())
            }
        }

        describe("custom keychain") {
            let storage = SimpleKeychain(service: "test_service")

            beforeEach {
                credentialsManager = CredentialsManager(authentication: authentication,
                                                        storage: storage)
            }

            it("custom keychain should successfully set and clear credentials") {
                try? credentialsManager.store(credentials: credentials)
                expect { try storage.data(forKey: "credentials") }.toNot(beNil())
                try? credentialsManager.clear()
                expect { try storage.data(forKey: "credentials") }.to(throwError(SimpleKeychainError.itemNotFound))
            }
        }

        describe("storage error handling") {

            it("should throw when store(credentials:) encounters a write error") {
                class FailingWriteStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {
                        throw SimpleKeychainError.interactionNotAllowed
                    }
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingWriteStore())
                expect { try failingManager.store(credentials: credentials) }.to(throwError(SimpleKeychainError.interactionNotAllowed))
            }

            it("should yield noCredentials error in revoke when there are no credentials stored") {
                class EmptyStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let emptyManager = CredentialsManager(authentication: authentication, storage: EmptyStore())
                waitUntil(timeout: Timeout) { done in
                    emptyManager.revoke { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .noCredentials, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

            it("should throw clearFailed when clear() fails in revoke with no refresh token") {
                class FailingDeleteStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        return encodeCredentials(Credentials(accessToken: AccessToken,
                                                             idToken: IdToken,
                                                             refreshToken: nil))
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {
                        throw SimpleKeychainError.interactionNotAllowed
                    }
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingDeleteStore())
                waitUntil(timeout: Timeout) { done in
                    failingManager.revoke { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .clearFailed, cause: SimpleKeychainError.interactionNotAllowed)))
                        done()
                    }
                }
            }

            it("should throw storeFailed when store(apiCredentials:) encounters a write error") {
                class FailingWriteStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {
                        throw SimpleKeychainError.interactionNotAllowed
                    }
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingWriteStore())
                let apiCreds = APICredentials(accessToken: AccessToken,
                                              tokenType: TokenType,
                                              expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                              scope: Scope)
                expect { try failingManager.store(apiCredentials: apiCreds, forAudience: Audience) }.to(throwError())
            }

            it("should throw unknown error with cause when storage throws") {
                class FailingReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingReadStore())
                var thrownError: CredentialsManagerError?
                expect {
                    try failingManager.userProfile()
                }.to(throwError { error in
                    thrownError = error as? CredentialsManagerError
                })
                expect(thrownError?.code) == CredentialsManagerError.Code.unknown
                expect(thrownError?.cause).notTo(beNil())
            }

            it("should return false for hasValid when storage throws") {
                class FailingReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingReadStore())
                expect(failingManager.hasValid()).to(beFalse())
            }

            it("should return false for canRenew when storage throws") {
                class FailingReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingReadStore())
                expect(failingManager.canRenew()).to(beFalse())
            }

            it("should yield renewFailed error in credentials() when storage throws on read") {
                class FailingReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingReadStore())
                waitUntil(timeout: Timeout) { done in
                    failingManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .renewFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

            it("should yield clearFailed when clear() throws after a successful token revocation") {
                class FailingDeleteAfterReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        return encodeCredentials(Credentials(accessToken: AccessToken,
                                                             idToken: IdToken,
                                                             refreshToken: RefreshToken))
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {
                        throw SimpleKeychainError.interactionNotAllowed
                    }
                }

                NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken]) },
                                    response: revokeTokenResponse())
                let failingManager = CredentialsManager(authentication: authentication,
                                                        storage: FailingDeleteAfterReadStore())
                waitUntil(timeout: Timeout) { done in
                    failingManager.revoke { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .clearFailed, cause: SimpleKeychainError.interactionNotAllowed)))
                        done()
                    }
                }
            }

            it("should yield ssoExchangeFailed error in ssoCredentials() when storage throws on read") {
                class FailingReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingReadStore())
                waitUntil(timeout: Timeout) { done in
                    failingManager.ssoCredentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .ssoExchangeFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

            it("should yield apiExchangeFailed error in apiCredentials() when storage throws on read") {
                class FailingReadStore: CredentialsStorage {
                    func getEntry(forKey key: String) throws -> Data {
                        throw SimpleKeychainError.itemNotFound
                    }
                    func setEntry(_ data: Data, forKey key: String) throws {}
                    func deleteEntry(forKey key: String) throws {}
                }

                let failingManager = CredentialsManager(authentication: authentication, storage: FailingReadStore())
                waitUntil(timeout: Timeout) { done in
                    failingManager.apiCredentials(forAudience: Audience) { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .apiExchangeFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

        }

        describe("clearing and revoking refresh token") {

            beforeEach {
                try? credentialsManager.store(credentials: credentials)
                NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: revokeTokenResponse())
            }

            afterEach {
                try? credentialsManager.clear()
            }

            it("should clear credentials under the default key and revoke the refresh token") {
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.revoke { result in
                        expect(result).to(beSuccessful())
                        expect(credentialsManager.hasValid()).to(beFalse())
                        done()
                    }
                }
            }

            it("should return noCredentials error when there are no credentials stored") {
                try? credentialsManager.clear()

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.revoke { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .noCredentials, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }
            
            it("should not return an error when there is no refresh token, and clear credentials anyway") {
                let credentials = Credentials(accessToken: AccessToken,
                                              idToken: IdToken,
                                              expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                
                try? credentialsManager.store(credentials: credentials)
                
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.revoke { result in
                        expect(result).to(beSuccessful())
                        expect(credentialsManager.hasValid()).to(beFalse())
                        done()
                    }
                }
            }
            
            it("should return the failure when the token could not be revoked, and not clear credentials") {
                let cause = AuthenticationError(description: "Revoke failed", statusCode: 400)
                let expectedError = CredentialsManagerError(code: .revokeFailed, cause: cause)
                NetworkStub.clearStubs()
                NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: authFailure(code: "400", description: "Revoke failed"))
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.revoke { result in
                        expect(result).to(haveCredentialsManagerError(expectedError))
                        expect(credentialsManager.hasValid()).to(beTrue())
                        done()
                    }
                }
            }
            
            it("should include custom headers") {
                let key = "foo"
                let value = "bar"
                NetworkStub.addStub(condition: { $0.hasHeader(key, value: value)}, response: revokeTokenResponse())
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.revoke(headers: [key: value], { result in
                        expect(result).to(beSuccessful())
                        done()
                    })
                }
            }
        }

        describe("multi instances of credentials manager") {
            
            var secondaryCredentialsManager: CredentialsManager!
            var secondaryCredentials: Credentials!

            beforeEach {
                secondaryCredentialsManager = CredentialsManager(authentication: authentication, storeKey: "secondary_store")
                secondaryCredentials = Credentials(accessToken: "SecondaryAccessToken", tokenType: TokenType, idToken: "SecondaryIdToken", refreshToken: "SecondaryRefreshToken", expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
            }
            
            it("should store credentials into distinct locations") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect { try secondaryCredentialsManager.store(credentials: secondaryCredentials) }.toNot(throwError())
                                
                waitUntil(timeout: .seconds(200)) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentials(AccessToken, IdToken, RefreshToken))
                        done()
                    }
                }
                
                waitUntil(timeout: Timeout) { done in
                    secondaryCredentialsManager.credentials { result in
                        expect(result).to(haveCredentials("SecondaryAccessToken", "SecondaryIdToken", "SecondaryRefreshToken"))
                        done()
                    }
                }

            }
            
            it("should store new credentials") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
            }
            
            it("should share a space in the keychain when using the same store key") {

                credentialsManager = CredentialsManager(authentication: authentication, storeKey: "secondary_store")

                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentials(AccessToken, IdToken, RefreshToken))
                        done()
                    }
                }

                waitUntil(timeout: Timeout) { done in
                    secondaryCredentialsManager.credentials { result in
                        expect(result).to(haveCredentials(AccessToken, IdToken, RefreshToken))
                        done()
                    }
                }

            }

            afterEach {
                try? credentialsManager.clear()
                try? secondaryCredentialsManager.clear()
            }
            
        }

        describe("user") {
            
            afterEach {
                try? credentialsManager.clear()
            }

            it("should retrieve the user profile when there is an id token stored") {
                let credentials = Credentials(idToken: ValidToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect { try credentialsManager.userProfile() }.toNot(throwError())
            }

            it("should not retrieve the user profile when there are no credentials stored") {
                expect { try credentialsManager.userProfile() }.to(throwError())
            }

            it("should not retrieve the user profile when the id token is not a jwt") {
                let credentials = Credentials(accessToken: AccessToken, idToken: "not a jwt", expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                var thrownError: CredentialsManagerError?
                expect {
                    try credentialsManager.userProfile()
                }.to(throwError { error in
                    thrownError = error as? CredentialsManagerError
                })
                expect(thrownError?.code) == CredentialsManagerError.Code.unknown
                expect(thrownError?.cause).notTo(beNil())
            }
            
        }

        describe("validity") {

            afterEach {
                try? credentialsManager.clear()
            }

            it("should have valid credentials when stored under the default key and not expired") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beTrue())
            }

            it("should not have valid credentials when keychain is empty") {
                expect(credentialsManager.hasValid()).to(beFalse())
            }

            it("should have valid credentials when token valid") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beTrue())
            }

            it("should not have valid credentials when token expired") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beFalse())
            }

            it("should have valid credentials when the ttl is less than the token lifetime") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid(minTTL: ValidTTL)).to(beTrue())
            }

            it("should not have valid credentials when the ttl is greater than the token lifetime") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid(minTTL: InvalidTTL)).to(beFalse())
            }

        }

        describe("expiry") {

            it("should not expire soon when the min ttl is less than the at expiry") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect(credentialsManager.willExpire(credentials.expiresAt, within: ValidTTL)).to(beFalse())
            }

            it("should expire soon when the min ttl is greater than the at expiry") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect(credentialsManager.willExpire(credentials.expiresAt, within: InvalidTTL)).to(beTrue())
            }

            it("should not be expired when expiry of at is + 1 hour") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect(credentialsManager.hasExpired(credentials.expiresAt)).to(beFalse())
            }

            it("should be expired when expiry of at is - 1 hour") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                expect(credentialsManager.hasExpired(credentials.expiresAt)).to(beTrue())
            }

        }

        describe("renewability") {

            afterEach {
                try? credentialsManager.clear()
            }

            it("should have renewable credentials when stored under the default key and have a refresh token") {
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.canRenew()).to(beTrue())
            }

            it("should not have renewable credentials when keychain is empty") {
                expect(credentialsManager.canRenew()).to(beFalse())
            }

            it("should not have renewable credentials without a refresh token") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil)
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.canRenew()).to(beFalse())
            }

        }

        describe("scope") {

            it("should return true when the scope has changed") {
                let credentials = Credentials(scope: "openid email profile")
                expect(credentialsManager.hasScopeChanged(from: "openid email", to: credentials.scope)).to(beTrue())
            }

            it("should return false when the scope has not changed") {
                let credentials = Credentials(scope: "openid email")
                expect(credentialsManager.hasScopeChanged(from: "openid email", to: credentials.scope)).to(beFalse())
                expect(credentialsManager.hasScopeChanged(from: "email openid", to: credentials.scope)).to(beFalse())
            }

        }

        describe("id token") {

            afterEach {
                try? credentialsManager.clear()
            }

            it("should be valid when at valid and id token expired") {
                let credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: ExpiredToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                expect { try credentialsManager.store(credentials: credentials) }.toNot(throwError())
                expect(credentialsManager.hasValid()).to(beTrue())
            }

        }

        describe("retrieval of credentials") {

            beforeEach {
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: nil, expiresAt: ExpiresIn * 2))
            }

            afterEach {
                try? credentialsManager.clear()
            }

            it("should error when there are no credentials stored") {
                try? credentialsManager.clear()

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .renewFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

            it("should error when there is no refresh token") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .noRefreshToken)))
                        done()
                    }
                }
            }

            it("should return original credentials as not expired") {
                try? credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentials())
                        done()
                    }
                }
            }

            #if os(iOS) || os(visionOS)
            context("require biometrics") {

                it("should error when biometrics are unavailable") {
                    let expectedError = CredentialsManagerError(code: .biometricsFailed, cause: LAError(.biometryNotAvailable))
                    credentialsManager.enableBiometrics(withTitle: "Auth Title", cancelTitle: "Cancel Title", fallbackTitle: "Fallback Title")
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentialsManagerError(expectedError))
                            done()
                        }
                    }
                }

                it("should error when biometric validation fails") {
                    let laContext = MockLAContext()
                    let bioAuth = BioAuthentication(authContext: laContext, evaluationPolicy: .deviceOwnerAuthenticationWithBiometrics, title: "Auth Title")
                    let cause = LAError(.appCancel)
                    let expectedError = CredentialsManagerError(code: .biometricsFailed, cause: cause)
                    laContext.replyError = cause
                    credentialsManager.bioAuth = bioAuth
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentialsManagerError(expectedError))
                            done()
                        }
                    }
                }

                it("should yield new credentials when biometric validation succeeds") {
                    let laContext = MockLAContext()
                    let bioAuth = BioAuthentication(authContext: laContext, evaluationPolicy: .deviceOwnerAuthenticationWithBiometrics, title: "Biometric Auth")
                    credentialsManager.bioAuth = bioAuth
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, RefreshToken))
                            done()
                        }
                    }
                }

            }
            #endif

            context("renewal of credentials") {

                it("should yield new credentials without refresh token rotation") {
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, RefreshToken))
                            done()
                        }
                    }
                }
                
                it("should yield new credentials with refresh token rotation") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            done()
                        }
                    }
                }

                it("should store new credentials") {
                    let store = SimpleKeychain()
                    credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(beSuccessful())
                            let storedCredentials = fetchCredentials(from: store)
                            expect(storedCredentials?.accessToken) == NewAccessToken
                            expect(storedCredentials?.idToken) == NewIdToken
                            expect(storedCredentials?.refreshToken) == RefreshToken
                            done()
                        }
                    }
                }

                it("should yield error on failed renewal") {
                    NetworkStub.clearStubs()
                    let cause = AuthenticationError(info: ["error": "invalid_request", "error_description": "missing_params"], statusCode: 400)
                    let expectedError = CredentialsManagerError(code: .renewFailed, cause: cause)
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authFailure(code: "invalid_request", description: "missing_params"))
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentialsManagerError(expectedError))
                            done()
                        }
                    }
                }

                it("should yield error on failed store") {
                    class MockStore: CredentialsStorage {
                        func getEntry(forKey: String) throws -> Data {
                            return encodeCredentials(Credentials(refreshToken: RefreshToken))
                        }
                        func setEntry(_ data: Data, forKey: String) throws {
                            throw SimpleKeychainError.interactionNotAllowed
                        }
                        func deleteAllEntries() throws {}
                        func deleteEntry(forKey: String) throws {}
                    }

                    credentialsManager = CredentialsManager(authentication: authentication, storage: MockStore())
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .storeFailed, cause: SimpleKeychainError.interactionNotAllowed)))
                            done()
                        }
                    }
                }

                it("renewal request should include custom parameters") {
                    let someId = UUID().uuidString
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "some_id": someId]) }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(parameters: ["some_id": someId]) { result in
                            expect(result).to(beSuccessful())
                            done()
                        }
                    }
                }

                it("renewal request should include custom headers") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasHeader(key, value: value) }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(headers: [key: value]) { result in
                            expect(result).to(beSuccessful())
                            done()
                        }
                    }
                }
            }

            context("forced renewal of credentials") {

                beforeEach {
                    try? credentialsManager.store(credentials: credentials)
                }

                it("should not yield new credentials by default") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(AccessToken, IdToken))
                            done()
                        }
                    }
                }

                it("should not yield new credentials without a new scope") {
                    credentials = Credentials(accessToken: AccessToken, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: "openid profile")
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(withScope: nil) { result in
                            expect(result).to(haveCredentials(AccessToken, IdToken))
                            done()
                        }
                    }
                }

                it("should not yield new credentials with the same scope") {
                    credentials = Credentials(accessToken: AccessToken,  idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: "openid profile")
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(withScope: "openid profile") { result in
                            expect(result).to(haveCredentials(AccessToken, IdToken))
                            done()
                        }
                    }
                }

                it("should yield new credentials with a new scope") {
                    credentials = Credentials(accessToken: AccessToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: "openid profile")
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(withScope: "openid profile offline_access") { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken))
                            done()
                        }
                    }
                }

                it("should not yield new credentials with a min ttl less than its expiry") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(minTTL: ValidTTL) { result in
                            expect(result).to(haveCredentials(AccessToken, IdToken))
                            done()
                        }
                    }
                }

                it("should yield new credentials with a min ttl greater than its expiry") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(minTTL: InvalidTTL) { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken))
                            done()
                        }
                    }
                }

                it("should fail to yield new credentials with a min ttl greater than its expiry") {
                    NetworkStub.clearStubs()
                    let minTTL = 100_000
                    // The dates are not mocked, so they won't match exactly
                    let expectedError = CredentialsManagerError(code: .largeMinTTL(minTTL: minTTL, lifetime: Int(ExpiresIn - 1)))
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials(minTTL: minTTL) { result in
                            expect(result).to(haveCredentialsManagerError(expectedError))
                            done()
                        }
                    }
                }

                it("should renew credentials with default minTTL when expiring within 60 seconds") {
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: 30), scope: Scope)
                    try? credentialsManager.store(credentials: credentials)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken))
                            done()
                        }
                    }
                }

                it("should not renew credentials with default minTTL when expiring after 60 seconds") {
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: 120), scope: Scope)
                    try? credentialsManager.store(credentials: credentials)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(AccessToken, IdToken))
                            done()
                        }
                    }
                }

            }

            context("serial renewal of credentials from same thread") {

                it("should yield the stored credentials after the previous renewal operation succeeded") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))

                    credentials = Credentials(refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))

                            NetworkStub.clearStubs()
                        }
                        credentialsManager.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            done()
                        }
                    }
                }

                it("should renew the credentials after the previous renewal operation failed") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])
                    }, response: apiFailureResponse())

                    credentials = Credentials(refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(result).to(beUnsuccessful())

                            NetworkStub.clearStubs()
                            NetworkStub.addStub(condition: {
                                $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "request": "second"])
                            }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                        }
                        credentialsManager.credentials(parameters: ["request": "second"]) { result in
                            expect(result).to(haveCredentials())
                            done()
                        }
                    }
                }

            }

            context("serial renewal of credentials from different threads") {

                it("should yield the stored credentials after the previous renewal operation succeeded") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "request": "first"])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))

                    credentials = Credentials(refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        DispatchQueue.global(qos: .userInitiated).sync {
                            credentialsManager.credentials(parameters: ["request": "first"]) { result in
                                expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            }
                        }

                        DispatchQueue.global(qos: .background).sync {
                            credentialsManager.credentials { result in
                                expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                                done()
                            }
                        }
                    }
                }

                it("should renew the credentials after the previous renewal operation failed") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])
                    }, response: apiFailureResponse())

                    credentials = Credentials(refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        DispatchQueue.global(qos: .userInitiated).sync {
                            credentialsManager.credentials { result in
                                expect(result).to(beUnsuccessful())

                                NetworkStub.clearStubs()
                                NetworkStub.addStub(condition: {
                                    $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "request": "second"])
                                }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                            }
                        }

                        DispatchQueue.global(qos: .background).sync {
                            credentialsManager.credentials(parameters: ["request": "second"]) { result in
                                expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                                done()
                            }
                        }
                    }
                }
            }

        }

        describe("session_expiry enforcement") {

            afterEach {
                try? credentialsManager.clear()
            }

            it("should return credentials when session_expiry is in the future") {
                let futureExpiry = Int(Date().timeIntervalSince1970) + 7200
                let idToken = makeIdTokenWithSessionExpiry(futureExpiry)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should return sessionExpired error when session_expiry is in the past even with a valid access token") {
                let pastExpiry = Int(Date().timeIntervalSince1970) - 3600
                let idToken = makeIdTokenWithSessionExpiry(pastExpiry)
                // Access token is still valid — session check must fire before the validity early-return
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

            it("should return sessionExpired error when session_expiry is in the past and access token is also expired") {
                let pastExpiry = Int(Date().timeIntervalSince1970) - 3600
                let idToken = makeIdTokenWithSessionExpiry(pastExpiry)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

            it("should return sessionExpired error when session_expiry is within the 30s leeway") {
                let almostExpiry = Int(Date().timeIntervalSince1970) + (SessionExpiryLeeway - 1)
                let idToken = makeIdTokenWithSessionExpiry(almostExpiry)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

            it("should return credentials when session_expiry is absent from the id token") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should fail open and return credentials when session_expiry is zero") {
                let idToken = makeIdTokenWithSessionExpiry(0)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should fail open and return credentials when session_expiry is a millisecond timestamp") {
                // A ms-precision timestamp (13 digits) looks ~year 33658 in seconds; must be rejected
                let msTimestamp = Int(Date().timeIntervalSince1970) * 1000
                let idToken = makeIdTokenWithSessionExpiry(msTimestamp)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should succeed after renewal when new id token contains a future session_expiry") {
                let futureExpiry = Int(Date().timeIntervalSince1970) + 7200
                let newIdToken = makeIdTokenWithSessionExpiry(futureExpiry)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: newIdToken, refreshToken: nil, expiresAt: ExpiresIn))

                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should succeed after renewal when new id token has no session_expiry claim") {
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: nil, expiresAt: ExpiresIn))

                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should honor a fractional session_expiry value by truncating it") {
                let pastExpiry = Int(Date().timeIntervalSince1970) - 3600
                // Build a token with a fractional session_expiry; it must be truncated, not dropped.
                let idToken = makeIdTokenWithFractionalSessionExpiry(Double(pastExpiry) + 0.75)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

            it("should clear stored credentials when the session ceiling is reached") {
                let store = SimpleKeychain(service: "test_session_expiry_clear")
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                let pastExpiry = Int(Date().timeIntervalSince1970) - 3600
                let idToken = makeIdTokenWithSessionExpiry(pastExpiry)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        expect(fetchCredentials(from: store)).to(beNil())
                        expect { try store.data(forKey: "credentials_session_expiry") }.to(throwError(SimpleKeychainError.itemNotFound))
                        done()
                    }
                }
            }

            it("should succeed when a renewed id token carries a future session_expiry") {
                // Stored token: valid session ceiling, expired access token → renewal is triggered.
                // The renewed token re-emits a *later* ceiling; the pinned value must not be raised.
                let store = SimpleKeychain(service: "test_session_expiry_pin_not_raised")
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                let pinnedExpiry = Int(Date().timeIntervalSince1970) + 7200
                let storedIdToken = makeIdTokenWithSessionExpiry(pinnedExpiry)
                let renewedIdToken = makeIdTokenWithSessionExpiry(pinnedExpiry + 3600)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: renewedIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))

                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: storedIdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -1))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        // Pinned value must still be the original, not the later one from the renewal.
                        let stored = try? store.data(forKey: "credentials_session_expiry")
                        let pinned = stored.flatMap { String(data: $0, encoding: .utf8) }.flatMap { Int($0) }
                        expect(pinned) == pinnedExpiry
                        done()
                    }
                }
            }

            it("should still enforce the pinned ceiling when a renewed id token omits the session_expiry claim") {
                // Stored token: valid session ceiling, expired access token → renewal succeeds with no claim.
                // The pinned Keychain value must keep the ceiling in force on the next credentials() call.
                let store = SimpleKeychain(service: "test_session_expiry_pin_survives_omit")
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                let pastExpiry = Int(Date().timeIntervalSince1970) - 100
                let storedIdToken = makeIdTokenWithSessionExpiry(pastExpiry)
                // First store pins the ceiling.
                try! credentialsManager.store(credentials: Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: storedIdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn)))

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        // Ceiling already passed — pinned value enforces it even though the stored ID
                        // token is the original one; no renewal is attempted.
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

            it("should fail open and return credentials when session_expiry is negative") {
                let idToken = makeIdTokenWithSessionExpiry(-3600)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should fail open and return credentials when session_expiry is a non-numeric string") {
                let idToken = makeIdToken(sessionExpiry: "not-a-number")
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should keep the pinned ceiling in the Keychain after a renewal whose id token has no claim") {
                // After renewal the renewed token has no session_expiry claim, but the Keychain-pinned
                // value must be untouched — storeRenewed() must not overwrite or delete it.
                let store = SimpleKeychain(service: "test_session_expiry_pin_after_renewal_no_claim")
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                let futureExpiry = Int(Date().timeIntervalSince1970) + 7200
                let storedIdToken = makeIdTokenWithSessionExpiry(futureExpiry)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))

                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: storedIdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -1))
                try! credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.credentials { result in
                        expect(result).to(beSuccessful())
                        // Pinned value must still be present and unchanged after the renewal.
                        let stored = try? store.data(forKey: "credentials_session_expiry")
                        let pinned = stored.flatMap { String(data: $0, encoding: .utf8) }.flatMap { Int($0) }
                        expect(pinned) == futureExpiry
                        done()
                    }
                }
            }

            it("should return sessionExpired from ssoCredentials when the ceiling is reached") {
                let pastExpiry = Int(Date().timeIntervalSince1970) - 3600
                let idToken = makeIdTokenWithSessionExpiry(pastExpiry)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                // No stub is registered: the refresh-token grant must never be exchanged past the ceiling.
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

            it("should return sessionExpired from apiCredentials when the ceiling is reached") {
                let pastExpiry = Int(Date().timeIntervalSince1970) - 3600
                let idToken = makeIdTokenWithSessionExpiry(pastExpiry)
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: idToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: ExpiresIn))
                try! credentialsManager.store(credentials: credentials)

                // No stub is registered: the refresh-token grant must never be exchanged past the ceiling.
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.apiCredentials(forAudience: Audience) { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .sessionExpired)))
                        done()
                    }
                }
            }

        }

        describe("concurrent credentials retrieval") {

            beforeEach {
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
            }

            afterEach {
                try? credentialsManager.clear()
            }
            
            it("should handle multiple concurrent credentials() calls from the same instance") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                
                let callCount = 5
                let group = DispatchGroup()
                var results: [Result<Credentials, CredentialsManagerError>] = []
                let resultsLock = NSLock()
                
                for _ in 1...callCount {
                    group.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        credentialsManager.credentials { result in
                            resultsLock.lock()
                            results.append(result)
                            resultsLock.unlock()
                            group.leave()
                        }
                    }
                }
                
                waitUntil(timeout: Timeout) { done in
                    group.notify(queue: .main) {
                        // All calls should succeed
                        expect(results.count) == callCount
                        
                        for result in results {
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                        }
                        
                        done()
                    }
                }
            }
            
            it("should handle multiple concurrent credentials() calls from different instances") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                
                let callCount = 5
                let group = DispatchGroup()
                var results: [Result<Credentials, CredentialsManagerError>] = []
                let resultsLock = NSLock()
                
                for _ in 1...callCount {
                    group.enter()
                    DispatchQueue.global(qos: .userInitiated).async {
                        // Create a NEW instance for each thread
                        let manager = CredentialsManager(authentication: authentication)
                        manager.credentials { result in
                            resultsLock.lock()
                            results.append(result)
                            resultsLock.unlock()
                            group.leave()
                        }
                    }
                }
                
                waitUntil(timeout: Timeout) { done in
                    group.notify(queue: .main) {
                        // All calls should succeed with synchronization barrier
                        expect(results.count) == callCount
                        
                        for result in results {
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                        }
                        
                        done()
                    }
                }
            }
        }
        
        describe("concurrent credentials retrieval with async/await") {
            
            beforeEach {
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
            }

            afterEach {
                try? credentialsManager.clear()
            }
            
            it("should handle multiple concurrent async credentials() calls from the same instance") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                
                waitUntil(timeout: Timeout) { done in
                    Task {
                        let callCount = 5
                        
                        // Launch multiple concurrent tasks
                        await withTaskGroup(of: Result<Credentials, CredentialsManagerError>.self) { group in
                            for _ in 1...callCount {
                                group.addTask {
                                    do {
                                        let creds = try await credentialsManager.credentials()
                                        return .success(creds)
                                    } catch let error as CredentialsManagerError {
                                        return .failure(error)
                                    } catch {
                                        return .failure(CredentialsManagerError(code: .revokeFailed, cause: error))
                                    }
                                }
                            }
                            
                            var results: [Result<Credentials, CredentialsManagerError>] = []
                            for await result in group {
                                results.append(result)
                            }
                            
                            // All calls should succeed
                            expect(results.count) == callCount
                            
                            for result in results {
                                expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            }
                        }
                        
                        done()
                    }
                }
            }
            
            it("should handle multiple concurrent async credentials() calls from different instances") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                
                waitUntil(timeout: Timeout) { done in
                    Task {
                        let callCount = 5
                        
                        // Launch multiple concurrent tasks with different instances
                        await withTaskGroup(of: Result<Credentials, CredentialsManagerError>.self) { group in
                            for _ in 1...callCount {
                                group.addTask {
                                    // Create a NEW instance for each task
                                    let manager = CredentialsManager(authentication: authentication)
                                    do {
                                        let creds = try await manager.credentials()
                                        return .success(creds)
                                    } catch let error as CredentialsManagerError {
                                        return .failure(error)
                                    } catch {
                                        return .failure(CredentialsManagerError(code: .revokeFailed, cause: error))
                                    }
                                }
                            }
                            
                            var results: [Result<Credentials, CredentialsManagerError>] = []
                            for await result in group {
                                results.append(result)
                            }
                            
                            // All calls should succeed with synchronization barrier
                            expect(results.count) == callCount
                            
                            for result in results {
                                expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            }
                        }
                        
                        done()
                    }
                }
            }
        }

        describe("retry mechanism for credential renewal") {
            var credentialsManagerWithRetry: CredentialsManager!
            
            beforeEach {
                credentialsManagerWithRetry = CredentialsManager(authentication: authentication, maxRetries: 2)
                credentials = Credentials(refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManagerWithRetry.store(credentials: credentials)
            }
            
            afterEach {
                try? credentialsManagerWithRetry.clear()
            }
            
            context("network errors") {
                
                it("should retry on timeout error and eventually succeed") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return networkErrorResponse(code: .timedOut)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 2
                            done()
                        }
                    }
                }
                
                it("should retry on network connection lost error") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return networkErrorResponse(code: .networkConnectionLost)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 2
                            done()
                        }
                    }
                }
                
                it("should retry on secure connection failed error") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return networkErrorResponse(code: .secureConnectionFailed)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 2
                            done()
                        }
                    }
                }
                
                it("should retry on not connected to internet error") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return networkErrorResponse(code: .notConnectedToInternet)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 2
                            done()
                        }
                    }
                }
                
                it("should fail after exhausting all retries on network errors") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        return networkErrorResponse(code: .timedOut)(request)
                    }
                    
                    waitUntil(timeout: .seconds(10)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(beUnsuccessful())
                            expect(attemptCount) == 3 // Initial + 2 retries
                            done()
                        }
                    }
                }
            }
            
            context("rate limiting errors") {
                
                it("should retry on 429 error and eventually succeed") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return rateLimitErrorResponse()(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 2
                            done()
                        }
                    }
                }
                
                it("should fail after exhausting all retries on 429 errors") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        return rateLimitErrorResponse()(request)
                    }
                    
                    waitUntil(timeout: .seconds(10)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(beUnsuccessful())
                            expect(attemptCount) == 3 // Initial + 2 retries
                            done()
                        }
                    }
                }
            }
            
            context("server errors") {
                
                it("should retry on 500 error and eventually succeed") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return serverErrorResponse()(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 2
                            done()
                        }
                    }
                }
                
                it("should fail after exhausting all retries on server errors") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        return serverErrorResponse()(request)
                    }
                    
                    waitUntil(timeout: .seconds(10)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(beUnsuccessful())
                            expect(attemptCount) == 3 // Initial + 2 retries
                            done()
                        }
                    }
                }
            }
            
            context("non-retryable errors") {
                
                it("should not retry on authentication errors") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        return authFailure(code: "invalid_grant", description: "Invalid refresh token")(request)
                    }
                    
                    waitUntil(timeout: .seconds(3)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(beUnsuccessful())
                            expect(attemptCount) == 1 // Should not retry
                            done()
                        }
                    }
                }
                
                it("should not retry on unauthorized errors") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        return apiFailureResponse(json: ["error": "unauthorized", "error_description": "Unauthorized"], statusCode: 401)(request)
                    }
                    
                    waitUntil(timeout: .seconds(3)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(beUnsuccessful())
                            expect(attemptCount) == 1 // Should not retry
                            done()
                        }
                    }
                }
            }
            
            context("retry disabled") {
                
                it("should not retry when maxRetries is 0") {
                    var attemptCount = 0
                    let credentialsManagerNoRetry = CredentialsManager(authentication: authentication, maxRetries: 0)
                    try? credentialsManagerNoRetry.store(credentials: credentials)
                    
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        return networkErrorResponse(code: .timedOut)(request)
                    }
                    
                    waitUntil(timeout: .seconds(3)) { done in
                        credentialsManagerNoRetry.credentials { result in
                            expect(result).to(beUnsuccessful())
                            expect(attemptCount) == 1 // Should not retry
                            try? credentialsManagerNoRetry.clear()
                            done()
                        }
                    }
                }
            }
            
            context("exponential backoff") {
                
                it("should use exponential backoff between retries") {
                    var attemptCount = 0
                    var attemptTimestamps: [Date] = []
                    
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        attemptTimestamps.append(Date())
                        
                        if attemptCount < 3 {
                            return networkErrorResponse(code: .timedOut)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    waitUntil(timeout: .seconds(10)) { done in
                        credentialsManagerWithRetry.credentials { result in
                            expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                            expect(attemptCount) == 3
                            
                            // Verify exponential backoff delays.
                            // Only lower bounds and the exponential relationship are asserted: `asyncAfter` never
                            // fires before its deadline but may fire arbitrarily late under CI load, so asserting an
                            // upper bound on the wall-clock delay would be flaky.
                            if attemptTimestamps.count == 3 {
                                // First retry should be at least ~0.5s after the initial attempt.
                                let delay1 = attemptTimestamps[1].timeIntervalSince(attemptTimestamps[0])
                                expect(delay1).to(beGreaterThanOrEqualTo(0.4))


                                // Second retry should be at least ~1s after the first retry, and longer than the
                                // first delay (exponential growth).
                                let delay2 = attemptTimestamps[2].timeIntervalSince(attemptTimestamps[1])
                                expect(delay2).to(beGreaterThanOrEqualTo(0.8))
                                expect(delay2).to(beGreaterThan(delay1))


                            }
                            
                            done()
                        }
                        
                        
                    }
                }
            }
            
            context("async/await") {
                
                it("should retry on network errors with async/await") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return networkErrorResponse(code: .timedOut)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        Task {
                            do {
                                let creds = try await credentialsManagerWithRetry.credentials()
                                expect(creds.accessToken) == NewAccessToken
                                expect(attemptCount) == 2
                                done()
                            } catch {
                                fail("Should not fail: \(error)")
                                done()
                            }
                        }
                    }
                }
            }
            
            context("combine") {
                var cancellables: Set<AnyCancellable>!
                
                beforeEach {
                    cancellables = []
                }
                
                it("should retry on network errors with combine") {
                    var attemptCount = 0
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) }) { request in
                        attemptCount += 1
                        if attemptCount == 1 {
                            return networkErrorResponse(code: .timedOut)(request)
                        } else {
                            return authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn)(request)
                        }
                    }
                    
                    waitUntil(timeout: .seconds(5)) { done in
                        credentialsManagerWithRetry.credentials()
                            .sink(receiveCompletion: { completion in
                                if case .failure(let error) = completion {
                                    fail("Should not fail: \(error)")
                                }
                            }, receiveValue: { creds in
                                expect(creds.accessToken) == NewAccessToken
                                expect(attemptCount) == 2
                                done()
                            })
                            .store(in: &cancellables)
                    }
                }
            }
        }

        describe("retrieval of api credentials") {
            
            beforeEach {
                NetworkStub.addStub(condition: {
                    $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
            }
            
            afterEach {
                try? credentialsManager.clear()
                try? credentialsManager.clear(forAudience: Audience)
            }
            
            it("should error when there are no credentials stored") {
                try? credentialsManager.clear()
                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.apiCredentials(forAudience: Audience) { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .apiExchangeFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }
            
            it("should error when there is no refresh token") {
                credentials = Credentials(refreshToken: nil,
                                          expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.apiCredentials(forAudience: Audience) { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .noRefreshToken)))
                        done()
                    }
                }
            }
            
            it("should return original api credentials as not expired") {
                apiCredentials = APICredentials(accessToken: AccessToken,
                                                tokenType: TokenType,
                                                expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                                scope: Scope)
                try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.apiCredentials(forAudience: Audience) { result in
                        expect(result).to(haveAPICredentials(AccessToken, TokenType, Scope))
                        done()
                    }
                }
            }
            
            context("exchange for api credentials") {
                
                it("should exchange refresh token for new api credentials") {
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken, TokenType, ""))
                            done()
                        }
                    }
                }
                
                it("should store new api credentials") {
                    let store = SimpleKeychain()
                    credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(beSuccessful())
                            let storedCredentials = fetchAPICredentials(from: store)
                            expect(storedCredentials?.accessToken) == NewAccessToken
                            done()
                        }
                    }
                }
                
                it("should update existing api credentials without refresh token rotation") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              tokenType: NewTokenType,
                                              idToken: NewIdToken,
                                              refreshToken: nil,
                                              expiresAt: ExpiresIn,
                                              scope: NewScope))
                    
                    let store = SimpleKeychain()
                    credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken, NewTokenType, NewScope))
                            let storedCredentials = fetchCredentials(from: store)
                            expect(storedCredentials?.accessToken) == AccessToken
                            expect(storedCredentials?.tokenType) == TokenType
                            expect(storedCredentials?.idToken) == NewIdToken // Gets updated
                            expect(storedCredentials?.refreshToken) == RefreshToken // Does not get updated
                            expect(storedCredentials?.scope) == Scope
                            done()
                        }
                    }
                }
                
                it("should update existing api credentials with refresh token rotation") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              tokenType: NewTokenType,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn,
                                              scope: NewScope))
                    
                    let store = SimpleKeychain()
                    credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken, NewTokenType, NewScope))
                            let storedCredentials = fetchCredentials(from: store)
                            expect(storedCredentials?.accessToken) == AccessToken
                            expect(storedCredentials?.tokenType) == TokenType
                            expect(storedCredentials?.idToken) == NewIdToken // Gets updated
                            expect(storedCredentials?.refreshToken) == NewRefreshToken // Gets updated
                            expect(storedCredentials?.scope) == Scope
                            done()
                        }
                    }
                }
                
                it("should yield error on failed renewal") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authFailure(code: "invalid_request", description: "missing_params"))
                    
                    let cause = AuthenticationError(info: ["error": "invalid_request", "error_description": "missing_params"], statusCode: 400)
                    let expectedError = CredentialsManagerError(code: .apiExchangeFailed, cause: cause)
                    
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveCredentialsManagerError(expectedError))
                            done()
                        }
                    }
                }
                
                it("should yield error on failed store") {
                    class MockStore: CredentialsStorage {
                        func getEntry(forKey key: String) throws -> Data {
                            if key == Audience {
                                let apiCredentials = APICredentials(accessToken: AccessToken,
                                                                    tokenType: TokenType,
                                                                    expiresAt: Date(timeIntervalSinceNow: -ExpiresIn),
                                                                    scope: Scope)
                                return try apiCredentials.encode()
                            }
                            return encodeCredentials(Credentials(refreshToken: RefreshToken))
                        }
                        func setEntry(_ data: Data, forKey: String) throws {
                            throw SimpleKeychainError.interactionNotAllowed
                        }
                        func deleteAllEntries() throws {}
                        func deleteEntry(forKey: String) throws {}
                    }

                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    credentialsManager = CredentialsManager(authentication: authentication, storage: MockStore())

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .storeFailed, cause: SimpleKeychainError.interactionNotAllowed)))
                            done()
                        }
                    }
                }

                it("renewal request should include custom parameters") {
                    let key = "foo"
                    let value = "bar"

                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, key: value])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                    
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, parameters: [key: value]) { result in
                            expect(result).to(beSuccessful())
                            done()
                        }
                    }
                }
                
                it("renewal request should include custom headers") {
                    let key = "foo"
                    let value = "bar"

                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasHeader(key, value: value)
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                    
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, headers: [key: value]) { result in
                            expect(result).to(beSuccessful())
                            done()
                        }
                    }
                }
            }

            context("forced renewal of api credentials") {

                beforeEach {
                    apiCredentials = APICredentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                                    scope: Scope)
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                }

                it("should not yield new api credentials by default") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveAPICredentials(AccessToken))
                            done()
                        }
                    }
                }

                it("should not yield new api credentials with the same scope") {
                    apiCredentials = APICredentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                                    scope: "openid phone")
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: "openid phone")
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, scope: "openid phone") { result in
                            expect(result).to(haveAPICredentials(AccessToken))
                            done()
                        }
                    }
                }

                it("should yield new api credentials with a new scope") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, "scope": "openid email"])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                    apiCredentials = APICredentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    expiresAt: Date(timeIntervalSinceNow: ExpiresIn),
                                                    scope: "openid phone")
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: "openid phone")
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, scope: "openid email") { result in
                            expect(result).to(haveAPICredentials(NewAccessToken))
                            done()
                        }
                    }
                }

                it("should not yield new api credentials with a min ttl less than its expiry") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, minTTL: ValidTTL) { result in
                            expect(result).to(haveAPICredentials(AccessToken))
                            done()
                        }
                    }
                }

                it("should yield new api credentials with a min ttl greater than its expiry") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn * 2))
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, minTTL: InvalidTTL) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken))
                            done()
                        }
                    }
                }

                it("should fail to yield new api credentials with a min ttl greater than its expiry") {
                    let minTTL = 100_000
                    // The dates are not mocked, so they won't match exactly
                    let expectedError = CredentialsManagerError(code: .largeMinTTL(minTTL: minTTL, lifetime: Int(ExpiresIn - 1)))
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, minTTL: minTTL) { result in
                            expect(result).to(haveCredentialsManagerError(expectedError))
                            done()
                        }
                    }
                }

            }

            context("retrieval of api credentials with scope") {

                beforeEach {
                    try? credentialsManager.store(credentials: credentials)
                }

                afterEach {
                    try? credentialsManager.clear()
                    try? credentialsManager.clear(forAudience: Audience)
                    try? credentialsManager.clear(forAudience: Audience, scope: Scope)
                    try? credentialsManager.clear(forAudience: Audience, scope: "openid phone")
                    try? credentialsManager.clear(forAudience: Audience, scope: "different")
                    try? credentialsManager.clear(forAudience: Audience, scope: "read write")
                }

                it("should retrieve api credentials stored with matching scope") {
                    apiCredentials = APICredentials(accessToken: AccessToken, tokenType: TokenType, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: Scope)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: Scope)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, scope: Scope) { result in
                            expect(result).to(haveAPICredentials(AccessToken))
                            done()
                        }
                    }
                }

                it("should renew api credentials when scope does not match stored scope") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn, scope: "different"))

                    apiCredentials = APICredentials(accessToken: AccessToken, tokenType: TokenType, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: Scope)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: Scope)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, scope: "different") { result in
                            expect(result).to(haveAPICredentials(NewAccessToken))
                            done()
                        }
                    }
                }

                it("should retrieve api credentials with scopes in different order") {
                    apiCredentials = APICredentials(accessToken: AccessToken, tokenType: TokenType, expiresAt: Date(timeIntervalSinceNow: ExpiresIn), scope: "read write")
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience, forScope: "read write")

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience, scope: "write read") { result in
                            expect(result).to(haveAPICredentials(AccessToken))
                            done()
                        }
                    }
                }

            }

            context("serial exchange for api credentials from same thread") {
                
                it("should yield the stored api credentials after the previous renewal operation succeeded") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                    
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken))
                            
                            NetworkStub.clearStubs()
                        }
                        
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken))
                            done()
                        }
                    }
                }
                
                it("should exchange the api credentials after the previous renewal operation failed") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: apiFailureResponse())

                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.apiCredentials(forAudience: Audience) { result in
                            expect(result).to(beUnsuccessful())

                            NetworkStub.clearStubs()
                            NetworkStub.addStub(condition: {
                                $0.isToken(Domain) &&
                                $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, "request": "second"])
                            }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                        }
                        credentialsManager.apiCredentials(forAudience: Audience, parameters: ["request": "second"]) { result in
                            expect(result).to(haveAPICredentials(NewAccessToken))
                            done()
                        }
                    }
                }
                
            }
            
            context("serial exchange for api credentials from different threads") {
                
                it("should yield the stored api credentials after the previous renewal operation succeeded") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, "request": "first"])
                    }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                    
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    
                    waitUntil(timeout: Timeout) { done in
                        DispatchQueue.global(qos: .userInitiated).sync {
                            credentialsManager.apiCredentials(forAudience: Audience,
                                                              parameters: ["request": "first"]) { result in
                                expect(result).to(haveAPICredentials(NewAccessToken))
                            }
                        }
                        
                        DispatchQueue.global(qos: .background).sync {
                            credentialsManager.apiCredentials(forAudience: Audience) { result in
                                expect(result).to(haveAPICredentials(NewAccessToken))
                                done()
                            }
                        }
                    }
                }

                it("should renew the api credentials after the previous renewal operation failed") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: apiFailureResponse())

                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)

                    waitUntil(timeout: Timeout) { done in
                        DispatchQueue.global(qos: .userInitiated).sync {
                            credentialsManager.apiCredentials(forAudience: Audience) { result in
                                expect(result).to(beUnsuccessful())

                                NetworkStub.clearStubs()
                                NetworkStub.addStub(condition: {
                                    $0.isToken(Domain) &&
                                    $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, "request": "second"])
                                }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresAt: ExpiresIn))
                            }
                        }

                        DispatchQueue.global(qos: .background).sync {
                            credentialsManager.apiCredentials(forAudience: Audience,
                                                              parameters: ["request": "second"]) { result in
                                expect(result).to(haveAPICredentials(NewAccessToken))
                                done()
                            }
                        }
                    }
                }
            }

        }

        describe("SSO credentials") {

            beforeEach {
                NetworkStub.addStub(condition: {
                    $0.isToken(Domain) &&
                    $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience])
                }, response: authResponse(accessToken: NewAccessToken,
                                          issuedTokenType: IssuedTokenType,
                                          idToken: NewIdToken,
                                          refreshToken: NewRefreshToken,
                                          expiresAt: ExpiresIn * 2))
                try? credentialsManager.store(credentials: credentials)
            }

            afterEach {
                try? credentialsManager.clear()
            }

            it("should error when there are no SSO credentials stored") {
                try? credentialsManager.clear()

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .ssoExchangeFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

            it("should error when there is no refresh token") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil)
                try? credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .noRefreshToken)))
                        done()
                    }
                }
            }

            it("should yield new SSO credentials without refresh token rotation") {
                NetworkStub.clearStubs()
                NetworkStub.addStub(condition: {
                    $0.isToken(Domain) &&
                    $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience])
                }, response: authResponse(accessToken: NewAccessToken,
                                          issuedTokenType: IssuedTokenType,
                                          idToken: NewIdToken,
                                          refreshToken: nil,
                                          expiresAt: ExpiresIn * 2))

                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                try? credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveSSOCredentials(NewAccessToken, NewIdToken))

                        let storedCredentials = fetchCredentials(from: store)

                        expect(storedCredentials?.accessToken) == AccessToken
                        expect(storedCredentials?.tokenType) == TokenType
                        expect(storedCredentials?.idToken) == NewIdToken // Gets updated
                        expect(storedCredentials?.refreshToken) == RefreshToken // Does not get updated
                        expect(storedCredentials?.scope) == Scope
                        done()
                    }
                }
            }

            it("should yield new SSO credentials with refresh token rotation") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                try? credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveSSOCredentials(NewAccessToken, NewIdToken, NewRefreshToken))

                        let storedCredentials = fetchCredentials(from: store)

                        expect(storedCredentials?.accessToken) == AccessToken
                        expect(storedCredentials?.tokenType) == TokenType
                        expect(storedCredentials?.idToken) == NewIdToken // Gets updated
                        expect(storedCredentials?.refreshToken) == NewRefreshToken // Gets updated
                        expect(storedCredentials?.scope) == Scope
                        done()
                    }
                }
            }

            it("should yield error on failed SSO exchange") {
                let errorCode = "invalid_request"
                let errorDescription = "missing_params"

                NetworkStub.clearStubs()
                NetworkStub.addStub(condition: {
                    $0.isToken(Domain) &&
                    $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience])
                }, response: authFailure(code: errorCode, description: errorDescription))

                let cause = AuthenticationError(info: ["error": errorCode, "error_description": errorDescription], statusCode: 400)
                let expectedError = CredentialsManagerError(code: .ssoExchangeFailed, cause: cause)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveCredentialsManagerError(expectedError))
                        done()
                    }
                }
            }

            it("should yield error on failed store") {
                class MockStore: CredentialsStorage {
                    func getEntry(forKey: String) throws -> Data {
                        let credentials = Credentials(accessToken: AccessToken, idToken: IdToken, refreshToken: RefreshToken)
                        return try NSKeyedArchiver.archivedData(withRootObject: credentials,
                                                                requiringSecureCoding: true)
                    }

                    func setEntry(_ data: Data, forKey: String) throws {
                        throw SimpleKeychainError.interactionNotAllowed
                    }

                    func deleteAllEntries() throws {}
                    func deleteEntry(forKey: String) throws {}
                }

                credentialsManager = CredentialsManager(authentication: authentication, storage: MockStore())

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .storeFailed, cause: SimpleKeychainError.interactionNotAllowed)))
                        done()
                    }
                }
            }

            it("SSO exchange request should include custom parameters") {
                let key = "foo"
                let value = "bar"

                NetworkStub.clearStubs()
                NetworkStub.addStub(condition: {
                    $0.isToken(Domain) &&
                    $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience, key: value])
                }, response: authResponse(accessToken: NewAccessToken,
                                          issuedTokenType: IssuedTokenType,
                                          idToken: NewIdToken,
                                          refreshToken: NewRefreshToken,
                                          expiresAt: ExpiresIn * 2))

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials(parameters: [key: value]) { result in
                        expect(result).to(haveSSOCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                        done()
                    }
                }
            }

            it("SSO exchange request should include custom headers") {
                let key = "foo"
                let value = "bar"

                NetworkStub.clearStubs()
                NetworkStub.addStub(condition: { $0.hasHeader(key, value: value) },
                                    response: authResponse(accessToken: NewAccessToken,
                                                           issuedTokenType: IssuedTokenType,
                                                           idToken: NewIdToken,
                                                           refreshToken: NewRefreshToken,
                                                           expiresAt: ExpiresIn))

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.ssoCredentials(headers: [key: value]) { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            context("concurrency") {
                let newAccessToken1 = "new-access-token-1"
                let newIDToken1 = "new-id-token-1"
                let newRefreshToken1 = "new-refresh-token-1"
                let newAccessToken2 = "new-access-token-2"
                let newIDToken2 = "new-id-token-2"
                let newRefreshToken2 = "new-refresh-token-2"

                beforeEach {
                    NetworkStub.clearStubs()
                }

                it("should perform the SSO exchange serially from the same thread") {
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast([
                            "refresh_token": RefreshToken,
                            "audience": SessionTransferAudience,
                            "request": "first"
                        ])
                    }, response: authResponse(accessToken: newAccessToken1,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: newIDToken1,
                                              refreshToken: newRefreshToken1,
                                              expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.ssoCredentials(parameters: ["request": "first"]) { result in
                            expect(result).to(haveSSOCredentials(newAccessToken1, newIDToken1, newRefreshToken1))

                            NetworkStub.addStub(condition: {
                                $0.isToken(Domain) &&
                                $0.hasAtLeast([
                                    "refresh_token": newRefreshToken1,
                                    "audience": SessionTransferAudience,
                                    "request": "second"])
                            }, response: authResponse(accessToken: newAccessToken2,
                                                      issuedTokenType: IssuedTokenType,
                                                      idToken: newIDToken2,
                                                      refreshToken: newRefreshToken2,
                                                      expiresAt: ExpiresIn))
                        }

                        credentialsManager.ssoCredentials(parameters: ["request": "second"]) { result in
                            expect(result).to(haveSSOCredentials(newAccessToken2, newIDToken2, newRefreshToken2))
                            done()
                        }
                    }
                }

                it("should perform the SSO exchange serially from different threads") {
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast([
                            "refresh_token": RefreshToken,
                            "audience": SessionTransferAudience,
                            "request": "first"
                        ])
                    }, response: authResponse(accessToken: newAccessToken1,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: newIDToken1,
                                              refreshToken: newRefreshToken1,
                                              expiresAt: ExpiresIn))
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast([
                            "refresh_token": newRefreshToken1,
                            "audience": SessionTransferAudience,
                            "request": "second"])
                    }, response: authResponse(accessToken: newAccessToken2,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: newIDToken2,
                                              refreshToken: newRefreshToken2,
                                              expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        DispatchQueue.global(qos: .userInitiated).sync {
                            credentialsManager.ssoCredentials(parameters: ["request": "first"]) { result in
                                expect(result).to(haveSSOCredentials(newAccessToken1, newIDToken1, newRefreshToken1))
                            }
                        }

                        DispatchQueue.global(qos: .background).sync {
                            credentialsManager.ssoCredentials(parameters: ["request": "second"]) { result in
                                expect(result).to(haveSSOCredentials(newAccessToken2, newIDToken2, newRefreshToken2))
                                done()
                            }
                        }
                    }
                }

            }

        }

        describe("renew") {

            beforeEach {
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn * 2))
            }

            afterEach {
                try? credentialsManager.clear()
            }

            it("should error when there are no credentials stored") {
                try? credentialsManager.clear()

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .renewFailed, cause: SimpleKeychainError.itemNotFound)))
                        done()
                    }
                }
            }

            it("should error when there is no refresh token") {
                credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: nil)
                try? credentialsManager.store(credentials: credentials)

                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .noRefreshToken)))
                        done()
                    }
                }
            }

            it("should yield new credentials without refresh token rotation") {
                NetworkStub.clearStubs()
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: nil, expiresAt: ExpiresIn * 2))
                try? credentialsManager.store(credentials: credentials)
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(haveCredentials(NewAccessToken, NewIdToken, RefreshToken))
                        done()
                    }
                }
            }

            it("should yield new credentials with refresh token rotation") {
                try? credentialsManager.store(credentials: credentials)
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(haveCredentials(NewAccessToken, NewIdToken, NewRefreshToken))
                        done()
                    }
                }
            }

            it("should store new credentials under the default key") {
                let store = SimpleKeychain()
                credentialsManager = CredentialsManager(authentication: authentication, storage: store)
                try? credentialsManager.store(credentials: credentials)
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(beSuccessful())
                        let storedCredentials = fetchCredentials(from: store)
                        expect(storedCredentials?.accessToken) == NewAccessToken
                        expect(storedCredentials?.idToken) == NewIdToken
                        expect(storedCredentials?.refreshToken) == NewRefreshToken
                        done()
                    }
                }
            }

            it("should yield error on failed renewal") {
                NetworkStub.clearStubs()
                let cause = AuthenticationError(info: ["error": "invalid_request", "error_description": "missing_params"], statusCode: 400)
                let expectedError = CredentialsManagerError(code: .renewFailed, cause: cause)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authFailure(code: "invalid_request", description: "missing_params"))
                try? credentialsManager.store(credentials: credentials)
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(haveCredentialsManagerError(expectedError))
                        done()
                    }
                }
            }

            it("should yield error on failed store") {
                class MockStore: CredentialsStorage {
                    func getEntry(forKey: String) throws -> Data {
                        return encodeCredentials(Credentials(refreshToken: RefreshToken))
                    }
                    func setEntry(_ data: Data, forKey: String) throws {
                        throw SimpleKeychainError.interactionNotAllowed
                    }
                    func deleteAllEntries() throws {}

                    func deleteEntry(forKey: String) throws {}
                }

                credentialsManager = CredentialsManager(authentication: authentication, storage: MockStore())
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew { result in
                        expect(result).to(haveCredentialsManagerError(CredentialsManagerError(code: .storeFailed, cause: SimpleKeychainError.interactionNotAllowed)))
                        done()
                    }
                }
            }

            it("renewal request should include custom parameters") {
                let someId = UUID().uuidString
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "some_id": someId]) }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew(parameters: ["some_id": someId]) { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("renewal request should include custom headers") {
                let key = "foo"
                let value = "bar"
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasHeader(key, value: value) }, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                try? credentialsManager.store(credentials: credentials)
                waitUntil(timeout: Timeout) { done in
                    credentialsManager.renew(headers: [key: value]) { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            context("concurrency") {
                let newAccessToken1 = "new-access-token-1"
                let newIDToken1 = "new-id-token-1"
                let newRefreshToken1 = "new-refresh-token-1"
                let newAccessToken2 = "new-access-token-2"
                let newIDToken2 = "new-id-token-2"
                let newRefreshToken2 = "new-refresh-token-2"
                
                beforeEach {
                    NetworkStub.clearStubs()
                }

                it("should renew the credentials serially from the same thread") {
                    try? credentialsManager.store(credentials: credentials)

                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "request": "first"])}, response: authResponse(accessToken: newAccessToken1, idToken: newIDToken1, refreshToken: newRefreshToken1, expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.renew(parameters: ["request": "first"]) { result in
                            expect(result).to(haveCredentials(newAccessToken1, newIDToken1, newRefreshToken1))
                            NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": newRefreshToken1, "request": "second"])}, response: authResponse(accessToken: newAccessToken2, idToken: newIDToken2, refreshToken: newRefreshToken2, expiresAt: ExpiresIn))
                        }
                        credentialsManager.renew(parameters: ["request": "second"]) { result in
                            expect(result).to(haveCredentials(newAccessToken2, newIDToken2, newRefreshToken2))
                            done()
                        }
                    }
                }

                it("should renew the credentials serially from different threads") {
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, "request": "first"])}, response: authResponse(accessToken: newAccessToken1, idToken: newIDToken1, refreshToken: newRefreshToken1, expiresAt: ExpiresIn))
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": newRefreshToken1, "request": "second"])}, response: authResponse(accessToken: newAccessToken2, idToken: newIDToken2, refreshToken: newRefreshToken2, expiresAt: ExpiresIn))

                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        DispatchQueue.global(qos: .userInitiated).sync {
                            credentialsManager.renew(parameters: ["request": "first"]) { result in
                                expect(result).to(haveCredentials(newAccessToken1, newIDToken1, newRefreshToken1))
                            }
                        }

                        DispatchQueue.global(qos: .background).sync {
                            credentialsManager.renew(parameters: ["request": "second"]) { result in
                                expect(result).to(haveCredentials(newAccessToken2, newIDToken2, newRefreshToken2))
                                done()
                            }
                        }
                    }
                }

            }

        }

        describe("combine") {
            var cancellables: Set<AnyCancellable> = []

            afterEach {
                try? credentialsManager.clear()
                try? credentialsManager.clear(forAudience: Audience)
                cancellables.removeAll()
            }

            context("credentials") {

                it("should emit only one value") {
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .credentials()
                            .assertNoFailure()
                            .count()
                            .sink(receiveValue: { count in
                                expect(count) == 1
                                done()
                            })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using the default parameter values") {
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .credentials()
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, key: value]) && $0.hasHeader(key, value: value)}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .credentials(withScope: "openid profile offline_access",
                                         minTTL: ValidTTL,
                                         parameters: [key: value],
                                         headers: [key: value])
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete with an error") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .credentials()
                            .ignoreOutput()
                            .sink(receiveCompletion: { completion in
                                guard case .failure = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

            }

            context("api credentials") {

                it("should emit only one value") {
                    apiCredentials = APICredentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    expiresAt: Date(timeIntervalSinceNow: ExpiresIn), // Will return the stored api credentials
                                                    scope: Scope)
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .apiCredentials(forAudience: Audience)
                            .assertNoFailure()
                            .count()
                            .sink(receiveValue: { count in
                                expect(count) == 1
                                done()
                            })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using the default parameter values") {
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .apiCredentials(forAudience: Audience)
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, "scope": Scope, key: value]) &&
                        $0.hasHeader(key, value: value)
                    }, response: authResponse(accessToken: NewAccessToken,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .apiCredentials(forAudience: Audience,
                                            scope: Scope,
                                            minTTL: ValidTTL,
                                            parameters: [key: value],
                                            headers: [key: value])
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete with an error") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .apiCredentials(forAudience: Audience)
                            .ignoreOutput()
                            .sink(receiveCompletion: { completion in
                                guard case .failure = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

            }

            context("SSO credentials") {

                beforeEach {
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                }

                afterEach {
                    NetworkStub.clearStubs()
                }

                it("should emit only one value") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .ssoCredentials()
                            .assertNoFailure()
                            .count()
                            .sink(receiveValue: { count in
                                expect(count) == 1
                                done()
                            })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using the default parameter values") {
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .ssoCredentials()
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using custom parameter values") {
                    let key = "foo"
                    let value = "bar"

                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasHeader(key, value: value) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience, key: value])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .ssoCredentials(parameters: [key: value], headers: [key: value])
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete with an error") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: { $0.isToken(Domain) &&  $0.hasAtLeast(["subject_token": RefreshToken]) },
                                        response: authFailure(code: "invalid_request", description: "missing_params"))

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .ssoCredentials()
                            .ignoreOutput()
                            .sink(receiveCompletion: { completion in
                                guard case .failure = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

            }

            context("renew") {

                beforeEach {
                    try? credentialsManager.store(credentials: credentials)
                }

                it("should emit only one value") {
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn * 2))
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .renew()
                            .assertNoFailure()
                            .count()
                            .sink(receiveValue: { count in
                                expect(count) == 1
                                done()
                            })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using the default parameter values") {
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn * 2))
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .renew()
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, key: value]) && $0.hasHeader(key, value: value)}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .renew(parameters: [key: value], headers: [key: value])
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete with an error") {
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authFailure(code: "invalid_request", description: "missing_params"))
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .renew()
                            .ignoreOutput()
                            .sink(receiveCompletion: { completion in
                                guard case .failure = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

            }

            context("revoke") {

                it("should emit only one value") {
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: revokeTokenResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .revoke()
                            .assertNoFailure()
                            .count()
                            .sink(receiveValue: { count in
                                expect(count) == 1
                                done()
                            })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using the default parameter values") {
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: revokeTokenResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .revoke()
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken]) && $0.hasHeader(key, value: value)}, response: revokeTokenResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .revoke(headers: [key: value])
                            .sink(receiveCompletion: { completion in
                                guard case .finished = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

                it("should complete with an error") {
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: apiFailureResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        credentialsManager
                            .revoke()
                            .ignoreOutput()
                            .sink(receiveCompletion: { completion in
                                guard case .failure = completion else { return }
                                done()
                            }, receiveValue: { _ in })
                            .store(in: &cancellables)
                    }
                }

            }

        }

        #if canImport(_Concurrency)
        describe("async await") {

            afterEach {
                try? credentialsManager.clear()
                try? credentialsManager.clear(forAudience: Audience)
            }

            context("credentials") {

                it("should return the credentials using the default parameter values") {
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            _ = try await credentialsManager!.credentials()
                            done()
                        }
                    }
                }

                it("should return the credentials using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, key: value]) && $0.hasHeader(key, value: value)}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    credentials = Credentials(accessToken: AccessToken, tokenType: TokenType, idToken: IdToken, refreshToken: RefreshToken, expiresAt: Date(timeIntervalSinceNow: -ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            _ = try await credentialsManager!.credentials(withScope: "openid profile offline_access",
                                                                          minTTL: ValidTTL,
                                                                          parameters: [key: value],
                                                                          headers: [key: value])
                            done()
                        }
                    }
                }

                it("should throw an error") {
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            do {
                                _ = try await credentialsManager!.credentials()
                            } catch {
                                done()
                            }
                        }
                    }
                }

            }

            context("api credentials") {

                it("should return the credentials using the default parameter values") {
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) && 
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            _ = try await credentialsManager!.apiCredentials(forAudience: Audience)
                            done()
                        }
                    }
                }

                it("should return the credentials using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": Audience, "scope": Scope, key: value]) &&
                        $0.hasHeader(key, value: value)
                    }, response: authResponse(accessToken: NewAccessToken,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    try? credentialsManager.store(apiCredentials: apiCredentials, forAudience: Audience)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            _ = try await credentialsManager!.apiCredentials(forAudience: Audience,
                                                                             scope: Scope,
                                                                             minTTL: ValidTTL,
                                                                             parameters: [key: value],
                                                                             headers: [key: value])
                            done()
                        }
                    }
                }

                it("should throw an error") {
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            do {
                                _ = try await credentialsManager!.apiCredentials(forAudience: Audience)
                            } catch {
                                done()
                            }
                        }
                    }
                }

            }

            context("SSO credentials") {

                beforeEach {
                    try? credentialsManager.store(credentials: credentials)
                }

                it("should exchange the refresh token for SSO credentials using the default parameter values") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            let newCredentials = try await credentialsManager!.ssoCredentials()
                            expect(newCredentials.sessionTransferToken) == NewAccessToken
                            expect(newCredentials.refreshToken) == NewRefreshToken
                            done()
                        }
                    }
                }

                it("should exchange the refresh token for SSO credentials using custom parameter values") {
                    let key = "foo"
                    let value = "bar"

                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: {
                        $0.isToken(Domain) &&
                        $0.hasHeader(key, value: value) &&
                        $0.hasAtLeast(["refresh_token": RefreshToken, "audience": SessionTransferAudience, key: value])
                    }, response: authResponse(accessToken: NewAccessToken,
                                              issuedTokenType: IssuedTokenType,
                                              idToken: NewIdToken,
                                              refreshToken: NewRefreshToken,
                                              expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            let newCredentials = try await credentialsManager!.ssoCredentials(parameters: [key: value],
                                                                                              headers: [key: value])
                            expect(newCredentials.sessionTransferToken) == NewAccessToken
                            expect(newCredentials.refreshToken) == NewRefreshToken
                            done()
                        }
                    }
                }

                it("should throw an error") {
                    NetworkStub.clearStubs()
                    NetworkStub.addStub(condition: { $0.isToken(Domain) &&  $0.hasAtLeast(["subject_token": RefreshToken]) },
                                        response: authFailure(code: "invalid_request", description: "missing_params"))

                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            do {
                                _ = try await credentialsManager!.ssoCredentials()
                            } catch {
                                done()
                            }
                        }
                    }
                }

            }

            context("renew") {

                beforeEach {
                    try? credentialsManager.store(credentials: credentials)
                }

                it("should renew the credentials using the default parameter values") {
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn * 2))
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            let newCredentials = try await credentialsManager!.renew()
                            expect(newCredentials.accessToken) == NewAccessToken
                            expect(newCredentials.idToken) == NewIdToken
                            expect(newCredentials.refreshToken) == NewRefreshToken
                            done()
                        }
                    }
                }

                it("should renew the credentials using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken, key: value]) && $0.hasHeader(key, value: value)}, response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: NewRefreshToken, expiresAt: ExpiresIn))
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            let newCredentials = try await credentialsManager!.renew(parameters: [key: value],
                                                                                     headers: [key: value])
                            expect(newCredentials.accessToken) == NewAccessToken
                            expect(newCredentials.idToken) == NewIdToken
                            expect(newCredentials.refreshToken) == NewRefreshToken
                            done()
                        }
                    }
                }

                it("should throw an error") {
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken])}, response: authFailure(code: "invalid_request", description: "missing_params"))
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            do {
                                _ = try await credentialsManager!.renew()
                            } catch {
                                done()
                            }
                        }
                    }
                }

            }

            context("revoke") {

                it("should revoke using the default parameter values") {
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: revokeTokenResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            _ = try await credentialsManager!.revoke()
                            done()
                        }
                    }
                }

                it("should revoke using custom parameter values") {
                    let key = "foo"
                    let value = "bar"
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken]) && $0.hasHeader(key, value: value)}, response: revokeTokenResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            _ = try await credentialsManager!.revoke(headers: [key: value])
                            done()
                        }
                    }
                }

                it("should throw an error") {
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken])}, response: apiFailureResponse())
                    try? credentialsManager.store(credentials: credentials)
                    waitUntil(timeout: Timeout) { done in
                        Task.init { [credentialsManager] in
                            do {
                                _ = try await credentialsManager!.revoke()
                            } catch {
                                done()
                            }
                        }
                    }
                }

            }

        }
        #endif

        describe("main thread callback execution") {

                afterEach {
                    try? credentialsManager.clear()
                }

                it("should execute credentials() callback on main thread") {
                    try? credentialsManager.store(credentials: credentials)

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.credentials { result in
                            expect(Thread.isMainThread).to(beTrue())
                            done()
                        }
                    }
                }

                it("should execute revoke() callback on main thread") {
                    try? credentialsManager.store(credentials: credentials)
                    NetworkStub.addStub(condition: { $0.isRevokeToken(Domain) && $0.hasAtLeast(["token": RefreshToken]) },
                                        response: revokeTokenResponse())

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.revoke { result in
                            expect(Thread.isMainThread).to(beTrue())
                            done()
                        }
                    }
                }

                it("should execute renew() callback on main thread") {
                    try? credentialsManager.store(credentials: credentials)
                    NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                        response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, refreshToken: RefreshToken, expiresAt: ExpiresIn))

                    waitUntil(timeout: Timeout) { done in
                        credentialsManager.renew { result in
                            expect(Thread.isMainThread).to(beTrue())
                            done()
                        }
                    }
                }

            }

    }
}

// MARK: - Private Functions

private func encodeCredentials(_ credentials: Credentials) -> Data {
    // Force-unwrap is intentional: archiving a valid Credentials object should never fail in tests
    return try! NSKeyedArchiver.archivedData(withRootObject: credentials, requiringSecureCoding: true)
}

private func fetchCredentials(from store: CredentialsStorage) -> Credentials? {
    guard let data = try? store.getEntry(forKey: "credentials") else { return nil }
    return try? NSKeyedUnarchiver.unarchivedObject(ofClass: Credentials.self, from: data)
}

private func fetchAPICredentials(forAudience audience: String = Audience, forScope scope: String? = nil, from store: CredentialsStorage) -> APICredentials? {
    let key: String
    if let scope = scope {
        let normalisedScopes = scope.split(separator: " ").sorted().joined(separator: "::")
        key = "\(audience)::\(normalisedScopes)"
    } else {
        key = audience
    }
    guard let data = try? store.getEntry(forKey: key) else { return nil }
    return try? APICredentials(from: data)
}
