import Foundation
import Quick
import Nimble
import SimpleKeychain

@testable import Auth0

private let AccessToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let NewAccessToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let TokenType = "bearer"
private let IdToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let NewIdToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let RefreshToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
private let Scope = "openid profile email"
private let ExpiresIn: TimeInterval = 3600
private let Timeout: NimbleTimeInterval = .seconds(2)
private let ClientId = "CLIENT_ID"
private let Domain = "samples.auth0.com"

private class DPoPSpyStorage: CredentialsStorage {
    var store: [String: Data] = [:]
    func getEntry(forKey key: String) -> Data? {
        return store[key]
    }
    func setEntry(_ data: Data, forKey key: String) -> Bool {
        store[key] = data
        return true
    }
    func deleteEntry(forKey key: String) -> Bool {
        store.removeValue(forKey: key)
        return true
    }
}

private final class SpyDPoPKeyStore: DPoPKeyStore, @unchecked Sendable {
    private let key: DPoPPrivateKey
    private(set) var clearCount = 0

    init(key: DPoPPrivateKey) {
        self.key = key
    }

    func hasPrivateKey() throws(DPoPError) -> Bool {
        return true
    }

    func privateKey() throws(DPoPError) -> DPoPPrivateKey {
        return key
    }

    func clear() throws(DPoPError) {
        clearCount += 1
    }
}

// Mirrors the error reported when the Secure Enclave can't sign with a key it has invalidated.
private func cryptoTokenKitError(code: Int) -> NSError {
    return NSError(domain: "CryptoTokenKit",
                   code: code,
                   userInfo: [NSDebugDescriptionErrorKey: "<sepk:p256(d)>: unable to sign digest",
                              "AKSError": -536363001])
}

class CredentialsManagerDPoPSpec: QuickSpec {

    override class func spec() {

        let dpopThumbprintKey = "dpop_thumbprint"

        var spyStorage: DPoPSpyStorage!

        beforeEach {
            spyStorage = DPoPSpyStorage()
            URLProtocol.registerClass(StubURLProtocol.self)
        }

        afterEach {
            NetworkStub.clearStubs()
            URLProtocol.unregisterClass(StubURLProtocol.self)
        }

        // MARK: - Non-DPoP credentials — validation is skipped

        describe("non-DPoP credentials") {

            it("should skip validation for non-DPoP credentials without stored thumbprint") {
                let auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: TokenType,
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresIn: ExpiresIn))
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

        }

        // MARK: - dpopNotConfigured

        describe("dpopNotConfigured") {

            it("should return dpopNotConfigured when DPoP credentials exist but authentication has no DPoP") {
                let auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(.dpopNotConfigured))
                        done()
                    }
                }
            }

            it("should return dpopNotConfigured when stored thumbprint exists but authentication has no DPoP") {
                let auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let bearerCredentials = Credentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    idToken: IdToken,
                                                    refreshToken: RefreshToken,
                                                    expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                    scope: Scope)
                _ = manager.store(credentials: bearerCredentials)
                spyStorage.store[dpopThumbprintKey] = Data("some_thumbprint".utf8)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(.dpopNotConfigured))
                        done()
                    }
                }
            }

        }

        // MARK: - dpopKeyMissing

        describe("dpopKeyMissing") {

            it("should return dpopKeyMissing and clear credentials when key pair is gone") {
                let keyStore = MockDPoPKeyStore(failHasPrivateKey: true)
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                auth.dpop = DPoP(keyStore: keyStore)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(.dpopKeyMissing))
                        expect(spyStorage.store["credentials"]).to(beNil())
                        done()
                    }
                }
            }

            it("should return dpopKeyMissing via stored thumbprint when key pair is gone") {
                let keyStore = MockDPoPKeyStore(failHasPrivateKey: true)
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                auth.dpop = DPoP(keyStore: keyStore)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let bearerCredentials = Credentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    idToken: IdToken,
                                                    refreshToken: RefreshToken,
                                                    expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                    scope: Scope)
                _ = manager.store(credentials: bearerCredentials)
                spyStorage.store[dpopThumbprintKey] = Data("some_thumbprint".utf8)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(.dpopKeyMissing))
                        expect(spyStorage.store["credentials"]).to(beNil())
                        done()
                    }
                }
            }

        }

        // MARK: - Key pair that can't sign

        describe("key pair that can't sign") {

            func makeManager(keyStore: SpyDPoPKeyStore, withThumbprint: Bool = true) -> CredentialsManager {
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let dpop = DPoP(keyStore: keyStore)
                auth.dpop = dpop
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                if withThumbprint {
                    spyStorage.store[dpopThumbprintKey] = Data(try! dpop.jkt().utf8)
                } else {
                    spyStorage.store.removeValue(forKey: dpopThumbprintKey)
                }
                return manager
            }

            func expectCleared<T>(_ result: CredentialsManagerResult<T>, keyStore: SpyDPoPKeyStore) {
                expect(result).to(haveCredentialsManagerError(.dpopKeyMissing))
                expect(spyStorage.store["credentials"]).to(beNil())
                expect(spyStorage.store[dpopThumbprintKey]).to(beNil())
                expect(keyStore.clearCount) == 1
            }

            for code in [-3, -10] {
                it("should return dpopKeyMissing and clear credentials and key pair when signing fails with CryptoTokenKit code \(code)") {
                    let keyStore = SpyDPoPKeyStore(key: MockDPoPPrivateKey(failingWith: cryptoTokenKitError(code: code)))
                    let manager = makeManager(keyStore: keyStore)
                    waitUntil(timeout: Timeout) { done in
                        manager.credentials { result in
                            expectCleared(result, keyStore: keyStore)
                            done()
                        }
                    }
                }
            }

            it("should return dpopKeyMissing and clear credentials and key pair when no thumbprint is stored") {
                let keyStore = SpyDPoPKeyStore(key: MockDPoPPrivateKey(failingWith: cryptoTokenKitError(code: -10)))
                let manager = makeManager(keyStore: keyStore, withThumbprint: false)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expectCleared(result, keyStore: keyStore)
                        done()
                    }
                }
            }

            it("should return dpopKeyMissing and clear credentials and key pair when requesting SSO credentials") {
                let keyStore = SpyDPoPKeyStore(key: MockDPoPPrivateKey(failingWith: cryptoTokenKitError(code: -10)))
                let manager = makeManager(keyStore: keyStore)
                waitUntil(timeout: Timeout) { done in
                    manager.ssoCredentials { result in
                        expectCleared(result, keyStore: keyStore)
                        done()
                    }
                }
            }

            it("should return dpopKeyMissing and clear credentials and key pair when requesting API credentials") {
                let keyStore = SpyDPoPKeyStore(key: MockDPoPPrivateKey(failingWith: cryptoTokenKitError(code: -10)))
                let manager = makeManager(keyStore: keyStore)
                waitUntil(timeout: Timeout) { done in
                    manager.apiCredentials(forAudience: "https://example.com/api") { result in
                        expectCleared(result, keyStore: keyStore)
                        done()
                    }
                }
            }

            it("should keep credentials and key pair when signing fails for another reason") {
                // TKErrorCodeCommunicationError is not a sign that the key is gone for good
                let keyStore = SpyDPoPKeyStore(key: MockDPoPPrivateKey(failingWith: cryptoTokenKitError(code: -2)))
                let manager = makeManager(keyStore: keyStore)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        guard case .failure(let error) = result else {
                            fail("Expected the renewal to fail")
                            return done()
                        }
                        expect(CredentialsManagerError.renewFailed ~= error).to(beTrue())
                        expect(spyStorage.store["credentials"]).toNot(beNil())
                        expect(spyStorage.store[dpopThumbprintKey]).toNot(beNil())
                        expect(keyStore.clearCount) == 0
                        done()
                    }
                }
            }

        }

        // MARK: - dpopKeyMismatch

        describe("dpopKeyMismatch") {

            it("should return dpopKeyMismatch and clear credentials when thumbprint does not match") {
                let keyStore = MockDPoPKeyStore()
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                auth.dpop = DPoP(keyStore: keyStore)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                spyStorage.store[dpopThumbprintKey] = Data("stale_thumbprint_from_old_key".utf8)
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(haveCredentialsManagerError(.dpopKeyMismatch))
                        expect(spyStorage.store["credentials"]).to(beNil())
                        done()
                    }
                }
            }

        }

        // MARK: - Validation passes

        describe("validation passes") {

            it("should pass validation and renew when DPoP is configured, key exists, and thumbprints match") {
                let keyStore = MockDPoPKeyStore()
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let dpop = DPoP(keyStore: keyStore)
                auth.dpop = dpop
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let currentThumbprint = try! dpop.jkt()
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                spyStorage.store[dpopThumbprintKey] = Data(currentThumbprint.utf8)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresIn: ExpiresIn))
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

            it("should pass validation when no thumbprint is stored and tokenType is DPoP") {
                let keyStore = MockDPoPKeyStore()
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                auth.dpop = DPoP(keyStore: keyStore)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresIn: ExpiresIn))
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(beSuccessful())
                        done()
                    }
                }
            }

        }

        // MARK: - saveDPoPThumbprint

        describe("saveDPoPThumbprint") {

            it("should save DPoP thumbprint after successful renewal of DPoP-bound credentials") {
                let keyStore = MockDPoPKeyStore()
                var auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let dpop = DPoP(keyStore: keyStore)
                auth.dpop = dpop
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let dpopCredentials = Credentials(accessToken: AccessToken,
                                                  tokenType: "DPoP",
                                                  idToken: IdToken,
                                                  refreshToken: RefreshToken,
                                                  expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                  scope: Scope)
                _ = manager.store(credentials: dpopCredentials)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, tokenType: "DPoP", idToken: NewIdToken, expiresIn: ExpiresIn))
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(beSuccessful())
                        expect(spyStorage.store[dpopThumbprintKey]).toNot(beNil())
                        done()
                    }
                }
            }

            it("should not write a DPoP thumbprint after renewal of plain bearer credentials") {
                let auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let bearerCredentials = Credentials(accessToken: AccessToken,
                                                    tokenType: TokenType,
                                                    idToken: IdToken,
                                                    refreshToken: RefreshToken,
                                                    expiresIn: Date(timeIntervalSinceNow: -ExpiresIn),
                                                    scope: Scope)
                _ = manager.store(credentials: bearerCredentials)
                NetworkStub.addStub(condition: { $0.isToken(Domain) && $0.hasAtLeast(["refresh_token": RefreshToken]) },
                                    response: authResponse(accessToken: NewAccessToken, idToken: NewIdToken, expiresIn: ExpiresIn))
                waitUntil(timeout: Timeout) { done in
                    manager.credentials { result in
                        expect(result).to(beSuccessful())
                        expect(spyStorage.store[dpopThumbprintKey]).to(beNil())
                        done()
                    }
                }
            }

        }

        // MARK: - clear()

        describe("clear") {

            it("should remove DPoP thumbprint when clear() is called") {
                let auth = Auth0.authentication(clientId: ClientId, domain: Domain)
                let manager = CredentialsManager(authentication: auth, storage: spyStorage)
                let credentials = Credentials(accessToken: AccessToken,
                                              tokenType: TokenType,
                                              idToken: IdToken,
                                              refreshToken: RefreshToken,
                                              expiresIn: Date(timeIntervalSinceNow: ExpiresIn),
                                              scope: Scope)
                _ = manager.store(credentials: credentials)
                spyStorage.store[dpopThumbprintKey] = Data("some_thumbprint".utf8)
                _ = manager.clear()
                expect(spyStorage.store[dpopThumbprintKey]).to(beNil())
            }

        }

    }
}
