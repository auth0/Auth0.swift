import Foundation

/// A pending consent request that the user can approve or deny.
public struct Consent: JSONObjectPayload, @unchecked Sendable, Identifiable {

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

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String,
              let requestedDetailsJSON = json["requested_details"] as? [String: Any],
              let requestedDetails = ConsentRequestedDetails(json: requestedDetailsJSON),
              let rawCreatedAt = json["created_at"] as? String,
              let createdAt = ConsentDateParser.date(from: rawCreatedAt),
              let expiresAtString = json["expires_at"] as? String,
              let expiresAt = ConsentDateParser.date(from: expiresAtString) else { return nil }

        self.id = id
        self.requestedDetails = requestedDetails
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.rawCreatedAt = rawCreatedAt
    }

}

/// The details of the action a ``Consent`` asks the user to approve.
public struct ConsentRequestedDetails: JSONObjectPayload, @unchecked Sendable {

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

    init?(json: [String: Any]) {
        bindingMessage = json["binding_message"] as? String
        audience = json["audience"] as? String
        scope = json["scope"] as? [String]
        authorizationDetails = json["authorization_details"] as? [[String: Any]]
    }

}
