import Foundation

/// The recorded outcome of a consent.
public struct ConsentDecision: Decodable, Sendable, Equatable {

    /// The identifier of the consent the decision applies to.
    public let consentId: String

    /// The status of the decision.
    public let status: ConsentDecisionStatus

    enum CodingKeys: String, CodingKey {
        case consentId = "consent_id"
        case status
    }

}

// MARK: - ConsentDecisionStatus

/// The status of a ``ConsentDecision``.
///
/// Two values are equal when their ``rawValue`` is equal, so `.unknown("approved") == .approved`.
public enum ConsentDecisionStatus: Sendable, Hashable {

    /// The user approved the consent.
    case approved

    /// The user denied the consent.
    case denied

    /// A status not known to this version of the SDK. The associated value is the raw value returned by Auth0.
    case unknown(String)

}

extension ConsentDecisionStatus: RawRepresentable {

    /// Conformance to `Equatable`. Values are equal when their ``rawValue`` is equal.
    public static func == (lhs: ConsentDecisionStatus, rhs: ConsentDecisionStatus) -> Bool {
        return lhs.rawValue == rhs.rawValue
    }

    /// Conformance to `Hashable`, consistent with ``==(_:_:)``.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(rawValue)
    }

    /// The value used by the My Account API, e.g. `"approved"`.
    public var rawValue: String {
        switch self {
        case .approved: return "approved"
        case .denied: return "denied"
        case .unknown(let value): return value
        }
    }

    /// Creates a ``ConsentDecisionStatus`` from the value used by the My Account API.
    ///
    /// - Parameter rawValue: The raw value, e.g. `"approved"`. Unrecognized values map to ``unknown(_:)``.
    public init(rawValue: String) {
        switch rawValue {
        case "approved": self = .approved
        case "denied": self = .denied
        default: self = .unknown(rawValue)
        }
    }

}

extension ConsentDecisionStatus: Decodable {

    /// `Decodable` initializer.
    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

}
