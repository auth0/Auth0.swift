import Foundation

extension URL {

    static func httpsURL(from domain: String) -> URL {
        let prefix = !domain.hasPrefix("https") ? "https://" : ""
        let suffix = !domain.hasSuffix("/") ? "/" : ""
        let urlString = "\(prefix)\(domain)\(suffix)"
        return URL(string: urlString)!
    }

    /// The base URL of an Embedded Auth client for `domain`.
    ///
    /// It is what ``httpsURL(from:)`` gives, except that a domain starting with `http://` is taken as it is when its
    /// host is on this machine or on the local network, so a client can talk to a mock server while developing:
    /// `localhost`, `*.local`, loopback, link-local and private IPv4 addresses. Plain `http://` for any other host is not
    /// trusted, and is treated as it always was.
    static func embeddedAuthURL(from domain: String) -> URL {
        guard domain.lowercased().hasPrefix("http://"),
              let url = URL(string: domain.hasSuffix("/") ? domain : domain + "/"),
              let host = url.host, isLocalNetworkHost(host) else {
            return httpsURL(from: domain)
        }
        return url
    }

    private static func isLocalNetworkHost(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (169, 254), (192, 168), (172, 16...31):
            return true
        default:
            return false
        }
    }

    // Once the required minimum platform versions have been adopted,
    // replace usages with `appending(path:)` and then remove this helper.
    func appending(_ path: String) -> Self {
        if #available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *) {
            return self.appending(path: path)
        }

        return self.appendingPathComponent(path)
    }

}
