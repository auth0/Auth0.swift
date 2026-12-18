#if WEB_AUTH_PLATFORM
import Testing
import Foundation
import CryptoKit
@preconcurrency import LocalAuthentication
@testable import Auth0

struct ConsentSigningKeyTests {

    let env = TestEnvironment()

    // MARK: - Generate

    @Test func generateThrowsHardwareUnavailableWhenNoSecureEnclave() {
        env.provider.isAvailable = false
        #expect(throws: ConsentSigningError.hardwareUnavailable) { try env.generateKey() }
        #expect(env.provider.generateCount == 0)
        #expect(env.provider.checkedProtections.isEmpty)
    }

    @Test func generateThrowsBiometricUnavailable() {
        env.provider.checkError = .biometricUnavailable
        #expect(throws: ConsentSigningError.biometricUnavailable) { try env.generateKey() }
        #expect(env.provider.generateCount == 0)
        #expect(!env.keyStore.contains(label: "key"))
    }

    @Test func generateThrowsPasscodeNotSet() {
        env.provider.checkError = .passcodeNotSet
        #expect(throws: ConsentSigningError.passcodeNotSet) { try env.generateKey(protection: .deviceCredential) }
        #expect(env.provider.checkedProtections == [.deviceCredential])
    }

    @Test func generateThrowsKeyAlreadyExistsForSameLabel() throws {
        _ = try env.generateKey()
        #expect(throws: ConsentSigningError.keyAlreadyExists) { try env.generateKey() }
        #expect(env.provider.generateCount == 1)
    }

    @Test func generateStoresBlobAndProtection() throws {
        let key = try env.generateKey(label: "a", protection: .deviceCredential)
        let blob = try #require(try env.keyStore.get(label: "a"))
        #expect(blob.protection == .deviceCredential)
        #expect(key.protection == .deviceCredential)
        #expect(key.label == "a")
        let restored = try P256.Signing.PrivateKey(rawRepresentation: blob.data)
        #expect(restored.publicKey.rawRepresentation == key.publicKey.rawRepresentation)
    }

    @Test func generateFailureToStoreThrowsKeychainOperationFailed() {
        env.keyStore.storeError = ConsentSigningError(code: .keychainOperationFailed("store failed"))
        do {
            _ = try env.generateKey()
            Issue.record("Expected an error")
        } catch {
            #expect(ConsentSigningError.keychainOperationFailed ~= error)
        }
    }

    @Test func generateClearsStaleMetadata() throws {
        try env.metadataStore.save(.init(kid: "csk_old", domain: "d", sub: "s", thumbprint: "old", expiresAt: nil),
                                   forLabel: "key")
        let key = try env.generateKey()
        #expect(try env.metadataStore.metadata(forLabel: "key") == nil)
        #expect(try env.metadataStore.label(forKid: "csk_old") == nil)
        #expect(key.registeredKid == nil)
    }

    // MARK: - Load

    @Test func loadReturnsNilWhenMissing() throws {
        #expect(try ConsentSigningKey.load(label: "nope", environment: env.environment) == nil)
    }

    @Test func loadRestoresPublicKeyAndProtection() throws {
        let key = try env.generateKey(label: "a", protection: .deviceCredential)
        let loaded = try #require(try ConsentSigningKey.load(label: "a", environment: env.environment))
        #expect(loaded.label == "a")
        #expect(loaded.protection == .deviceCredential)
        #expect(loaded.publicKey.rawRepresentation == key.publicKey.rawRepresentation)
    }

    @Test func loadDoesNotSign() throws {
        _ = try env.generateKey()
        _ = try ConsentSigningKey.load(label: "key", environment: env.environment)
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    // MARK: - Delete

    @Test func deleteIsIdempotent() throws {
        try ConsentSigningKey.delete(label: "never", environment: env.environment)
        _ = try env.generateKey()
        try ConsentSigningKey.delete(label: "key", environment: env.environment)
        try ConsentSigningKey.delete(label: "key", environment: env.environment)
    }

    @Test func deleteRemovesBlobAndMetadata() throws {
        _ = try env.generateRegisteredKey()
        try ConsentSigningKey.delete(label: "key", environment: env.environment)
        #expect(!env.keyStore.contains(label: "key"))
        #expect(env.storage.keys.isEmpty)
        #expect(try ConsentSigningKey.load(label: "key", environment: env.environment) == nil)
    }

    // MARK: - Registered kid

    @Test func registeredKidNilWithoutMetadata() throws {
        #expect(try env.generateKey().registeredKid == nil)
    }

    @Test func registeredKidReturnsKidWhenThumbprintMatches() throws {
        #expect(try env.generateRegisteredKey().registeredKid == TestKid)
    }

    @Test func registeredKidNilOnThumbprintMismatch() throws {
        let key = try env.generateKey()
        var metadata = env.metadata(for: key)
        metadata = .init(kid: metadata.kid, domain: metadata.domain, sub: metadata.sub, thumbprint: "other", expiresAt: nil)
        try env.metadataStore.save(metadata, forLabel: "key")
        #expect(key.registeredKid == nil)
    }

    @Test func registeredKidNilWhenRegistrationExpired() throws {
        let key = try env.generateKey()
        var metadata = env.metadata(for: key)
        metadata = .init(kid: metadata.kid, domain: metadata.domain, sub: metadata.sub, thumbprint: metadata.thumbprint,
                         expiresAt: TestNow.addingTimeInterval(-1))
        try env.metadataStore.save(metadata, forLabel: "key")
        #expect(key.registeredKid == nil)
    }

    @Test func registeredKidSurvivesUntilExpiry() throws {
        let key = try env.generateKey()
        var metadata = env.metadata(for: key)
        metadata = .init(kid: metadata.kid, domain: metadata.domain, sub: metadata.sub, thumbprint: metadata.thumbprint,
                         expiresAt: TestNow.addingTimeInterval(60))
        try env.metadataStore.save(metadata, forLabel: "key")
        #expect(key.registeredKid == TestKid)
    }

    @Test func registeredKidNilWhenMetadataIsCorrupt() throws {
        let key = try env.generateKey()
        try env.storage.setValue("not json", forKey: "label:key")
        #expect(key.registeredKid == nil)
    }

    // MARK: - Sign

    @Test func signThrowsConsentExpiredBeforeAnyKeyAccess() async throws {
        let key = try env.generateRegisteredKey()
        let getCountBefore = env.keyStore.getCount
        let restoreCountBefore = env.provider.restoreCount
        let consent = try makeConsent(expiresAt: "2026-04-14T12:30:00.000Z") // equals now

        await #expect(throws: ConsentSigningError.consentExpired) { try await key.sign(consent, reason: "r") }
        #expect(env.keyStore.getCount == getCountBefore)
        #expect(env.provider.restoreCount == restoreCountBefore)
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    @Test(arguments: [nil, "[]"] as [String?])
    func signThrowsNothingToSignForNilAndEmptyDetails(details: String?) async throws {
        let key = try env.generateRegisteredKey()
        let consent = try makeConsent(details: details)
        await #expect(throws: ConsentSigningError.nothingToSign) { try await key.sign(consent, reason: "r") }
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    @Test func signThrowsKeyNotRegisteredWhenRegistrationExpired() async throws {
        let key = try env.generateKey()
        let metadata = env.metadata(for: key)
        try env.metadataStore.save(.init(kid: metadata.kid, domain: metadata.domain, sub: metadata.sub,
                                         thumbprint: metadata.thumbprint, expiresAt: TestNow.addingTimeInterval(-1)),
                                   forLabel: "key")
        let consent = try makeConsent()
        await #expect(throws: ConsentSigningError.keyNotRegistered) { try await key.sign(consent, reason: "r") }
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    @Test func signThrowsKeyNotRegistered() async throws {
        let key = try env.generateKey()
        let consent = try makeConsent()
        await #expect(throws: ConsentSigningError.keyNotRegistered) { try await key.sign(consent, reason: "r") }
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    @Test func signThrowsKeychainOperationFailedWhenMetadataCannotBeRead() async throws {
        let key = try env.generateRegisteredKey()
        try env.storage.setValue("not json", forKey: "label:key")
        let restoreCountBefore = env.provider.restoreCount
        let consent = try makeConsent()

        let error = await #expect(throws: ConsentSigningError.self) { try await key.sign(consent, reason: "r") }

        #expect(error.map { ConsentSigningError.keychainOperationFailed ~= $0 } == true)
        #expect(env.provider.restoreCount == restoreCountBefore)
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    @Test func signThrowsKeyNotFound() async throws {
        let key = try env.generateRegisteredKey()
        try env.keyStore.remove(label: "key")
        let consent = try makeConsent()
        await #expect(throws: ConsentSigningError.keyNotFound) { try await key.sign(consent, reason: "r") }
    }

    @Test func signReturnsVerifiableES256JWS() async throws {
        let key = try env.generateRegisteredKey()
        let consent = try makeConsent()

        let signature = try await key.sign(consent, reason: "Confirm payment")

        #expect(signature.kid == TestKid)
        #expect(signature.consentId == consent.id)
        let parts = signature.jws.split(separator: ".").map(String.init)
        #expect(parts.count == 3)

        let header = try #require(Data(base64URLEncoded: parts[0]))
        #expect(String(decoding: header, as: UTF8.self) == "{\"alg\":\"ES256\",\"kid\":\"csk_test\"}")

        let payload = try #require(Data(base64URLEncoded: parts[1]))
        let payloadObject = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(payloadObject["consent_id"] as? String == "cns_1")
        #expect(payloadObject["created_at"] as? String == "2026-04-14T12:00:00.000Z")
        #expect(payloadObject["authorization_details"] != nil)

        let raw = try #require(Data(base64URLEncoded: parts[2]))
        #expect(raw.count == 64)
        let ecdsa = try P256.Signing.ECDSASignature(rawRepresentation: raw)
        #expect(key.publicKey.isValidSignature(ecdsa, for: Data("\(parts[0]).\(parts[1])".utf8)))
    }

    @Test func signPassesReasonToKey() async throws {
        let key = try env.generateRegisteredKey()
        _ = try await key.sign(try makeConsent(), reason: "Approve transfer of 123.50 EUR")
        #expect(env.provider.recorder.reasons == ["Approve transfer of 123.50 EUR"])
    }

    @Test(arguments: [
        (LAError.userCancel, ConsentSigningError.signingCancelled),
        (.appCancel, .signingCancelled),
        (.systemCancel, .signingCancelled),
        (.userFallback, .signingCancelled),
        (.authenticationFailed, .signingCancelled),
        (.biometryLockout, .lockedOut),
        (.biometryNotAvailable, .biometricUnavailable),
        (.biometryNotEnrolled, .biometricUnavailable),
        (.passcodeNotSet, .passcodeNotSet),
        (.notInteractive, .cryptoOperationFailed)
    ] as [(LAError.Code, ConsentSigningError)])
    func signMapsKeyErrors(code: LAError.Code, expected: ConsentSigningError) {
        let original = LAError(code)
        let mapped = ConsentSigningError.mapSigningError(original)
        #expect(expected ~= mapped)
        #expect((mapped.cause as? LAError)?.code == code)
    }

    @Test func signMapsWrappedLAError() {
        let wrapped = NSError(domain: "CryptoKit.CryptoKitError",
                              code: 1,
                              userInfo: [NSUnderlyingErrorKey: LAError(.biometryLockout) as NSError])
        #expect(ConsentSigningError.lockedOut ~= ConsentSigningError.mapSigningError(wrapped))
    }

    @Test(arguments: [
        (-3, .keyInvalidated),       // TKError.corruptedData
        (-6, .keyInvalidated),       // TKError.objectNotFound
        (-4, .signingCancelled),     // TKError.canceledByUser
        (-5, .signingCancelled),     // TKError.authenticationFailed
        (-2, .cryptoOperationFailed) // TKError.communicationError
    ] as [(Int, ConsentSigningError)])
    func signMapsTokenErrors(code: Int, expected: ConsentSigningError) {
        let mapped = ConsentSigningError.mapSigningError(NSError(domain: "CryptoTokenKit", code: code))
        #expect(expected ~= mapped)
        #expect((mapped.cause as NSError?)?.code == code)
    }

    @Test func signMapsMissingKeychainItemToKeyInvalidated() {
        let notFound = NSError(domain: NSOSStatusErrorDomain, code: Int(errSecItemNotFound))
        #expect(ConsentSigningError.keyInvalidated ~= ConsentSigningError.mapSigningError(notFound))
    }

    @Test func signDoesNotMapInvalidKeyDescriptionToKeyInvalidated() {
        let error = NSError(domain: "other", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid key"])
        #expect(ConsentSigningError.cryptoOperationFailed ~= ConsentSigningError.mapSigningError(error))
    }

    @Test func signMapsOtherErrorsToCryptoOperationFailedWithCause() {
        let mapped = ConsentSigningError.mapSigningError(NSError(domain: "other", code: 7))
        #expect(ConsentSigningError.cryptoOperationFailed ~= mapped)
        #expect((mapped.cause as NSError?)?.code == 7)
    }

    @Test func signPropagatesKeyErrors() async throws {
        let key = try env.generateRegisteredKey()
        env.provider.recorder.error = .lockedOut
        await #expect(throws: ConsentSigningError.lockedOut) { try await key.sign(try makeConsent(), reason: "r") }
    }

    @Test func signCancellationDismissesPromptAndThrowsSigningCancelled() async throws {
        let key = try env.generateRegisteredKey()
        let consent = try makeConsent()
        env.provider.recorder.waitsForCancellation = true

        let task = Task { try await key.sign(consent, reason: "r") }
        await env.provider.recorder.waitForPrompt()
        task.cancel()

        let error = try #require(await #expect(throws: ConsentSigningError.self) { try await task.value })
        #expect(ConsentSigningError.signingCancelled ~= error)
        #expect((error.cause as? LAError)?.code == .appCancel)
    }

    @Test func signThrowsSigningCancelledWithoutPromptingWhenAlreadyCancelled() async throws {
        let key = try env.generateRegisteredKey()
        let consent = try makeConsent()

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await key.sign(consent, reason: "r")
        }

        await #expect(throws: ConsentSigningError.signingCancelled) { try await task.value }
        #expect(env.provider.recorder.reasons.isEmpty)
    }

    @Test func signCallbackDeliversResultOnMainActor() async throws {
        let key = try env.generateRegisteredKey()
        let consent = try makeConsent()

        let result = await withCheckedContinuation { continuation in
            key.sign(consent, reason: "r") { result in
                #expect(Thread.isMainThread)
                continuation.resume(returning: result)
            }
        }

        #expect(try result.get().kid == TestKid)
    }

    @Test func signCallbackDeliversFailure() async throws {
        let key = try env.generateKey()
        let consent = try makeConsent()

        let result = await withCheckedContinuation { continuation in
            key.sign(consent, reason: "r") { continuation.resume(returning: $0) }
        }

        #expect(throws: ConsentSigningError.keyNotRegistered) { try result.get() }
    }

}

private extension Data {

    init?(base64URLEncoded string: String) {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        self.init(base64Encoded: base64)
    }

}
#endif
