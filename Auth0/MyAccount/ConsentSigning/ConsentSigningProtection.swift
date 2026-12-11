#if WEB_AUTH_PLATFORM
import Foundation
import Security

/// How a ``ConsentSigningKey`` is protected on this device.
///
/// The protection is fixed when the key is generated. Every signature requires the user to authenticate.
///
/// This API is currently in Early Access and might change before General Availability.
///
/// ## See Also
/// - ``ConsentSigningKey``
public struct ConsentSigningProtection: Sendable, Equatable {

    let rawValue: String

    /// Flags used when creating the Secure Enclave access control for the key.
    let accessControlFlags: SecAccessControlCreateFlags

    /// The key requires the user's current biometric enrollment (Face ID or Touch ID). Enrolling or removing a
    /// biometric invalidates the key.
    public static let biometric = ConsentSigningProtection(rawValue: "biometric",
                                                           accessControlFlags: [.privateKeyUsage, .biometryCurrentSet])

    /// The key requires the device passcode.
    public static let deviceCredential = ConsentSigningProtection(rawValue: "deviceCredential",
                                                                  accessControlFlags: [.privateKeyUsage, .devicePasscode])

    private init(rawValue: String, accessControlFlags: SecAccessControlCreateFlags) {
        self.rawValue = rawValue
        self.accessControlFlags = accessControlFlags
    }

    init?(rawValue: String) {
        switch rawValue {
        case Self.biometric.rawValue: self = .biometric
        case Self.deviceCredential.rawValue: self = .deviceCredential
        default: return nil
        }
    }

    /// Conformance to `Equatable`.
    public static func == (lhs: ConsentSigningProtection, rhs: ConsentSigningProtection) -> Bool {
        return lhs.rawValue == rhs.rawValue
    }

}
#endif
