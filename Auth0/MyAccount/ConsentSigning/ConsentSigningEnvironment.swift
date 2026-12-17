#if WEB_AUTH_PLATFORM
import Foundation

// Everything the signing key touches outside the process, bundled so tests can replace it.
struct ConsentSigningEnvironment: Sendable {

    var keyProvider: any ConsentKeyProvider
    var keyStore: any ConsentKeyStoring
    var metadataStore: ConsentKeyMetadataStore
    var now: @Sendable () -> Date

    static let live = ConsentSigningEnvironment(keyProvider: SecureEnclaveConsentKeyProvider(),
                                                keyStore: ConsentKeyStore(),
                                                metadataStore: ConsentKeyMetadataStore(),
                                                now: { Date() })

}
#endif
