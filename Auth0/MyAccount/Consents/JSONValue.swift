import Foundation

/// A type-safe representation of an arbitrary JSON value.
///
/// Used for values whose shape is defined by the server or the application, such as the entries of a consent's
/// `authorization_details`.
public enum JSONValue: Codable, Sendable, Equatable {

    /// A JSON string.
    case string(String)

    /// A JSON number.
    case number(Double)

    /// A JSON boolean.
    case bool(Bool)

    /// A JSON object.
    case object([String: JSONValue])

    /// A JSON array.
    case array([JSONValue])

    /// A JSON `null`.
    case null

    /// `Decodable` initializer.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Value is not valid JSON.")
        }
    }

    /// `Encodable` method.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

}
