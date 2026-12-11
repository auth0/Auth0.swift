#if WEB_AUTH_PLATFORM
import Testing
import Foundation
import Security
@testable import Auth0

struct ConsentSigningProtectionTests {

    @Test func biometricUsesPrivateKeyUsageAndCurrentBiometricSet() {
        #expect(ConsentSigningProtection.biometric.accessControlFlags == [.privateKeyUsage, .biometryCurrentSet])
    }

    @Test func deviceCredentialUsesPrivateKeyUsageAndDevicePasscode() {
        #expect(ConsentSigningProtection.deviceCredential.accessControlFlags == [.privateKeyUsage, .devicePasscode])
    }

    @Test(arguments: [ConsentSigningProtection.biometric, .deviceCredential])
    func rawValueRoundTrips(protection: ConsentSigningProtection) {
        #expect(ConsentSigningProtection(rawValue: protection.rawValue) == protection)
    }

    @Test func rawValuesAreStable() {
        #expect(ConsentSigningProtection.biometric.rawValue == "biometric")
        #expect(ConsentSigningProtection.deviceCredential.rawValue == "deviceCredential")
    }

    @Test func unknownRawValueIsRejected() {
        #expect(ConsentSigningProtection(rawValue: "other") == nil)
    }

    @Test func isEquatable() {
        #expect(ConsentSigningProtection.biometric == .biometric)
        #expect(ConsentSigningProtection.biometric != .deviceCredential)
    }

}
#endif
