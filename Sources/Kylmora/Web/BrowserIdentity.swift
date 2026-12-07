import AppKit
import Foundation

/// How Kit names itself to websites.
///
/// A WKWebView in an app sends WebKit's bare user agent, which ends at
/// `(KHTML, like Gecko)`: no `Version/…` and no `Safari/…`. Sites that sniff
/// for Safari read that as an unknown or outdated browser and show "your
/// browser is not supported". Kit is Safari's engine, so it says so, with the
/// version of the Safari installed on this Mac, the same engine Kit runs.
enum BrowserIdentity {
    /// The Safari version Kit claims, e.g. "27.2". The installed Safari's own,
    /// which always matches the system WebKit; if it cannot be read, the macOS
    /// version, which Safari's version has tracked since Safari 26.
    static let safariVersion: String = {
        let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
            .flatMap(Bundle.init(url:))
        if let version = safari?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let normalized = normalized(version) {
            return normalized
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion)"
    }()

    /// What WebKit appends to its own user agent (`applicationNameForUserAgent`),
    /// which makes the whole string read exactly like Safari's.
    static var applicationName: String { "Version/\(safariVersion) Safari/605.1.15" }

    /// Safari's full desktop user agent. The OS part is frozen at 10_15_7 by
    /// Safari itself, so it is copied, not computed.
    static var safariUserAgent: String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) \(applicationName)"
    }

    /// A current Chrome's user agent. Chrome ships every four weeks, so the
    /// major version is counted from a known release instead of written
    /// down and left to age into "please update your browser".
    static func chromeUserAgent(on date: Date = Date()) -> String {
        let version = currentRelease(base: 131, released: "2024-11-12", on: date)
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(version).0.0.0 Safari/537.36"
    }

    /// A current Firefox's user agent, counted the same way.
    static func firefoxUserAgent(on date: Date = Date()) -> String {
        let version = currentRelease(base: 132, released: "2024-10-29", on: date)
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:\(version).0) Gecko/20100101 Firefox/\(version).0"
    }

    /// "27.2.1" → "27.2"; Safari's user agent carries major.minor only.
    static func normalized(_ version: String) -> String? {
        let parts = version.split(separator: ".").prefix(2)
        guard let first = parts.first, Int(first) != nil else { return nil }
        return parts.count == 2 && Int(parts.last!) != nil ? parts.joined(separator: ".") : "\(first).0"
    }

    static func currentRelease(base: Int, released: String, on date: Date) -> Int {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let start = formatter.date(from: released) else { return base }
        let days = max(0, Int(date.timeIntervalSince(start) / 86_400))
        return base + days / 28
    }
}
