#if WEB_AUTH_PLATFORM
import Testing
import Foundation
@testable import Auth0

// Fails every write of a label entry. Index writes succeed.
private final class EntryWriteFailingStorage: ConsentMetadataStorage, @unchecked Sendable {
    let base = InMemoryMetadataStorage()

    func value(forKey key: String) throws -> String? { try base.value(forKey: key) }

    func setValue(_ value: String, forKey key: String) throws {
        if key.hasPrefix("label:") { throw URLError(.cannotWriteToFile) }
        try base.setValue(value, forKey: key)
    }

    func removeValue(forKey key: String) throws { try base.removeValue(forKey: key) }
}

struct ConsentKeyMetadataStoreTests {

    private let storage = InMemoryMetadataStorage()
    private var store: ConsentKeyMetadataStore { ConsentKeyMetadataStore(storage: storage) }

    private let metadata = ConsentKeyMetadataStore.Metadata(kid: "csk_1",
                                                            domain: "tenant.auth0.com",
                                                            sub: "auth0|1",
                                                            thumbprint: "thumb",
                                                            expiresAt: Date(timeIntervalSince1970: 1776171600))

    @Test func savesAndLoadsMetadata() throws {
        try store.save(metadata, forLabel: "a")
        #expect(try store.metadata(forLabel: "a") == metadata)
        #expect(metadata.version == 1)
    }

    @Test func roundTripsWithoutExpiry() throws {
        let value = ConsentKeyMetadataStore.Metadata(kid: "csk_2", domain: "d", sub: "s", thumbprint: "t", expiresAt: nil)
        try store.save(value, forLabel: "a")
        #expect(try store.metadata(forLabel: "a") == value)
    }

    @Test func loadReturnsNilWhenMissing() throws {
        #expect(try store.metadata(forLabel: "missing") == nil)
        #expect(try store.label(forKid: "missing") == nil)
    }

    @Test func writesEntryAndKidIndex() throws {
        try store.save(metadata, forLabel: "a")
        #expect(storage.keys == ["label:a", "kid:csk_1"])
        #expect(try store.label(forKid: "csk_1") == "a")
    }

    @Test func failedEntryWriteLeavesNoEntry() throws {
        let failing = EntryWriteFailingStorage()
        let store = ConsentKeyMetadataStore(storage: failing)

        #expect(throws: ConsentSigningError.self) { try store.save(metadata, forLabel: "a") }
        #expect(try store.metadata(forLabel: "a") == nil)
    }

    @Test func overwritingWithANewKidRemovesTheOldIndex() throws {
        try store.save(metadata, forLabel: "a")
        let newer = ConsentKeyMetadataStore.Metadata(kid: "csk_2", domain: "d", sub: "s", thumbprint: "t", expiresAt: nil)
        try store.save(newer, forLabel: "a")
        #expect(storage.keys == ["label:a", "kid:csk_2"])
        #expect(try store.label(forKid: "csk_1") == nil)
        #expect(try store.label(forKid: "csk_2") == "a")
    }

    @Test func overwritingWithTheSameKidKeepsTheIndex() throws {
        try store.save(metadata, forLabel: "a")
        try store.save(metadata, forLabel: "a")
        #expect(storage.keys == ["label:a", "kid:csk_1"])
    }

    @Test func expiryIsInclusiveAndOptional() {
        let now = Date(timeIntervalSince1970: 1000)
        func value(_ expiresAt: Date?) -> ConsentKeyMetadataStore.Metadata {
            .init(kid: "k", domain: "d", sub: "s", thumbprint: "t", expiresAt: expiresAt)
        }
        #expect(!value(nil).isExpired(at: now))
        #expect(!value(Date(timeIntervalSince1970: 1001)).isExpired(at: now))
        #expect(value(Date(timeIntervalSince1970: 1000)).isExpired(at: now))
        #expect(value(Date(timeIntervalSince1970: 999)).isExpired(at: now))
    }

    @Test func deleteRemovesEntryAndIndex() throws {
        try store.save(metadata, forLabel: "a")
        try store.delete(forLabel: "a")
        #expect(storage.keys.isEmpty)
    }

    @Test func deleteIsIdempotent() throws {
        try store.delete(forLabel: "never-saved")
        try store.save(metadata, forLabel: "a")
        try store.delete(forLabel: "a")
        try store.delete(forLabel: "a")
        #expect(storage.keys.isEmpty)
    }

    @Test func deleteLeavesOtherLabelsAlone() throws {
        try store.save(metadata, forLabel: "a")
        let other = ConsentKeyMetadataStore.Metadata(kid: "csk_2", domain: "d", sub: "s", thumbprint: "t", expiresAt: nil)
        try store.save(other, forLabel: "b")
        try store.delete(forLabel: "a")
        #expect(try store.metadata(forLabel: "b") == other)
        #expect(try store.label(forKid: "csk_2") == "b")
    }

    @Test func corruptEntryThrowsKeychainOperationFailed() throws {
        try storage.setValue("not json", forKey: "label:a")
        do {
            _ = try store.metadata(forLabel: "a")
            Issue.record("Expected an error")
        } catch {
            #expect(ConsentSigningError.keychainOperationFailed ~= error)
            #expect(error.cause != nil)
        }
    }

    @Test func deleteRemovesCorruptEntry() throws {
        try storage.setValue("not json", forKey: "label:a")
        try store.delete(forLabel: "a")
        #expect(storage.keys.isEmpty)
    }

}
#endif
