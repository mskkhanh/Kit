import Foundation
import Testing
@testable import Kylmora

@Suite("Browser identity")
struct BrowserIdentityTests {
    @Test("Kit's user agent reads as Safari, with Version/ and Safari/ tokens")
    func safariTokens() {
        let ua = BrowserIdentity.safariUserAgent
        #expect(ua.hasPrefix("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/"))
        #expect(ua.hasSuffix(" Safari/605.1.15"))
        #expect(BrowserIdentity.applicationName == "Version/\(BrowserIdentity.safariVersion) Safari/605.1.15")
        let major = Int(BrowserIdentity.safariVersion.split(separator: ".").first ?? "") ?? 0
        #expect(major >= 18)
    }

    @Test("Versions are trimmed to major.minor like Safari's own")
    func normalizing() {
        #expect(BrowserIdentity.normalized("27.2.1") == "27.2")
        #expect(BrowserIdentity.normalized("27.2") == "27.2")
        #expect(BrowserIdentity.normalized("27") == "27.0")
        #expect(BrowserIdentity.normalized("beta") == nil)
    }

    @Test("Chrome and Firefox versions advance with the calendar")
    func otherBrowsersStayCurrent() {
        let formatter = ISO8601DateFormatter()
        let then = formatter.date(from: "2024-11-12T12:00:00Z")!
        let later = formatter.date(from: "2026-12-07T12:00:00Z")!
        #expect(BrowserIdentity.chromeUserAgent(on: then).contains("Chrome/131.0.0.0"))
        #expect(BrowserIdentity.currentRelease(base: 131, released: "2024-11-12", on: later) >= 157)
        #expect(BrowserIdentity.firefoxUserAgent(on: later).contains("rv:"))
        #expect(!BrowserIdentity.firefoxUserAgent(on: later).contains("Firefox/131"))
    }
}
