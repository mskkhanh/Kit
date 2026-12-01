import Foundation

/// The running app's identity, read from the bundle.
enum AppInfo {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Kit"
    static let website = URL(string: "https://github.com/mskkhanh/Kit")!

    /// `CFBundleShortVersionString`, the version people see.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// `CFBundleVersion`, the build number.
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}

/// A dotted version, compared numerically: 0.10.0 is newer than 0.9.1, and
/// 1.0 equals 1.0.0. Anything after a hyphen or plus (a prerelease tag or
/// build metadata) is ignored, so 1.0.0-beta compares as 1.0.0.
struct AppVersion: Comparable, Equatable, CustomStringConvertible {
    let parts: [Int]
    let text: String

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let numeric = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? ""
        parts = numeric.split(separator: ".").map { Int($0) ?? 0 }
        self.text = trimmed
    }

    var description: String { text }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        for index in 0..<count {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

/// Checks the Kit release feed for a newer version.
enum UpdateCheck {
    static let feedURL = AppInfo.website.appending(path: "releases/latest/download/latest.json")

    struct Release: Decodable, Equatable {
        let version: String
        let url: URL?
        let notes: String?
        let downloadUrl: URL?

        init(version: String, url: URL? = nil, notes: String? = nil, downloadUrl: URL? = nil) {
            self.version = version
            self.url = url
            self.notes = notes
            self.downloadUrl = downloadUrl
        }

        /// The address to download, or nil when the feed only gave a page.
        ///
        /// A release page is not a package. Falling back to it meant the
        /// updater downloaded a few kilobytes of HTML, found it was not a
        /// disk image, and opened it -- which is how "update" ended in a
        /// browser window on GitHub. When there is nothing to download the
        /// answer is nil, and the caller opens the page deliberately instead
        /// of by accident.
        var updatePackageURL: URL? {
            if let downloadUrl, Self.isPackage(downloadUrl) { return downloadUrl }
            if let url, Self.isPackage(url) { return url }
            return nil
        }

        /// Whether an address names something that can be installed.
        static func isPackage(_ url: URL) -> Bool {
            ["dmg", "pkg", "zip"].contains(url.pathExtension.lowercased())
        }
    }

    enum Outcome: Equatable {
        /// This is the newest version the site knows about.
        case upToDate(current: String)
        /// The site has a newer one.
        ///
        /// The whole release, not a copy of some of it. This used to be three
        /// separate values and the one left out was `downloadUrl`, so by the
        /// time anything acted on the answer it no longer knew where the
        /// package was.
        case available(Release)
        /// No answer, or one that could not be read. The text says why.
        case unreachable(String)

        var release: Release? {
            if case .available(let release) = self { return release }
            return nil
        }

        /// The version the site is offering, for a status line.
        var offeredVersion: String? { release?.version }
    }

    static func decode(_ data: Data) throws -> Release {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.version.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "empty version"))
        }
        return release
    }

    /// Pure: compares what the site said with what is running.
    static func outcome(current: String, release: Release) -> Outcome {
        if AppVersion(release.version) > AppVersion(current) {
            return .available(release)
        }
        return .upToDate(current: current)
    }

    static func run(current: String = AppInfo.version, feed: URL = feedURL) async -> Outcome {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(from: feed)
            guard let http = response as? HTTPURLResponse else {
                return .unreachable("The Kit release feed did not answer.")
            }
            if http.statusCode == 404, feed == feedURL {
                return .unreachable("No Kit release feed is available yet.")
            }
            guard http.statusCode == 200 else {
                return .unreachable("The Kit release feed returned HTTP \(http.statusCode).")
            }
            let release: Release
            do {
                release = try decode(data)
            } catch {
                return .unreachable("The Kit release feed returned invalid data.")
            }
            return outcome(current: current, release: release)
        } catch {
            return .unreachable("Could not reach the Kit release feed. Check your connection and try again.")
        }
    }
}
