#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

private typealias Mock = ConsentSigningKeysMockURLProtocol

private let BaseURL = URL(string: "https://\(TestDomain)/me/v1")! // swiftlint:disable:this force_unwrapping
private let ExpiresAt = "2027-04-14T12:00:00.000Z"

private func keyJSON(kid: String = TestKid) -> Data {
    return Data("""
    {"kid":"\(kid)","device_identifier":"my-phone","created_at":"2026-04-14T12:00:00.000Z","expires_at":"\(ExpiresAt)"}
    """.utf8)
}

private func errorJSON(status: Int, code: String, title: String) -> Data {
    return Data("{\"type\":\"\(code)\",\"status\":\(status),\"title\":\"\(title)\",\"detail\":\"Detail.\"}".utf8)
}

// Fails the operations it is asked to fail, and delegates the rest to a dictionary.
private final class FailingMetadataStorage: ConsentMetadataStorage, @unchecked Sendable {
    let base = InMemoryMetadataStorage()
    var failsSet = false
    var failsRemove = false
    var failsKidIndex = false

    func value(forKey key: String) throws -> String? { try base.value(forKey: key) }

    func setValue(_ value: String, forKey key: String) throws {
        if failsSet || (failsKidIndex && key.hasPrefix("kid:")) { throw URLError(.cannotWriteToFile) }
        try base.setValue(value, forKey: key)
    }

    func removeValue(forKey key: String) throws {
        if failsRemove { throw URLError(.cannotRemoveFile) }
        try base.removeValue(forKey: key)
    }
}

@Suite(.serialized)
struct Auth0MyAccountConsentSigningKeysTests {

    let env = TestEnvironment()
    let token = generateJWT(sub: TestSub).string

    init() {
        Mock.reset()
    }

    private func client(token: String? = nil,
                        dpop: DPoP? = nil,
                        environment: ConsentSigningEnvironment? = nil) -> Auth0MyAccountConsentSigningKeys {
        return Auth0MyAccountConsentSigningKeys(token: token ?? self.token,
                                                url: BaseURL,
                                                session: Mock.session(),
                                                dpop: dpop,
                                                environment: environment ?? env.environment)
    }

    private func stub(status: Int, body: Data? = nil) {
        Mock.handler = { _ in (status, ["Content-Type": "application/json"], body) }
    }

    private func failure<T: Sendable>(of request: any Requestable<T, MyAccountError>) async -> MyAccountError? {
        do {
            _ = try await request.start()
            return nil
        } catch {
            return error as? MyAccountError
        }
    }

    private func body(of captured: Mock.Captured) throws -> [String: Any] {
        let data = try #require(captured.body)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Register

    @Test func registerPostsJWKAndDeviceIdentifier() async throws {
        let key = try env.generateKey()
        stub(status: 201, body: keyJSON())

        let registered = try await client().registerKey(key, deviceIdentifier: "my-phone").start()

        let captured = try #require(Mock.captured.first)
        #expect(Mock.captured.count == 1)
        #expect(captured.request.httpMethod == "POST")
        #expect(captured.request.url?.path == "/me/v1/consent-signing-keys")
        #expect(captured.request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        #expect(captured.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(captured.request.value(forHTTPHeaderField: "Auth0-Client") != nil)

        let raw = key.publicKey.rawRepresentation
        let expected: [String: Any] = [
            "jwk": ["kty": "EC", "crv": "P-256",
                    "x": raw.prefix(32).encodeBase64URLSafe(), "y": raw.suffix(32).encodeBase64URLSafe(),
                    "use": "sig", "alg": "ES256"],
            "device_identifier": "my-phone"
        ]
        let sent = try body(of: captured)
        #expect(NSDictionary(dictionary: sent).isEqual(to: expected))
        #expect(registered.kid == TestKid)
    }

    // DPoP(keyStore:) reads the bundle identifier of the host, which `swift test` doesn't have.
    @Test(.enabled(if: Bundle.main.bundleIdentifier != nil))
    func registerSendsDPoPProofAndAuthorizationScheme() async throws {
        let key = try env.generateKey()
        stub(status: 201, body: keyJSON())

        _ = try await client(dpop: DPoP(keyStore: MockDPoPKeyStore())).registerKey(key, deviceIdentifier: "d").start()

        let request = try #require(Mock.captured.first).request
        #expect(request.value(forHTTPHeaderField: "Authorization") == "DPoP \(token)")
        #expect(request.value(forHTTPHeaderField: "DPoP")?.isEmpty == false)
    }

    @Test func registerOmitsAuth0ClientHeaderWhenTrackingIsDisabled() async throws {
        let key = try env.generateKey()
        stub(status: 201, body: keyJSON())
        var subClient = client()
        subClient.tracking(enabled: false)

        _ = try await subClient.registerKey(key, deviceIdentifier: "d").start()

        #expect(try #require(Mock.captured.first).request.value(forHTTPHeaderField: "Auth0-Client") == nil)
    }

    @Test func registerStoresKidDomainSubThumbprint() async throws {
        let key = try env.generateKey()
        stub(status: 201, body: keyJSON())
        #expect(key.registeredKid == nil)

        _ = try await client().registerKey(key, deviceIdentifier: "d").start()

        let metadata = try #require(try env.metadataStore.metadata(forLabel: "key"))
        #expect(metadata.kid == TestKid)
        #expect(metadata.domain == TestDomain)
        #expect(metadata.sub == TestSub)
        #expect(metadata.thumbprint == ECPublicKey(from: key.publicKey).thumbprint())
        #expect(metadata.expiresAt == ConsentDateParser.date(from: ExpiresAt))
        #expect(try env.metadataStore.label(forKid: TestKid) == "key")
        #expect(key.registeredKid == TestKid)
    }

    @Test func registerFailsKeyAlreadyRegistered() async throws {
        let key = try env.generateRegisteredKey()
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client().registerKey(key, deviceIdentifier: "d"))

        #expect(error?.cause as? ConsentSigningError == .keyAlreadyRegistered)
        #expect(Mock.captured.isEmpty)
    }

    @Test(arguments: [(TestDomain, "auth0|someone-else"), ("other.auth0.com", TestSub)])
    func registerFailsKeyBelongsToAnotherUser(domain: String, sub: String) async throws {
        let key = try env.generateKey()
        try env.metadataStore.save(.init(kid: TestKid, domain: domain, sub: sub,
                                         thumbprint: ECPublicKey(from: key.publicKey).thumbprint(), expiresAt: nil),
                                   forLabel: "key")
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client().registerKey(key, deviceIdentifier: "d"))

        #expect(error?.cause as? ConsentSigningError == .keyBelongsToAnotherUser)
        #expect(Mock.captured.isEmpty)
    }

    @Test func registerIgnoresMetadataOfAnotherKeyWithTheSameLabel() async throws {
        let key = try env.generateKey()
        try env.metadataStore.save(.init(kid: "csk_old", domain: TestDomain, sub: TestSub, thumbprint: "stale", expiresAt: nil),
                                   forLabel: "key")
        stub(status: 201, body: keyJSON())

        _ = try await client().registerKey(key, deviceIdentifier: "d").start()

        #expect(key.registeredKid == TestKid)
    }

    @Test(arguments: ["opaque-token", generateJWT(sub: nil).string])
    func registerFailsInvalidAccessToken(token: String) async throws {
        let key = try env.generateKey()
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client(token: token).registerKey(key, deviceIdentifier: "d"))

        #expect(error?.cause as? ConsentSigningError == .invalidAccessToken)
        #expect(Mock.captured.isEmpty)
    }

    @Test func registerFailsKeyNotFoundWhenBlobGone() async throws {
        let key = try env.generateKey()
        try env.keyStore.remove(label: "key")
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client().registerKey(key, deviceIdentifier: "d"))

        #expect(error?.cause as? ConsentSigningError == .keyNotFound)
        #expect(Mock.captured.isEmpty)
    }

    @Test func registerFailsKeyNotFoundWhenBlobIsAnotherKey() async throws {
        let key = try env.generateKey()
        let other = try env.generateKey(label: "other")
        try env.keyStore.store(#require(try env.keyStore.get(label: "other")), label: "key")
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client().registerKey(key, deviceIdentifier: "d"))

        #expect(other.publicKey.rawRepresentation != key.publicKey.rawRepresentation)
        #expect(error?.cause as? ConsentSigningError == .keyNotFound)
        #expect(Mock.captured.isEmpty)
    }

    @Test func registerReturnsMyAccountErrorOnServerError() async throws {
        let key = try env.generateKey()
        stub(status: 403, body: errorJSON(status: 403, code: "A0E-403-0003", title: "Forbidden"))

        let error = await failure(of: client().registerKey(key, deviceIdentifier: "d"))

        #expect(error?.statusCode == 403)
        #expect(error?.code == "A0E-403-0003")
        #expect(env.storage.keys.isEmpty)
        #expect(key.registeredKid == nil)
    }

    @Test func registerLocalWriteFailureSurfacesKeychainErrorWithKid() async throws {
        let storage = FailingMetadataStorage()
        var environment = env.environment
        environment.metadataStore = ConsentKeyMetadataStore(storage: storage)
        let key = try ConsentSigningKey.generate(label: "key", protection: .biometric, environment: environment)
        storage.failsSet = true
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client(environment: environment).registerKey(key, deviceIdentifier: "d"))

        let cause = try #require(error?.cause as? ConsentSigningError)
        #expect(ConsentSigningError.keychainOperationFailed ~= cause)
        #expect(cause.debugDescription.contains(TestKid))
        #expect(key.registeredKid == nil)
    }

    @Test func registerRollsBackTheLabelEntryWhenTheIndexWriteFails() async throws {
        let storage = FailingMetadataStorage()
        var environment = env.environment
        environment.metadataStore = ConsentKeyMetadataStore(storage: storage)
        let key = try ConsentSigningKey.generate(label: "key", protection: .biometric, environment: environment)
        storage.failsKidIndex = true
        stub(status: 201, body: keyJSON())

        let error = await failure(of: client(environment: environment).registerKey(key, deviceIdentifier: "d"))

        let cause = try #require(error?.cause as? ConsentSigningError)
        #expect(ConsentSigningError.keychainOperationFailed ~= cause)
        #expect(cause.debugDescription.contains(TestKid))
        #expect(try environment.metadataStore.metadata(forLabel: "key") == nil)
        #expect(key.registeredKid == nil)
        #expect(storage.base.keys.isEmpty)
    }

    @Test func registerOverwritingAnOldKidRemovesItsIndex() async throws {
        let key = try env.generateKey()
        try env.metadataStore.save(.init(kid: "csk_old", domain: TestDomain, sub: TestSub,
                                         thumbprint: ECPublicKey(from: key.publicKey).thumbprint(),
                                         expiresAt: TestNow.addingTimeInterval(-1)),
                                   forLabel: "key")
        stub(status: 201, body: keyJSON())

        _ = try await client().registerKey(key, deviceIdentifier: "d").start()

        #expect(try env.metadataStore.label(forKid: "csk_old") == nil)
        #expect(try env.metadataStore.label(forKid: TestKid) == "key")
        #expect(key.registeredKid == TestKid)
    }

    @Test func registerAllowsAnExpiredRegistration() async throws {
        let key = try env.generateKey()
        let metadata = env.metadata(for: key, kid: "csk_old")
        try env.metadataStore.save(.init(kid: metadata.kid, domain: "other.auth0.com", sub: "auth0|someone-else",
                                         thumbprint: metadata.thumbprint, expiresAt: TestNow.addingTimeInterval(-1)),
                                   forLabel: "key")
        #expect(key.registeredKid == nil)
        stub(status: 201, body: keyJSON())

        _ = try await client().registerKey(key, deviceIdentifier: "d").start()

        #expect(Mock.captured.count == 1)
        #expect(key.registeredKid == TestKid)
        #expect(try env.metadataStore.metadata(forLabel: "key")?.sub == TestSub)
    }

    @Test func registerFailsWhileAnotherRegistrationForTheLabelIsInProgress() async throws {
        let key = try env.generateKey()
        stub(status: 201, body: keyJSON())
        let claim = ConsentRegistrationClaim(label: key.label)
        try claim.acquire()

        let error = await failure(of: client().registerKey(key, deviceIdentifier: "d"))
        #expect(error?.cause as? ConsentSigningError == .registrationInProgress)
        #expect(Mock.captured.isEmpty)

        claim.release()
        _ = try await client().registerKey(key, deviceIdentifier: "d").start()
        #expect(Mock.captured.count == 1)
    }

    @Test func registerReleasesTheClaimAfterSuccessAndAfterFailure() async throws {
        let key = try env.generateKey()

        stub(status: 403, body: errorJSON(status: 403, code: "A0E-403-0003", title: "Forbidden"))
        #expect(await failure(of: client().registerKey(key, deviceIdentifier: "d")) != nil)
        let afterFailure = ConsentRegistrationClaim(label: key.label)
        try afterFailure.acquire()
        afterFailure.release()

        stub(status: 201, body: keyJSON())
        _ = try await client().registerKey(key, deviceIdentifier: "d").start()
        #expect(key.registeredKid == TestKid)
        let afterSuccess = ConsentRegistrationClaim(label: key.label)
        try afterSuccess.acquire()
        afterSuccess.release()
    }

    // MARK: - Get

    @Test func getKeysDecodesList() async throws {
        stub(status: 200, body: Data("{\"keys\":[\(String(decoding: keyJSON(), as: UTF8.self))]}".utf8))

        let keys = try await client().getKeys().start()

        let request = try #require(Mock.captured.first).request
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/me/v1/consent-signing-keys")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        #expect(request.value(forHTTPHeaderField: "Auth0-Client") != nil)
        #expect(keys.map(\.kid) == [TestKid])
        #expect(keys.first?.deviceIdentifier == "my-phone")
    }

    @Test func getKeysDecodesEmptyList() async throws {
        stub(status: 200, body: Data("{\"keys\":[]}".utf8))
        #expect(try await client().getKeys().start().isEmpty)
    }

    @Test func getKeysFailsForUnwrappedList() async throws {
        stub(status: 200, body: Data("[\(String(decoding: keyJSON(), as: UTF8.self))]".utf8))

        let error = await failure(of: client().getKeys())

        #expect(error?.cause is DecodingError)
    }

    @Test func getKeyDecodes() async throws {
        stub(status: 200, body: keyJSON())

        let key = try await client().getKey(by: TestKid).start()

        let request = try #require(Mock.captured.first).request
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/me/v1/consent-signing-keys/\(TestKid)")
        #expect(key.kid == TestKid)
    }

    @Test func getKeyPercentEncodesTheKid() async throws {
        stub(status: 200, body: keyJSON())

        _ = try await client().getKey(by: "a/b").start()

        let url = try #require(Mock.captured.first?.request.url)
        #expect(url.absoluteString == "https://\(TestDomain)/me/v1/consent-signing-keys/a%2Fb")
    }

    @Test func deleteKeyPercentEncodesTheKid() async throws {
        stub(status: 204)

        try await client().deleteKey(by: "a/b").start()

        let url = try #require(Mock.captured.first?.request.url)
        #expect(url.absoluteString == "https://\(TestDomain)/me/v1/consent-signing-keys/a%2Fb")
    }

    @Test func getKey404MapsToMyAccountError() async {
        stub(status: 404, body: errorJSON(status: 404, code: "not_found", title: "Not Found"))

        let error = await failure(of: client().getKey(by: "csk_missing"))

        #expect(error?.statusCode == 404)
        #expect(error?.code == "not_found")
    }

    // MARK: - Delete

    @Test func deleteSendsDeleteThenRemovesOwnedLocalKey() async throws {
        _ = try env.generateRegisteredKey()
        let keyStore = env.keyStore
        let stillThereDuringRequest = LockedBox(false)
        Mock.handler = { _ in
            stillThereDuringRequest.value = keyStore.contains(label: "key")
            return (204, [:], nil)
        }

        try await client().deleteKey(by: TestKid).start()

        let request = try #require(Mock.captured.first).request
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/me/v1/consent-signing-keys/\(TestKid)")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
        #expect(request.value(forHTTPHeaderField: "Auth0-Client") != nil)
        #expect(stillThereDuringRequest.value)
        #expect(!env.keyStore.contains(label: "key"))
        #expect(env.storage.keys.isEmpty)
    }

    @Test func deleteKeepsLocalKeyOfAnotherUser() async throws {
        _ = try env.generateRegisteredKey()
        stub(status: 204)

        try await client(token: generateJWT(sub: "auth0|someone-else").string).deleteKey(by: TestKid).start()

        #expect(env.keyStore.contains(label: "key"))
        #expect(try env.metadataStore.metadata(forLabel: "key")?.kid == TestKid)
        #expect(try env.metadataStore.label(forKid: TestKid) == "key")
    }

    @Test func deleteKeepsLocalKeyRegisteredUnderAnotherKid() async throws {
        _ = try env.generateRegisteredKey()
        stub(status: 204)

        try await client().deleteKey(by: "csk_other").start()

        #expect(env.keyStore.contains(label: "key"))
        #expect(try env.metadataStore.metadata(forLabel: "key")?.kid == TestKid)
    }

    @Test func deleteKeepsLocalKeyOnServerError() async throws {
        _ = try env.generateRegisteredKey()
        stub(status: 500, body: errorJSON(status: 500, code: "server_error", title: "Server Error"))

        let error = await failure(of: client().deleteKey(by: TestKid))

        #expect(error?.statusCode == 500)
        #expect(env.keyStore.contains(label: "key"))
        #expect(try env.metadataStore.metadata(forLabel: "key") != nil)
    }

    @Test func delete204ForUnknownKidSucceeds() async throws {
        stub(status: 204)

        try await client().deleteKey(by: "csk_unknown").start()

        #expect(Mock.captured.count == 1)
    }

    @Test func deleteWithoutSubSendsDeleteAndLeavesTheLocalKeyUntouched() async throws {
        _ = try env.generateRegisteredKey()
        stub(status: 204)

        try await client(token: "opaque-token").deleteKey(by: TestKid).start()

        let request = try #require(Mock.captured.first).request
        #expect(Mock.captured.count == 1)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/me/v1/consent-signing-keys/\(TestKid)")
        #expect(env.keyStore.contains(label: "key"))
        #expect(try env.metadataStore.metadata(forLabel: "key")?.kid == TestKid)
    }

    @Test func deleteLocalFailureSurfacesError() async throws {
        let storage = FailingMetadataStorage()
        var environment = env.environment
        environment.metadataStore = ConsentKeyMetadataStore(storage: storage)
        let key = try ConsentSigningKey.generate(label: "key", protection: .biometric, environment: environment)
        try environment.metadataStore.save(env.metadata(for: key), forLabel: "key")
        storage.failsRemove = true
        stub(status: 204)

        let error = await failure(of: client(environment: environment).deleteKey(by: TestKid))

        let cause = try #require(error?.cause as? ConsentSigningError)
        #expect(ConsentSigningError.keychainOperationFailed ~= cause)
        #expect(cause.debugDescription.contains(TestKid))
        #expect(Mock.captured.count == 1)

        // The documented recovery: remove the key from this device.
        storage.failsRemove = false
        try ConsentSigningKey.delete(label: "key", environment: environment)
        #expect(!env.keyStore.contains(label: "key"))
    }

}

@Suite struct URLAppendingPathSegmentTests {

    @Test func encodesSlashAsPercent2F() {
        let url = URL(string: "https://example.com/me/v1/consent-signing-keys")! // swiftlint:disable:this force_unwrapping

        #expect(url.appending(pathSegment: "a/b").absoluteString == "https://example.com/me/v1/consent-signing-keys/a%2Fb")
    }

    @Test func leavesPlainSegmentUnchanged() {
        let url = URL(string: "https://example.com/me/v1/consent-signing-keys")! // swiftlint:disable:this force_unwrapping

        #expect(url.appending(pathSegment: "csk_123").absoluteString == "https://example.com/me/v1/consent-signing-keys/csk_123")
    }

}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}
#endif
