import Foundation

// MARK: - TotpUri

/// The enrollment URI of an authenticator app, with the values the SDK reads from it, as offered by
/// ``NextAction/confirmTotp(totp:)``.
///
/// The SDK reads ``secret``, ``issuer`` and ``accountName`` from ``uri``, so the app doesn't have to parse it: show
/// ``uri`` as a QR code, or ``secret`` for manual entry, and label the setup screen with ``issuer`` and ``accountName``.
/// Each of them is `nil` when the URI doesn't carry it or it can't be read, and the other values are still read.
///
/// The URI and the secret hold the shared secret, and the account name is usually the user's email address. The SDK
/// keeps them only in the next action it returns, and ``description`` and ``debugDescription`` leave all four values
/// out, so a stray `print` or log line doesn't leak them. `dump(_:)` and the debugger's variable view still show the
/// stored values. Don't log them yourself.
public struct TotpUri: Sendable, Equatable {

    /// The `otpauth://` URI to show as a QR code, or to open with an authenticator app. It is a secret: don't log it.
    public let uri: String

    /// The shared secret from ``uri``, for manual entry, or `nil` when it has none. It is a secret: don't log it.
    public let secret: String?

    /// The name of the service the account is with, for display, or `nil` when ``uri`` has none.
    ///
    /// It is the `issuer` item of ``uri``, or else the part of its label before the first `:`.
    public let issuer: String?

    /// The name of the account, usually the user's email address, for display, or `nil` when ``uri`` has none.
    ///
    /// It is the part of the label of ``uri`` after the first `:`, or the whole label when it has no `:`. It is personal
    /// data: don't log it.
    public let accountName: String?

    /// Creates the enrollment URI of an authenticator app.
    ///
    /// The SDK creates it from the URI the server sends. An app needs this only to build a ``NextAction`` of its own,
    /// for example in a test.
    ///
    /// - Parameters:
    ///   - uri:         The `otpauth://` URI.
    ///   - secret:      The shared secret from `uri`, or `nil` when it has none.
    ///   - issuer:      The name of the service, or `nil` when `uri` has none.
    ///   - accountName: The name of the account, or `nil` when `uri` has none.
    public init(uri: String, secret: String?, issuer: String?, accountName: String?) {
        self.uri = uri
        self.secret = secret
        self.issuer = issuer
        self.accountName = accountName
    }

}

// MARK: - Printing

extension TotpUri: CustomStringConvertible, CustomDebugStringConvertible {

    /// A description of this URI that leaves out all its values, so it is safe to print.
    public var description: String {
        redacted(as: "TotpUri")
    }

    /// The ``description`` with the module in front of the type name, as Swift prints a struct for debugging. It
    /// leaves out all the values.
    public var debugDescription: String {
        redacted(as: String(reflecting: TotpUri.self))
    }

    private func redacted(as typeName: String) -> String {
        "\(typeName)(uri: <REDACTED>, secret: \(hidden(secret)), issuer: \(hidden(issuer)), accountName: \(hidden(accountName)))"
    }

    /// A value that isn't shown: `nil` when there is none, so the text still says whether the value is there.
    private func hidden(_ value: String?) -> String {
        value == nil ? "nil" : "<REDACTED>"
    }

}

// MARK: - Reading the URI

extension TotpUri {

    /// Reads the shared secret, the issuer and the account name of an `otpauth` URI.
    ///
    /// The secret and the issuer come from the first query item with that name. The issuer is also the part of the label
    /// before the first `:` when there is no usable `issuer` item, and the account name is the part of the label after
    /// the first `:`, or the whole label when it has no `:`. The label is split before its parts are decoded, so a colon
    /// that is part of a name, which the server sends as `%3A`, doesn't split it.
    ///
    /// Each value is read on its own, and is `nil` when it isn't there, is empty or isn't valid percent-encoding. The URI
    /// is split by hand instead of with `URLComponents`, because what `URLComponents` accepts depends on the OS version:
    /// a label with a raw space or a non-ASCII letter can make older versions reject the whole URI, which would leave out
    /// the values that are shown for the setup.
    init(parsing uri: String) {
        // Everything from the first "#" is the fragment, so a "?" after it doesn't start a query.
        let withoutFragment = uri.prefix { $0 != "#" }
        let queryStart = withoutFragment.firstIndex(of: "?")
        let location = queryStart.map { withoutFragment[..<$0] } ?? withoutFragment
        let query = queryStart.map { withoutFragment[withoutFragment.index(after: $0)...] } ?? ""

        var labelIssuer: String?
        var accountName: String?
        if let label = Self.label(in: location) {
            if let colon = label.firstIndex(of: ":") {
                labelIssuer = Self.decodedLabelText(label[..<colon])
                accountName = Self.decodedLabelText(label[label.index(after: colon)...])
            } else {
                accountName = Self.decodedLabelText(label)
            }
        }
        let secret = Self.queryValue(named: "secret", in: query).flatMap { $0.isEmpty ? nil : $0 }
        let issuerItem = Self.queryValue(named: "issuer", in: query, plusIsSpace: true)
        self.init(uri: uri, secret: secret, issuer: Self.trimmedOrNil(issuerItem) ?? labelIssuer, accountName: accountName)
    }

    /// The label of an `otpauth` URI as it is written, still percent-encoded: the path after the host. `nil` when
    /// `location` has no path.
    private static func label(in location: Substring) -> Substring? {
        guard let host = location.range(of: "://") else { return nil }
        let afterHost = location[host.upperBound...]
        guard let slash = afterHost.firstIndex(of: "/") else { return nil }
        return afterHost[afterHost.index(after: slash)...]
    }

    /// The decoded value of the first query item called `name`, or `nil` when the URI has none, or it has no value or
    /// one that isn't valid percent-encoding. A "+" is a space in a value when `plusIsSpace` is `true`.
    ///
    /// A name is decoded like a value, and text that isn't valid percent-encoding is nothing: an item with such a name is
    /// not called `name`.
    private static func queryValue(named name: String, in query: Substring, plusIsSpace: Bool = false) -> String? {
        for item in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard String(parts[0]).removingPercentEncoding == name else { continue }
            // The first item with this name decides: without a usable value there is none.
            guard parts.count == 2 else { return nil }
            let value = plusIsSpace ? parts[1].replacingOccurrences(of: "+", with: " ") : String(parts[1])
            return value.removingPercentEncoding
        }
        return nil
    }

    /// Text of a label part with its percent-encoding removed and the whitespace around it trimmed, or `nil` when nothing
    /// is left or it isn't valid percent-encoding. A "+" is a plus in a label.
    private static func decodedLabelText(_ text: Substring) -> String? {
        trimmedOrNil(String(text).removingPercentEncoding)
    }

    /// `text` without the whitespace around it, or `nil` when nothing is left.
    private static func trimmedOrNil(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

}
