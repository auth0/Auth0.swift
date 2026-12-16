#if WEB_AUTH_PLATFORM
import Foundation
import Security

// The Keychain item that holds the key blob. This is the Secure Enclave key's `dataRepresentation`, which is an
// opaque reference. The private key itself never leaves the Secure Enclave.
struct ConsentKeyBlob: Equatable {
    let data: Data
    let protection: ConsentSigningProtection
}

protocol ConsentKeyStoring: Sendable {
    func get(label: String) throws(ConsentSigningError) -> ConsentKeyBlob?
    func store(_ blob: ConsentKeyBlob, label: String) throws(ConsentSigningError)
    func remove(label: String) throws(ConsentSigningError)
}

struct ConsentKeyStore: ConsentKeyStoring, @unchecked Sendable {

    static let keychainService = "com.auth0.sdk.consent-signing.key"

    var store: StoreFunction = SecItemAdd
    var retrieve: RetrieveFunction = SecItemCopyMatching
    var remove: RemoveFunction = SecItemDelete

    func get(label: String) throws(ConsentSigningError) -> ConsentKeyBlob? {
        var query = baseQuery(label: label)
        query[kSecReturnData] = true
        query[kSecReturnAttributes] = true

        var item: CFTypeRef?
        let status = retrieve(query as CFDictionary, &item)

        guard status != errSecItemNotFound else { return nil }
        guard status == errSecSuccess else {
            let message = "Unable to retrieve the key from the Keychain. OSStatus: \(status)."
            throw ConsentSigningError(code: .keychainOperationFailed(message))
        }
        guard let attributes = item as? [CFString: Any],
              let data = attributes[kSecValueData] as? Data,
              let generic = attributes[kSecAttrGeneric] as? Data,
              let rawProtection = String(data: generic, encoding: .utf8),
              let protection = ConsentSigningProtection(rawValue: rawProtection) else {
            let message = "The key stored in the Keychain is malformed."
            throw ConsentSigningError(code: .keychainOperationFailed(message))
        }
        return ConsentKeyBlob(data: data, protection: protection)
    }

    func store(_ blob: ConsentKeyBlob, label: String) throws(ConsentSigningError) {
        var query = baseQuery(label: label)
        #if !os(macOS)
        query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        query[kSecAttrGeneric] = Data(blob.protection.rawValue.utf8)
        query[kSecValueData] = blob.data

        let status = store(query as CFDictionary, nil)
        // Another caller can add the same label between the caller's existence check and this add.
        guard status != errSecDuplicateItem else { throw ConsentSigningError.keyAlreadyExists }
        guard status == errSecSuccess else {
            let message = "Unable to store the key in the Keychain. OSStatus: \(status)."
            throw ConsentSigningError(code: .keychainOperationFailed(message))
        }
    }

    func remove(label: String) throws(ConsentSigningError) {
        let status = remove(baseQuery(label: label) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            let message = "Unable to delete the key from the Keychain. OSStatus: \(status)."
            throw ConsentSigningError(code: .keychainOperationFailed(message))
        }
    }

    private func baseQuery(label: String) -> [CFString: Any] {
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.keychainService,
            kSecAttrAccount: label
        ]
    }

}
#endif
