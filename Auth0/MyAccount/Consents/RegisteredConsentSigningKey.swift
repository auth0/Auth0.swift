import Foundation

/// A consent signing key registered with Auth0.
public struct RegisteredConsentSigningKey: Decodable, Sendable, Equatable, Identifiable {

    /// The identifier of the key, e.g. `csk_72jbvv7LfRKYp59gtRLtkn`.
    public let kid: String

    /// The identifier of the device the key belongs to.
    public let deviceIdentifier: String?

    /// The date the key was registered.
    public let createdAt: Date

    /// The date the key expires.
    public let expiresAt: Date

    /// The identifier of the key. Same as ``kid``.
    public var id: String { kid }

    enum CodingKeys: String, CodingKey {
        case kid
        case deviceIdentifier = "device_identifier"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }

    /// `Decodable` initializer.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)

        kid = try values.decode(String.self, forKey: .kid)
        deviceIdentifier = try values.decodeIfPresent(String.self, forKey: .deviceIdentifier)
        createdAt = try ConsentDateParser.decodeDate(from: values, forKey: .createdAt).date
        expiresAt = try ConsentDateParser.decodeDate(from: values, forKey: .expiresAt).date
    }

}
