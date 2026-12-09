import Foundation

/// A pending consent request that the user can approve or deny.
public struct Consent: Decodable, @unchecked Sendable, Identifiable {

    /// The unique identifier of the consent, e.g. `cns_a39aZZt4Vh7KRMbxZt8wVE`.
    public let id: String

    /// The details of the action the user is asked to consent to.
    public let requestedDetails: ConsentRequestedDetails

    /// The date the consent was created.
    public let createdAt: Date

    /// The date the consent expires.
    public let expiresAt: Date

    /// The exact `created_at` string as received from Auth0. The signing step signs this value verbatim, so it must
    /// not be re-formatted from ``createdAt``.
    let rawCreatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case requestedDetails = "requested_details"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }

    /// `Decodable` initializer.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)

        id = try values.decode(String.self, forKey: .id)
        requestedDetails = try values.decode(ConsentRequestedDetails.self, forKey: .requestedDetails)

        let created = try ConsentDateParser.decodeDate(from: values, forKey: .createdAt)
        createdAt = created.date
        rawCreatedAt = created.raw
        expiresAt = try ConsentDateParser.decodeDate(from: values, forKey: .expiresAt).date
    }

}

/// The details of the action a ``Consent`` asks the user to approve.
public struct ConsentRequestedDetails: Decodable, @unchecked Sendable {

    /// The message to display to the user.
    public let bindingMessage: String?

    /// The audience of the requested access.
    public let audience: String?

    /// The scopes of the requested access.
    public let scope: [String]?

    /// The Rich Authorization Request details.
    ///
    /// This is `nil` when the field is absent or when its value is not an array of objects, for example when the
    /// server returns a string reference ID.
    public let authorizationDetails: [[String: Any]]?

    enum CodingKeys: String, CodingKey {
        case bindingMessage = "binding_message"
        case audience
        case scope
        case authorizationDetails = "authorization_details"
    }

    /// `Decodable` initializer.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)

        bindingMessage = try values.decodeIfPresent(String.self, forKey: .bindingMessage)
        audience = try values.decodeIfPresent(String.self, forKey: .audience)
        scope = try values.decodeIfPresent([String].self, forKey: .scope)
        let details = try? values.decodeIfPresent([[String: AnyJSON]].self, forKey: .authorizationDetails)
        authorizationDetails = details?.map { $0.mapValues(\.value) }
    }

}

/// Decodes any JSON value into its natural Foundation type.
private struct AnyJSON: Decodable {

    let value: Any

    private struct Key: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        if let object = try? decoder.container(keyedBy: Key.self) {
            value = try object.allKeys.reduce(into: [String: Any]()) { result, key in
                result[key.stringValue] = try object.decode(AnyJSON.self, forKey: key).value
            }
            return
        }
        if var array = try? decoder.unkeyedContainer() {
            var items: [Any] = []
            while !array.isAtEnd {
                items.append(try array.decode(AnyJSON.self).value)
            }
            value = items
            return
        }
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            value = NSNull()
        } else if let bool = try? single.decode(Bool.self) {
            value = bool
        } else if let int = try? single.decode(Int.self) {
            value = int
        } else if let double = try? single.decode(Double.self) {
            value = double
        } else {
            value = try single.decode(String.self)
        }
    }

}
