#if WEB_AUTH_PLATFORM
import Foundation
import SimpleKeychain

protocol ConsentMetadataStorage: Sendable {

    func value(forKey key: String) throws -> String?
    func setValue(_ value: String, forKey key: String) throws
    func removeValue(forKey key: String) throws

}

extension SimpleKeychain: ConsentMetadataStorage {

    func value(forKey key: String) throws -> String? {
        do {
            return try self.string(forKey: key)
        } catch let error as SimpleKeychainError where error == .itemNotFound {
            return nil
        }
    }

    func setValue(_ value: String, forKey key: String) throws {
        try self.set(value, forKey: key)
    }

    func removeValue(forKey key: String) throws {
        do {
            try self.deleteItem(forKey: key)
        } catch let error as SimpleKeychainError where error == .itemNotFound {
            return
        }
    }

}

// Local registration data for a key: the kid Auth0 assigned and who it belongs to. Each label has an entry, and a
// reverse index maps a kid back to its label, because `SimpleKeychain.keys()` is not accessible.
struct ConsentKeyMetadataStore: Sendable {

    struct Metadata: Codable, Equatable {
        var version = 1
        let kid: String
        let domain: String
        let sub: String
        let thumbprint: String
        let expiresAt: Date?

        // A registration without an expiry date doesn't expire.
        func isExpired(at now: Date) -> Bool {
            guard let expiresAt else { return false }
            return expiresAt <= now
        }
    }

    static let keychainService = "com.auth0.sdk.consent-signing.metadata"

    let storage: any ConsentMetadataStorage

    init(storage: any ConsentMetadataStorage = SimpleKeychain(service: ConsentKeyMetadataStore.keychainService,
                                                              accessibility: .whenUnlockedThisDeviceOnly)) {
        self.storage = storage
    }

    func metadata(forLabel label: String) throws(ConsentSigningError) -> Metadata? {
        do {
            guard let string = try storage.value(forKey: Self.labelKey(label)) else { return nil }
            return try Self.decoder.decode(Metadata.self, from: Data(string.utf8))
        } catch {
            throw Self.keychainError("Unable to read the key metadata.", cause: error)
        }
    }

    func label(forKid kid: String) throws(ConsentSigningError) -> String? {
        do {
            return try storage.value(forKey: Self.kidKey(kid))
        } catch {
            throw Self.keychainError("Unable to read the key metadata index.", cause: error)
        }
    }

    // Writes the index, then the entry, then removes the index of the kid this label had before, if it changed.
    // The entry goes last so a failed write never leaves a registration behind: an index without a matching entry
    // is ignored.
    func save(_ metadata: Metadata, forLabel label: String) throws(ConsentSigningError) {
        do {
            let data = try Self.encoder.encode(metadata)
            guard let string = String(data: data, encoding: .utf8) else {
                throw EncodingError.invalidValue(metadata, .init(codingPath: [], debugDescription: "Not UTF-8."))
            }
            let previous = try storage.value(forKey: Self.labelKey(label))
                .flatMap { try? Self.decoder.decode(Metadata.self, from: Data($0.utf8)) }
            try storage.setValue(label, forKey: Self.kidKey(metadata.kid))
            try storage.setValue(string, forKey: Self.labelKey(label))
            if let previous, previous.kid != metadata.kid {
                try? storage.removeValue(forKey: Self.kidKey(previous.kid))
            }
        } catch {
            throw Self.keychainError("Unable to store the key metadata.", cause: error)
        }
    }

    // Deletes the index, then the entry. A corrupt entry is deleted too, only its index can't be found.
    func delete(forLabel label: String) throws(ConsentSigningError) {
        do {
            if let string = try storage.value(forKey: Self.labelKey(label)),
               let existing = try? Self.decoder.decode(Metadata.self, from: Data(string.utf8)) {
                try storage.removeValue(forKey: Self.kidKey(existing.kid))
            }
            try storage.removeValue(forKey: Self.labelKey(label))
        } catch {
            throw Self.keychainError("Unable to delete the key metadata.", cause: error)
        }
    }

    // MARK: - Private

    private static func labelKey(_ label: String) -> String { "label:\(label)" }
    private static func kidKey(_ kid: String) -> String { "kid:\(kid)" }

    private static func keychainError(_ message: String, cause: Error) -> ConsentSigningError {
        return ConsentSigningError(code: .keychainOperationFailed(message), cause: cause)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

}
#endif
