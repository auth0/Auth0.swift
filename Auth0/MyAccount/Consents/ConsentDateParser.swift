import Foundation

enum ConsentDateParser {

    /// Parses an ISO 8601 date string, with or without fractional seconds.
    static func date(from string: String) -> Date? {
        let withFractionalSeconds = ISO8601DateFormatter()
        withFractionalSeconds.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if let date = withFractionalSeconds.date(from: string) {
            return date
        }

        let withoutFractionalSeconds = ISO8601DateFormatter()
        withoutFractionalSeconds.formatOptions = [.withInternetDateTime]
        return withoutFractionalSeconds.date(from: string)
    }

    /// Decodes the string at `key` and parses it as a date, throwing a `DecodingError` if the format is not
    /// recognized.
    static func decodeDate<K: CodingKey>(from container: KeyedDecodingContainer<K>,
                                         forKey key: K) throws -> (date: Date, raw: String) {
        let string = try container.decode(String.self, forKey: key)

        guard let date = date(from: string) else {
            throw DecodingError.dataCorruptedError(forKey: key,
                                                   in: container,
                                                   debugDescription: "Format of \(key.stringValue) is not recognized.")
        }

        return (date, string)
    }

}
