import Foundation

extension URL {

    static func httpsURL(from domain: String) -> URL {
        let prefix = !domain.hasPrefix("https") ? "https://" : ""
        let suffix = !domain.hasSuffix("/") ? "/" : ""
        let urlString = "\(prefix)\(domain)\(suffix)"
        return URL(string: urlString)!
    }

    // Once the required minimum platform versions have been adopted,
    // replace usages with `appending(path:)` and then remove this helper.
    func appending(_ path: String) -> Self {
        if #available(macOS 13.0, iOS 16.0, tvOS 16.0, watchOS 9.0, *) {
            return self.appending(path: path)
        }

        return self.appendingPathComponent(path)
    }

    // Appends `pathSegment` as a single path segment, percent-encoding any "/" in it (as "%2F").
    func appending(pathSegment: String) -> URL {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        guard let encoded = pathSegment.addingPercentEncoding(withAllowedCharacters: allowed),
              var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
            // Neither step fails for a valid URL in practice. Falling back to `appending(_:)` keeps the segment in
            // the path, whereas returning `self` would silently target the parent (collection) endpoint.
            return self.appending(pathSegment)
        }
        let base = components.percentEncodedPath
        components.percentEncodedPath = (base.hasSuffix("/") ? base : base + "/") + encoded
        return components.url ?? self.appending(pathSegment)
    }

}
