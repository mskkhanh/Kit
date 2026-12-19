import Foundation

/// Formats URLs for the address bar and its suggestions.
enum AddressFormatter {
    /// Removes the common prefixes that can be omitted when typing an address.
    static func matchingAddress(_ address: String) -> String {
        var key = address
        if let separator = key.range(of: "://") {
            key = String(key[separator.upperBound...])
        }
        if key.hasPrefix("www.") {
            key.removeFirst(4)
        }
        return key
    }

    /// Identity of an address in the suggestions list.
    static func suggestionKey(_ url: URL) -> String {
        let text = url.absoluteString.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = matchingAddress(text)
        return key.hasSuffix("/") ? String(key.dropLast()) : key
    }

    /// The form of a visited web address that continues the text already typed.
    static func completion(for url: URL, matching prefix: String) -> String? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https" || components.scheme == "http",
              components.host != nil, components.user == nil, components.password == nil else { return nil }
        if components.path == "/", components.query == nil, components.fragment == nil {
            components.path = ""
        }
        guard let full = components.string else { return nil }
        components.scheme = nil
        guard let schemeless = components.string?.dropFirst(2) else { return nil }
        let forms = [matchingAddress(full), String(schemeless), full]
        return forms.first { address in
            guard let match = address.range(of: prefix, options: [.anchored, .caseInsensitive]) else { return false }
            return match.upperBound < address.endIndex
        }
    }

    static func display(_ url: URL) -> String {
        display(url, full: true, unicodeDomains: false)
    }

    /// The address as the chrome shows it.
    ///
    /// - Parameters:
    ///   - full: the whole address, or the host alone.
    ///   - unicodeDomains: an internationalised host as its letters rather
    ///     than `xn--` and a code. Off by default: `paypal.com` written with
    ///     a Cyrillic letter looks identical to the real thing, and the code
    ///     is what gives it away.
    ///   - includeHTTPS: keep the HTTPS scheme in the full address.
    static func display(_ url: URL, full: Bool, unicodeDomains: Bool, includeHTTPS: Bool = false) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https" || components.scheme == "http" else {
            return url.absoluteString
        }
        // `URLComponents.host` already gives the letters; the encoded form
        // is what the URL carries, and the one shown unless asked otherwise.
        let encodedHost = url.host() ?? components.percentEncodedHost ?? ""
        let shownHost = unicodeDomains ? (Punycode.decodeHost(encodedHost) ?? encodedHost) : encodedHost
        if !full { return shownHost }
        if !includeHTTPS && components.scheme == "https" { components.scheme = nil }
        guard var string = components.string else { return url.absoluteString }
        if shownHost != encodedHost, let range = components.rangeOfHost {
            string.replaceSubrange(range, with: shownHost)
        }
        if string.hasPrefix("//") { string.removeFirst(2) }
        return string
    }
}
