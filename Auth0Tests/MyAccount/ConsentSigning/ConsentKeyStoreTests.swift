#if WEB_AUTH_PLATFORM
import Testing
import Foundation
import Security
@testable import Auth0

private final class QueryRecorder: @unchecked Sendable {
    var query: [CFString: Any] = [:]
}

struct ConsentKeyStoreTests {

    private let blob = ConsentKeyBlob(data: Data([1, 2, 3]), protection: .deviceCredential)

    private func makeStore(recorder: QueryRecorder = QueryRecorder(),
                           storeStatus: OSStatus = errSecSuccess,
                           retrieveStatus: OSStatus = errSecSuccess,
                           retrieved: CFTypeRef? = nil,
                           removeStatus: OSStatus = errSecSuccess) -> ConsentKeyStore {
        var store = ConsentKeyStore()
        store.store = { query, _ in
            recorder.query = (query as? [CFString: Any]) ?? [:]
            return storeStatus
        }
        store.retrieve = { query, result in
            recorder.query = (query as? [CFString: Any]) ?? [:]
            result?.pointee = retrieved
            return retrieveStatus
        }
        store.remove = { query in
            recorder.query = (query as? [CFString: Any]) ?? [:]
            return removeStatus
        }
        return store
    }

    @Test func storeQueryHasServiceAccountAccessibilityAndGeneric() throws {
        let recorder = QueryRecorder()
        try makeStore(recorder: recorder).store(blob, label: "my-label")

        let query = recorder.query
        #expect(query[kSecClass] as! CFString == kSecClassGenericPassword) // swiftlint:disable:this force_cast
        #expect(query[kSecAttrService] as? String == "com.auth0.sdk.consent-signing.key")
        #expect(query[kSecAttrAccount] as? String == "my-label")
        #expect(query[kSecValueData] as? Data == Data([1, 2, 3]))
        #expect(query[kSecAttrGeneric] as? Data == Data("deviceCredential".utf8))
        #if !os(macOS)
        #expect(query[kSecAttrAccessible] as! CFString == kSecAttrAccessibleWhenUnlockedThisDeviceOnly) // swiftlint:disable:this force_cast
        #endif
    }

    @Test func storeFailureThrowsKeychainOperationFailed() {
        let store = makeStore(storeStatus: errSecInteractionNotAllowed)
        #expect(throws: ConsentSigningError.self) { try store.store(blob, label: "l") }
        do {
            try store.store(blob, label: "l")
        } catch {
            #expect(ConsentSigningError.keychainOperationFailed ~= error)
            #expect(error.message.contains("\(errSecInteractionNotAllowed)"))
        }
    }

    @Test func storeDuplicateItemThrowsKeyAlreadyExists() {
        let store = makeStore(storeStatus: errSecDuplicateItem)
        #expect(throws: ConsentSigningError.self) { try store.store(blob, label: "l") }
        do {
            try store.store(blob, label: "l")
        } catch {
            #expect(ConsentSigningError.keyAlreadyExists ~= error)
        }
    }

    @Test func getQueryRequestsDataAndAttributes() throws {
        let recorder = QueryRecorder()
        _ = try makeStore(recorder: recorder, retrieveStatus: errSecItemNotFound).get(label: "my-label")

        #expect(recorder.query[kSecAttrService] as? String == "com.auth0.sdk.consent-signing.key")
        #expect(recorder.query[kSecAttrAccount] as? String == "my-label")
        #expect(recorder.query[kSecReturnData] as? Bool == true)
        #expect(recorder.query[kSecReturnAttributes] as? Bool == true)
    }

    @Test func getReturnsNilWhenItemNotFound() throws {
        #expect(try makeStore(retrieveStatus: errSecItemNotFound).get(label: "l") == nil)
    }

    @Test func getReturnsBlobWithProtection() throws {
        let item: [CFString: Any] = [kSecValueData: Data([9]), kSecAttrGeneric: Data("biometric".utf8)]
        let result = try makeStore(retrieved: item as CFDictionary).get(label: "l")
        #expect(result == ConsentKeyBlob(data: Data([9]), protection: .biometric))
    }

    @Test func getFailureThrowsKeychainOperationFailed() {
        let store = makeStore(retrieveStatus: errSecInteractionNotAllowed)
        #expect(throws: ConsentSigningError.self) { try store.get(label: "l") }
        do {
            _ = try store.get(label: "l")
        } catch {
            #expect(ConsentSigningError.keychainOperationFailed ~= error)
        }
    }

    @Test func getWithUnknownProtectionThrowsKeychainOperationFailed() {
        let item: [CFString: Any] = [kSecValueData: Data([9]), kSecAttrGeneric: Data("weird".utf8)]
        let store = makeStore(retrieved: item as CFDictionary)
        do {
            _ = try store.get(label: "l")
            Issue.record("Expected an error")
        } catch {
            #expect(ConsentSigningError.keychainOperationFailed ~= error)
        }
    }

    @Test(arguments: [errSecSuccess, errSecItemNotFound])
    func removeSucceedsForSuccessAndNotFound(status: OSStatus) throws {
        try makeStore(removeStatus: status).remove(label: "l")
    }

    @Test func removeFailureThrowsKeychainOperationFailed() {
        let store = makeStore(removeStatus: errSecInteractionNotAllowed)
        do {
            try store.remove(label: "l")
            Issue.record("Expected an error")
        } catch {
            #expect(ConsentSigningError.keychainOperationFailed ~= error)
        }
    }

}
#endif
