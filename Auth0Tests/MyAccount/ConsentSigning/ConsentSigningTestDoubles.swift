#if WEB_AUTH_PLATFORM
import Testing
import Foundation
import CryptoKit
import LocalAuthentication
@testable import Auth0

// Test doubles for the consent signing key. The software P-256 key lives only in the test target: production code
// must never create a key that is not backed by the Secure Enclave.

let TestNow = Date(timeIntervalSince1970: 1776169800) // 2026-04-14T12:30:00Z
let TestKid = "csk_test"
let TestDomain = "tenant.auth0.com"
let TestSub = "auth0|user"

final class SigningRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _reasons: [String] = []
    private var _error: ConsentSigningError?
    private var _waitsForCancellation = false
    private var _promptShown: CheckedContinuation<Void, Never>?

    var reasons: [String] { lock.withLock { _reasons } }
    var error: ConsentSigningError? {
        get { lock.withLock { _error } }
        set { lock.withLock { _error = newValue } }
    }
    // When set, signing acts like a prompt that stays open until the signing is cancelled.
    var waitsForCancellation: Bool {
        get { lock.withLock { _waitsForCancellation } }
        set { lock.withLock { _waitsForCancellation = newValue } }
    }

    func record(reason: String) {
        let promptShown: CheckedContinuation<Void, Never>? = lock.withLock {
            _reasons.append(reason)
            defer { _promptShown = nil }
            return _promptShown
        }
        promptShown?.resume()
    }

    // Returns once signing has started, that is, once the prompt would be on screen.
    func waitForPrompt() async {
        await withCheckedContinuation { continuation in
            let shown: Bool = lock.withLock {
                guard _reasons.isEmpty else { return true }
                _promptShown = continuation
                return false
            }
            if shown { continuation.resume() }
        }
    }
}

struct SoftwareConsentPrivateKey: ConsentPrivateKey {

    let key: P256.Signing.PrivateKey
    let recorder: SigningRecorder

    var publicKey: P256.Signing.PublicKey { key.publicKey }
    var dataRepresentation: Data { key.rawRepresentation }

    func signature(for data: Data,
                   reason: String,
                   cancellation: ConsentSigningCancellation) throws(ConsentSigningError) -> Data {
        if recorder.waitsForCancellation {
            let dismissed = DispatchSemaphore(value: 0)
            if cancellation.onCancel({ dismissed.signal() }) {
                recorder.record(reason: reason)
                dismissed.wait()
            }
            // Like an invalidated `LAContext`.
            throw ConsentSigningError(code: .signingCancelled, cause: LAError(.appCancel))
        }
        recorder.record(reason: reason)
        if let error = recorder.error { throw error }
        do {
            return try key.signature(for: data).rawRepresentation
        } catch {
            throw ConsentSigningError(code: .cryptoOperationFailed("Unable to sign."), cause: error)
        }
    }

}

final class SoftwareConsentKeyProvider: ConsentKeyProvider, @unchecked Sendable {

    private let lock = NSLock()
    private var _isAvailable = true
    private var _checkError: ConsentSigningError?
    private var _checkedProtections: [ConsentSigningProtection] = []
    private var _generateCount = 0
    private var _restoreCount = 0
    let recorder = SigningRecorder()

    var isAvailable: Bool {
        get { lock.withLock { _isAvailable } }
        set { lock.withLock { _isAvailable = newValue } }
    }
    var checkError: ConsentSigningError? {
        get { lock.withLock { _checkError } }
        set { lock.withLock { _checkError = newValue } }
    }
    var checkedProtections: [ConsentSigningProtection] { lock.withLock { _checkedProtections } }
    var generateCount: Int { lock.withLock { _generateCount } }
    var restoreCount: Int { lock.withLock { _restoreCount } }

    func checkCanUse(_ protection: ConsentSigningProtection) throws(ConsentSigningError) {
        let error: ConsentSigningError? = lock.withLock {
            _checkedProtections.append(protection)
            return _checkError
        }
        if let error { throw error }
    }

    func generate(_ protection: ConsentSigningProtection) throws(ConsentSigningError) -> ConsentPrivateKey {
        lock.withLock { _generateCount += 1 }
        return SoftwareConsentPrivateKey(key: P256.Signing.PrivateKey(), recorder: recorder)
    }

    func restore(_ data: Data) throws(ConsentSigningError) -> ConsentPrivateKey {
        lock.withLock { _restoreCount += 1 }
        do {
            return SoftwareConsentPrivateKey(key: try P256.Signing.PrivateKey(rawRepresentation: data),
                                             recorder: recorder)
        } catch {
            throw ConsentSigningError(code: .cryptoOperationFailed("Unable to restore."), cause: error)
        }
    }

}

final class InMemoryConsentKeyStore: ConsentKeyStoring, @unchecked Sendable {

    private let lock = NSLock()
    private var blobs: [String: ConsentKeyBlob] = [:]
    private var _getCount = 0
    private var _storeError: ConsentSigningError?

    var getCount: Int { lock.withLock { _getCount } }
    var storeError: ConsentSigningError? {
        get { lock.withLock { _storeError } }
        set { lock.withLock { _storeError = newValue } }
    }
    func contains(label: String) -> Bool { lock.withLock { blobs[label] != nil } }

    func get(label: String) throws(ConsentSigningError) -> ConsentKeyBlob? {
        lock.withLock {
            _getCount += 1
            return blobs[label]
        }
    }

    func store(_ blob: ConsentKeyBlob, label: String) throws(ConsentSigningError) {
        let error: ConsentSigningError? = lock.withLock {
            if _storeError == nil { blobs[label] = blob }
            return _storeError
        }
        if let error { throw error }
    }

    func remove(label: String) throws(ConsentSigningError) {
        lock.withLock { blobs[label] = nil }
    }

}

final class InMemoryMetadataStorage: ConsentMetadataStorage, @unchecked Sendable {

    private let lock = NSLock()
    private var items: [String: String] = [:]

    var keys: Set<String> { lock.withLock { Set(items.keys) } }

    func value(forKey key: String) throws -> String? { lock.withLock { items[key] } }
    func setValue(_ value: String, forKey key: String) throws { lock.withLock { items[key] = value } }
    func removeValue(forKey key: String) throws { lock.withLock { items[key] = nil } }

}

struct TestEnvironment {

    let provider = SoftwareConsentKeyProvider()
    let keyStore = InMemoryConsentKeyStore()
    let storage = InMemoryMetadataStorage()

    var metadataStore: ConsentKeyMetadataStore { ConsentKeyMetadataStore(storage: storage) }

    var environment: ConsentSigningEnvironment {
        return ConsentSigningEnvironment(keyProvider: provider,
                                         keyStore: keyStore,
                                         metadataStore: metadataStore,
                                         now: { TestNow })
    }

    func metadata(for key: ConsentSigningKey, kid: String = TestKid) -> ConsentKeyMetadataStore.Metadata {
        return .init(kid: kid,
                     domain: TestDomain,
                     sub: TestSub,
                     thumbprint: ECPublicKey(from: key.publicKey).thumbprint(),
                     expiresAt: nil)
    }

    func generateKey(label: String = "key", protection: ConsentSigningProtection = .biometric) throws -> ConsentSigningKey {
        return try ConsentSigningKey.generate(label: label, protection: protection, environment: environment)
    }

    func generateRegisteredKey(label: String = "key") throws -> ConsentSigningKey {
        let key = try generateKey(label: label)
        try metadataStore.save(metadata(for: key), forLabel: label)
        return key
    }

}

let DefaultAuthorizationDetails = """
[{"type":"money_transfer","instructedAmount":{"amount":"123.50","currency":"EUR"}}]
"""

func makeConsent(details: String? = DefaultAuthorizationDetails,
                 createdAt: String = "2026-04-14T12:00:00.000Z",
                 expiresAt: String = "2026-04-14T13:00:00.000Z") throws -> Consent {
    let requestedDetails = details.map { "{\"authorization_details\":\($0)}" } ?? "{}"
    let json = "{\"id\":\"cns_1\",\"requested_details\":\(requestedDetails),\"created_at\":\"\(createdAt)\",\"expires_at\":\"\(expiresAt)\"}"
    let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    return try #require(Consent(json: object))
}
#endif
