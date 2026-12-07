import WebKit
import Foundation
import Testing
@testable import Kylmora

@Suite("Converting filter lists to WebKit rules")
struct AdblockRuleConverterTests {
    private func convert(_ lines: String...) -> AdblockRuleConverter.Output {
        AdblockRuleConverter().convert(lines.joined(separator: "\n"))
    }

    @Test("Comments and headers are not rules")
    func commentsAreSkippedSilently() {
        let output = convert("[Adblock Plus 2.0]", "! Title: Test", "", "   ")
        #expect(output.rules.isEmpty)
        #expect(output.skipped == 0)
    }

    @Test("A host anchor matches the host and its subdomains, on every request type")
    func hostAnchor() {
        let output = convert("||ads.example.com^")
        #expect(output.rules.count == 1)
        let rule = output.rules[0]
        #expect(rule.actionType == "block")
        #expect(rule.urlFilter == "^[^:]+:(//)?([^/]+\\.)?ads\\.example\\.com[^-_.%a-zA-Z0-9]")
        #expect(rule.resourceTypes == nil)
        #expect(rule.loadTypes == nil)
    }

    @Test("Options become resource types, load types and domains")
    func options() {
        let output = convert("/banner.$script,image,third-party,domain=a.com|~b.com")
        let rule = output.rules[0]
        #expect(rule.urlFilter == "/banner\\.")
        #expect(rule.resourceTypes == ["script", "image"])
        #expect(rule.loadTypes == ["third-party"])
        // WebKit cannot hold both in one trigger; the includes win.
        #expect(rule.ifDomain == ["*a.com"])
        #expect(rule.unlessDomain == nil)
    }

    @Test("Wildcards, separators and edge anchors translate")
    func patternSyntax() {
        #expect(AdblockRuleConverter.regex(for: "|http://x.com/*/ad^") == "^http://x\\.com/.*/ad[^-_.%a-zA-Z0-9]")
        #expect(AdblockRuleConverter.regex(for: "tracker.js|") == "tracker\\.js$")
        #expect(AdblockRuleConverter.regex(for: "") == ".*")
    }

    @Test("Exceptions come last and ignore what precedes them")
    func exceptionsFollowBlocks() {
        let output = convert("@@||good.example.com^", "||example.com^")
        #expect(output.rules.map(\.actionType) == ["block", "ignore-previous-rules"])
    }

    @Test("A whole-page exception is keyed on the top-level page")
    func documentException() {
        let output = convert("@@||trusted.example^$document")
        let rule = output.rules[0]
        #expect(rule.actionType == "ignore-previous-rules")
        #expect(rule.urlFilter == ".*")
        #expect(rule.ifTopURL?.count == 1)
        // A page-wide option on a blocking rule has no WebKit meaning.
        #expect(convert("||example.com^$document").skipped == 1)
    }

    @Test("Element hiding becomes a display-none rule, generic or per domain")
    func elementHiding() {
        let output = convert("##.advert", "news.example,~sub.news.example##div#sponsored")
        #expect(output.rules.count == 2)
        #expect(output.rules[0].actionType == "css-display-none")
        #expect(output.rules[0].selector == ".advert")
        #expect(output.rules[0].urlFilter == ".*")
        #expect(output.rules[1].ifDomain == ["*news.example"])
    }

    @Test("What WebKit cannot express is skipped and counted, never guessed")
    func unsupportedIsSkipped() {
        let output = convert(
            "/^https?://.*ads/",            // regular expression
            "example.com#@#.advert",        // hiding exception
            "example.com##.a:has(.b)",      // extended CSS
            "example.com##+js(nowoif)",     // scriptlet
            "||x.com^$redirect=noopjs",     // redirect
            "||y.com^$csp=script-src",      // csp
            "||z.com^$badfilter",           // badfilter
            "||\u{00e9}xample.com^"          // non-ASCII
        )
        #expect(output.rules.isEmpty)
        #expect(output.skipped == 8)
    }

    @Test("Negated resource types become the complement")
    func negatedTypes() {
        let output = convert("||cdn.example^$~image,~font")
        let types = Set(output.rules[0].resourceTypes ?? [])
        #expect(!types.contains("image"))
        #expect(!types.contains("font"))
        #expect(types.contains("script"))
    }

    @Test("The output is JSON WebKit's format expects")
    func encodes() throws {
        let output = convert("||ads.example^$script", "##.advert")
        let json = try output.encoded()
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]
        #expect(parsed?.count == 2)
        let trigger = parsed?[0]["trigger"] as? [String: Any]
        #expect(trigger?["resource-type"] as? [String] == ["script"])
        let action = parsed?[1]["action"] as? [String: Any]
        #expect(action?["type"] as? String == "css-display-none")
    }

    @Test("Over the limit, cosmetic rules go before blocking ones")
    func truncation() {
        var lines: [String] = []
        for i in 0..<100_000 { lines.append("||site\(i).example^") }
        for i in 0..<60_000 { lines.append("##.ad\(i)") }
        let output = AdblockRuleConverter().convert(lines.joined(separator: "\n"))
        #expect(output.rules.count == AdblockRuleConverter.maximumRules)
        #expect(output.truncated == 10_000)
        #expect(output.rules.filter { $0.actionType == "block" }.count == 100_000)
    }
}

@Suite("Content blocking preferences")
struct ContentBlockingPreferencesTests {
    @Test("Every list in the catalogue has a unique id and a usable address")
    func catalogueIsWellFormed() {
        let ids = FilterList.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for list in FilterList.all {
            #expect(list.url.scheme == "https", Comment(rawValue: list.name))
        }
    }

    @Test("The defaults block ads, trackers and cookie banners and no regional list")
    func defaults() {
        let active = ContentBlockingPreferences().activeLists()
        #expect(!active.isEmpty)
        #expect(active.allSatisfy { $0.category != .regional })
        #expect(active.contains { $0.id == "easylist" })
        #expect(active.contains { $0.id == "easyprivacy" })
        #expect(active.contains { $0.id == "easylist-cookies" })
    }

    @Test("A switch takes its whole category with it, regional riding on ads")
    func switchesGovernCategories() {
        var preferences = ContentBlockingPreferences()
        preferences.listOverrides["ru-adlist"] = true
        #expect(preferences.activeLists().contains { $0.id == "ru-adlist" })
        preferences.blocksAds = false
        let active = preferences.activeLists()
        #expect(!active.contains { $0.category == .ads })
        #expect(!active.contains { $0.id == "ru-adlist" })
        #expect(active.contains { $0.category == .trackers })
    }

    @Test("A list can be turned off inside an enabled category")
    func overridesWithinCategory() {
        var preferences = ContentBlockingPreferences()
        preferences.listOverrides["ublock-ads"] = false
        let active = preferences.activeLists()
        #expect(active.contains { $0.id == "easylist" })
        #expect(!active.contains { $0.id == "ublock-ads" })
    }

    @Test("Preferences round-trip through the settings store")
    @MainActor func persists() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        #expect(settings.contentBlocking == ContentBlockingPreferences())
        var changed = settings.contentBlocking
        changed.blocksTrackers = false
        changed.listOverrides = ["easylist-thailand": true, "ublock-unbreak": false]
        settings.contentBlocking = changed
        #expect(Settings(defaults: defaults).contentBlocking == changed)
    }
}

@Suite("WebKit accepts what the converter produces")
struct WebKitCompilationTests {
    /// The one thing the unit tests above cannot say: that WebKit's regular
    /// expression dialect takes every construct the converter emits. A list
    /// that fails here would fail silently in the app, with nothing blocked.
    @Test("A representative list compiles")
    @MainActor func representativeListCompiles() async throws {
        let output = AdblockRuleConverter().convert("""
            [Adblock Plus 2.0]
            ||ads.example.com^
            ||cdn.example^$script,image,third-party,domain=a.com|b.com
            |http://x.com/*/ad^
            tracker.js|
            /banner.$~image,~font
            ##.advert
            news.example,~sub.news.example##div#sponsored
            @@||good.example.com^$script
            @@||trusted.example^$document
            """)
        #expect(output.skipped == 0)
        let json = try output.encoded()

        let directory = FileManager.default.temporaryDirectory
            .appending(path: "kylmora-rules-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try #require(WKContentRuleListStore(url: directory))

        let compiled: WKContentRuleList? = try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(forIdentifier: "test", encodedContentRuleList: json) { list, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: list) }
            }
        }
        #expect(compiled != nil)
    }
}

@Suite("Built-in site ad filtering")
@MainActor
struct SponsoredFeedAdFilteringTests {
    private func withContentRules(_ check: (WKWebView) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try #require(WKContentRuleListStore(url: directory))
        let data = try JSONSerialization.data(withJSONObject: ContentBlocker.siteAdRules.map(\.json))
        let list = try await store.compileContentRuleList(forIdentifier: "feed-fixture", encodedContentRuleList: String(decoding: data, as: UTF8.self))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(try #require(list))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        try await check(webView)
    }

    private func load(_ html: String, on host: String, in webView: WKWebView) async throws {
        let url = try #require(URL(string: "https://\(host)/home"))
        webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: html)
        let ready = "location.hostname === '\(host)' && document.readyState === 'complete'"
        for _ in 0..<100 {
            if (try? await webView.evaluateJavaScript(ready) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await webView.evaluateJavaScript(ready) as? Bool == true)
    }

    @Test("Movy's floating verification ad collapses without hiding forms or the video")
    func hidesMovyVerificationAd() async throws {
        let message = "<h2>Enter the code from the email</h2><p>Your verification code: ••••</p><p>Confirm you are not a robot</p>"
        let html = """
            <!doctype html>
            <div id="ad"><iframe id="ad-frame" sandbox="allow-scripts allow-popups allow-modals" srcdoc="\(message)"></iframe></div>
            <div id="form"><iframe sandbox="allow-popups" srcdoc="\(message)<form><input></form>"></iframe></div>
            <iframe id="other" sandbox="allow-popups" srcdoc="<p>Video help</p>"></iframe>
            <video id="player" controls></video>
            """
        try await withContentRules { webView in
            for (host, blocked) in [("www.movy.sx", true), ("movy.sx", true), ("movy.sx.example", false)] {
                try await load(html, on: host, in: webView)
                let cells = try await webView.evaluateJavaScript("""
                    ['ad', 'ad-frame', 'form', 'other', 'player']
                      .map(id => getComputedStyle(document.getElementById(id)).display !== 'none')
                    """) as? [Bool]
                #expect(cells == [!blocked, !blocked, true, true, true])
            }
        }
    }

    @Test("16k.club collapses the ad slots without hiding the navigation, article, or comments")
    func collapsesSixteenKAdSlots() async throws {
        let html = """
            <!doctype html>
            <article id="post"><figure>Article image</figure></article>
            <nav id="navigation">Prev · Rand · Next</nav>
            <div id="custad">Affiliate banner</div>
            <div id="banner" style="overflow: scroll"><ins id="1038233" data-width="468" data-height="72"></ins></div>
            <div id="billboard" style="overflow: scroll"><ins id="1038337" data-width="908" data-height="270"></ins></div>
            <iframe id="unrelated" srcdoc="Article notes"></iframe>
            <div id="Comments"><form><textarea></textarea></form></div>
            """
        try await withContentRules { webView in
            for (host, blocked) in [("16k.club", true), ("www.16k.club", true), ("16k.club.example", false)] {
                try await load(html, on: host, in: webView)
                let visible = try await webView.evaluateJavaScript("""
                    ['custad', 'banner', 'billboard', 'post', 'navigation', 'unrelated', 'Comments']
                        .map(id => document.getElementById(id).getClientRects().length > 0)
                    """) as? [Bool]
                #expect(visible == [!blocked, !blocked, !blocked, true, true, true, true])
            }
        }
    }

    @Test("Gallery ad banners collapse while the image count, thumbnails, and comments stay visible")
    func collapsesGalleryAdSlots() async throws {
        let loader = #"<script type="application/json" src="https://adserver.juicyads.com/js/jads.js"></script>"#
        let html = """
            <!doctype html>
            <div id="details">Gallery details</div>
            <div id="asm" style="height:90px">\(loader)<ins data-width="728" data-height="90">Banner</ins></div>
            <div id="count">Image count</div>
            <div id="gdt"><img id="thumb" alt="Thumbnail"></div>
            <nav id="pages">Page 1 · Page 2</nav>
            \(loader)<ins id="footer-ad" data-width="728" data-height="90">Banner</ins>
            <div id="cdiv">Comments</div>
            <div id="mixed">Page notes<span>Visible content</span>\(loader)<ins data-width="728" data-height="90">Banner</ins></div>
            <ins id="other" data-width="728" data-height="90">Editorial addition</ins>
            """
        try await withContentRules { webView in
            for (host, blocked) in [("e-hentai.org", true), ("www.e-hentai.org", true), ("e-hentai.org.example", false)] {
                try await load(html, on: host, in: webView)
                let visible = try await webView.evaluateJavaScript("""
                    ['asm', 'footer-ad', 'details', 'count', 'thumb', 'pages', 'cdiv', 'mixed', 'other']
                        .map(id => document.getElementById(id).getClientRects().length > 0)
                    """) as? [Bool]
                #expect(visible == [!blocked, !blocked, true, true, true, true, true, true, true])
            }
        }
    }

    @Test("9GAG's Taboola slots collapse while posts, videos, and comments stay visible")
    func collapsesNineGagAdSlots() async throws {
        let html = """
            <!doctype html>
            <div class="stream-container"><div class="list-container">
              <article id="post" class="post-list-item"><video id="video" controls></video></article>
            </div></div>
            <div id="inline" class="inline-ad-container list-view"><section class="block-ad">
              <div id="jsid-ad-container-inline_ad-4"></div><div class="asc-slot-container">Billboard</div>
            </section></div>
            <section class="sidebar"><div class="sidebar-content">
              <section id="rail" class="block-ad"><div class="asc-slot-container"><div id="Desktop_RHS_Position_6-1">
                <div id="taboola-pc-right-rail-thumbnail-1" class="trc_related_container">Sponsored by Taboola</div>
              </div></div></section>
              <div id="trending">Trending tags</div>
            </div></section>
            <div id="taboola-below-article-thumbnails" class="trc_related_container">You may like</div>
            <section id="comments">Comments</section>
            """
        try await withContentRules { webView in
            for (host, blocked) in [("9gag.com", true), ("www.9gag.com", true), ("9gag.com.example", false)] {
                try await load(html, on: host, in: webView)
                let visible = try await webView.evaluateJavaScript("""
                    ['inline', 'rail', 'taboola-below-article-thumbnails', 'post', 'video', 'trending', 'comments']
                        .map(id => document.getElementById(id).getClientRects().length > 0)
                    """) as? [Bool]
                #expect(visible == [!blocked, !blocked, !blocked, true, true, true, true])
            }
        }
    }

    @Test("Taboola requests are blocked on every site, its look-alike hosts are not")
    func blocksTaboolaRequests() throws {
        let filters = NineGagAdBlocking.rules.filter { $0.actionType == "block" }.map(\.urlFilter)
        let matches = { (url: String) in
            filters.contains { url.range(of: $0, options: .regularExpression) != nil }
        }
        #expect(matches("https://cdn.taboola.com/libtrc/9gagcom/loader.js"))
        #expect(matches("https://trc.taboola.com/9gagcom/trc/3/json"))
        #expect(matches("https://images.taboolasyndication.com/x.jpg"))
        #expect(matches("https://taboola.com/"))
        #expect(!matches("https://nottaboola.com/"))
        #expect(!matches("https://9gag.com/gag/taboola.com/"))
        #expect(NineGagAdBlocking.rules.filter { $0.actionType == "block" }.allSatisfy { $0.ifDomain == nil })
    }

    @Test("GenK ad slots collapse around the article and preserve its media and related links")
    func collapsesGenKAdSlots() async throws {
        let html = """
            <!doctype html>
            <div id="admWrapsite">
            <header><div class="khw-ads-wrapper" id="mastheadAd"></div></header>
            <article id="ContentDetail">
              <p id="text">Article paragraph</p>
              <div id="admzone480457" style="height: 280px"></div>
              <figure id="media"><img alt="Editorial image"></figure>
              <div id="sponsor" class="ads_detail"><zone id="native-card">Tài trợ</zone></div>
            </article>
            <aside id="RightDetail1"><div id="divRight"><zone id="banner" style="display:block">Banner</zone></div></aside>
            <div id="adhtm2" style="min-height: 250px"><zone id="footer-banner">Banner</zone></div>
            <section id="related">Tin cùng chuyên mục</section>
            </div>
            """
        try await withContentRules { webView in
            for (host, blocked) in [("genk.vn", true), ("www.genk.vn", true), ("genk.vn.example", false)] {
                try await load(html, on: host, in: webView)
                let visible = try await webView.evaluateJavaScript("""
                    ['mastheadAd', 'admzone480457', 'sponsor', 'banner', 'adhtm2', 'text', 'media', 'related']
                        .map(id => document.getElementById(id).getClientRects().length > 0)
                    """) as? [Bool]
                #expect(visible == [!blocked, !blocked, !blocked, !blocked, !blocked, true, true, true])
                let inserted = try await webView.evaluateJavaScript("""
                    const slot = document.createElement('div');
                    slot.id = 'admzoneLate';
                    slot.style.height = '250px';
                    document.getElementById('ContentDetail').append(slot);
                    slot.getBoundingClientRect().height;
                    """) as? Int
                #expect(inserted == (blocked ? 0 : 250))
            }
        }
    }

    @Test("WebKit hides promoted rows in X and keeps ordinary posts and videos")
    func hidesOnlyPromotedRows() async throws {
        let html = """
            <!doctype html>
            <div id="promoted" data-testid="cellInnerDiv">
              <div data-testid="placementTracking"><article data-testid="tweet">Ad from starlink.com</article></div>
            </div>
            <div id="post" data-testid="cellInnerDiv">
              <article data-testid="tweet">A discussion about the words Ad from starlink.com</article>
            </div>
            <div id="video" data-testid="cellInnerDiv">
              <article data-testid="tweet"><div data-testid="placementTracking"><video></video></div></article>
            </div>
            <div id="quote" data-testid="cellInnerDiv">
              <article data-testid="tweet">
                <div data-testid="placementTracking"><article data-testid="tweet">Quoted content</article></div>
              </article>
            </div>
            """
        try await withContentRules { webView in
            for (host, hidden) in [("x.com", true), ("twitter.com", true), ("x.com.example", false)] {
                try await load(html, on: host, in: webView)
                let display = try await webView.evaluateJavaScript("""
                    ['promoted', 'post', 'video', 'quote'].map(id => getComputedStyle(document.getElementById(id)).display)
                    """) as? [String]
                #expect(display == [hidden ? "none" : "block", "block", "block", "block"])
                let inserted = try await webView.evaluateJavaScript("""
                    const later = document.getElementById('promoted').cloneNode(true);
                    later.id = 'later';
                    document.body.append(later);
                    getComputedStyle(later).display;
                    """) as? String
                #expect(inserted == (hidden ? "none" : "block"))
            }
        }
    }

    @Test("Facebook sponsorship labels and disclosure links hide only sponsored feed posts")
    func hidesFacebookSponsoredPosts() async throws {
        let html = """
            <!doctype html>
            <div id="feed" role="feed">
              <div id="sponsored" data-pagelet="FeedUnit_1"><div role="article">
                  <header><h3>ElevenLabs</h3><a aria-label="Được tài trợ" href="#">Được tài trợ</a></header>
                  <div data-ad-comet-preview="message">Black Friday</div>
              </div></div>
              <div id="disclosed" role="article"><header><a href="/ads/about/?ad_id=1">Info</a></header></div>
              <div id="regular" data-pagelet="FeedUnit_2"><div role="article">
                  <header>ElevenLabs</header>
                  <div data-ad-preview="message">
                    Read about posts marked <a href="/ads/about/?ad_id=2" aria-label="Sponsored">Sponsored</a>.
                    <video></video>
                  </div>
              </div></div>
              <article id="shared"><article><a aria-label="Sponsored" href="#">Shared link</a></article></article>
            </div>
            <article id="outside"><a href="/ads/about/?ad_id=3">About ads</a></article>
            """
        try await withContentRules { webView in
            for (host, hidden) in [("www.facebook.com", true), ("facebook.com.example", false)] {
                try await load(html, on: host, in: webView)
                let boxes = try await webView.evaluateJavaScript("""
                    ['sponsored', 'disclosed', 'regular', 'shared', 'outside']
                      .map(id => document.getElementById(id).getClientRects().length > 0)
                    """) as? [Bool]
                #expect(boxes == [!hidden, !hidden, true, true, true])
                let inserted = try await webView.evaluateJavaScript("""
                    const later = document.createElement('div');
                    later.setAttribute('role', 'article');
                    later.innerHTML = '<header><span aria-label="Sponsored">Sponsored</span></header>';
                    document.getElementById('feed').append(later);
                    getComputedStyle(later).display;
                    """) as? String
                #expect(inserted == (hidden ? "none" : "block"))
            }
        }
    }
}

@Suite("General settings")
@MainActor
struct GeneralSettingsTests {
    @Test("A homepage can be typed as a bare host")
    func homepageParsing() {
        #expect(Settings.homepageURL(from: "example.com") == URL(string: "https://example.com"))
        #expect(Settings.homepageURL(from: "http://example.com/a") == URL(string: "http://example.com/a"))
        #expect(Settings.homepageURL(from: "") == nil)
        #expect(Settings.homepageURL(from: "not a url at all") == nil)
    }

    @Test("New tabs open with the homepage only when one is set and chosen")
    func newTabTarget() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        let start = settings.searchEngine.homeURL
        // Kylmora's own start page unless told otherwise.
        #expect(settings.newTabTarget == .kylmora)
        #expect(settings.newTabURL == StartPage.url)

        settings.newTabTarget = .homepage
        // Chosen but unset falls back rather than opening nothing.
        #expect(settings.newTabURL == StartPage.url)

        settings.homepageURL = URL(string: "https://home.example/")
        #expect(settings.newTabURL == URL(string: "https://home.example/"))

        settings.newTabTarget = .startPage
        #expect(settings.newTabURL == start)
        #expect(Settings(defaults: defaults).homepageURL == URL(string: "https://home.example/"))
    }
}

@Suite("JSON formatting")
@MainActor
struct JSONFormattingTests {
    private final class LoadWaiter: NSObject, WKNavigationDelegate {
        var continuation: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            continuation?.resume()
            continuation = nil
        }
    }

    private func load(json: String, formatting: Bool) async throws -> (formatted: Bool, keys: Int) {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        settings.formatsJSON = formatting
        let formatter = JSONFormatting(settings: settings)

        let configuration = WKWebViewConfiguration()
        formatter.attach(configuration.userContentController)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let waiter = LoadWaiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiter.continuation = continuation
            webView.load(Data(json.utf8), mimeType: "application/json", characterEncodingName: "utf-8",
                         baseURL: URL(string: "https://api.example/things.json")!)
        }
        var formatted = false
        var keys = 0
        for _ in 0..<20 {
            formatted = try await webView.evaluateJavaScript("document.querySelector('.kylmora-json') !== null") as? Bool ?? false
            if formatted { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        keys = try await webView.evaluateJavaScript("document.querySelectorAll('.kylmora-json .k').length") as? Int ?? 0
        return (formatted, keys)
    }

    @Test("A JSON document is rewritten as an indented, coloured tree")
    func formatsJSONDocuments() async throws {
        let result = try await load(json: #"{"name":"Kylmora","tags":["a","b"],"nested":{"ok":true,"n":3}}"#, formatting: true)
        #expect(result.formatted)
        #expect(result.keys == 5)
    }

    @Test("Switched off, the document is left alone")
    func respectsTheSwitch() async throws {
        let result = try await load(json: #"{"name":"Kylmora"}"#, formatting: false)
        #expect(result.formatted == false)
    }

    @Test("Other user scripts survive the switch being flipped")
    func keepsOtherScripts() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        let formatter = JSONFormatting(settings: settings)
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: "window.other = 1;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        formatter.attach(controller)
        #expect(controller.userScripts.count == 2)
        settings.formatsJSON = false
        formatter.preferencesChanged()
        #expect(controller.userScripts.map(\.source) == ["window.other = 1;"])
        settings.formatsJSON = true
        formatter.preferencesChanged()
        #expect(controller.userScripts.count == 2)
    }

    @Test("The advanced switches persist")
    func advancedSwitchesPersist() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        #expect(settings.formatsJSON)
        settings.formatsJSON = false
        let again = Settings(defaults: defaults)
        #expect(again.formatsJSON == false)
    }
}

@Suite("Privacy pane machinery")
struct PrivacyMachineryTests {
    @Test("Tracking parameters come off and everything else stays")
    func stripsTrackers() {
        let url = URL(string: "https://shop.example/item?id=42&utm_source=mail&fbclid=abc&colour=red")!
        let cleaned = TrackingParameters.cleaned(url)
        #expect(cleaned?.absoluteString == "https://shop.example/item?id=42&colour=red")
        #expect(TrackingParameters.cleaned(URL(string: "https://shop.example/item?id=42")!) == nil)
        #expect(TrackingParameters.cleaned(URL(string: "https://shop.example/?gclid=1")!)?.absoluteString == "https://shop.example/")
    }

    @Test("Tracker removal follows the space it is in")
    func removalScopes() {
        #expect(TrackerRemoval.never.applies(isPrivate: true) == false)
        #expect(TrackerRemoval.privateOnly.applies(isPrivate: true))
        #expect(TrackerRemoval.privateOnly.applies(isPrivate: false) == false)
        #expect(TrackerRemoval.always.applies(isPrivate: false))
    }

    @Test("Cookie deletion is due on the schedule, and never when manual")
    func cookieSchedule() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(CookieDeletion.manually.isDue(lastDeletion: nil, now: now) == false)
        #expect(CookieDeletion.onQuit.isDue(lastDeletion: now, now: now))
        #expect(CookieDeletion.afterDay.isDue(lastDeletion: nil, now: now))
        #expect(CookieDeletion.afterDay.isDue(lastDeletion: now.addingTimeInterval(-3600), now: now) == false)
        #expect(CookieDeletion.afterDay.isDue(lastDeletion: now.addingTimeInterval(-90_000), now: now))
        #expect(CookieDeletion.afterWeek.isDue(lastDeletion: now.addingTimeInterval(-6 * 86_400), now: now) == false)
    }

    @Test("History retention gives a cutoff, and manual gives none")
    func retentionCutoff() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(HistoryRetention.manually.cutoff(now: now) == nil)
        #expect(HistoryRetention.threeMonths.cutoff(now: now) == now.addingTimeInterval(-90 * 86_400))
    }

    @Test("Old visits are pruned and recent ones kept")
    func prunesHistory() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kylmora-history-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let database = try BrowserDatabase(path: file)
        let now = Date()
        try await database.recordVisit(url: URL(string: "https://old.example/")!, title: "Old", key: "old.example", at: now.addingTimeInterval(-100 * 86_400))
        try await database.recordVisit(url: URL(string: "https://new.example/")!, title: "New", key: "new.example", at: now)
        try await database.deleteHistory(before: HistoryRetention.threeMonths.cutoff(now: now)!)
        let remaining = try await database.recentHistory()
        #expect(remaining.map(\.key) == ["new.example"])
    }

    @Test("The custom user agent reaches a site set to Custom, and an empty one leaves WebKit's")
    @MainActor func customUserAgent() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        let file = FileManager.default.temporaryDirectory.appending(path: "kylmora-sites-\(UUID().uuidString).json")
        let sites = SiteSettings(file: file, settings: settings)
        sites.update { $0.set("custom", for: "site.example", in: .userAgent) }
        #expect(sites.userAgent(for: URL(string: "https://site.example/")) == nil)
        settings.customUserAgent = "  KylmoraBot/1.0  "
        #expect(sites.userAgent(for: URL(string: "https://site.example/")) == "KylmoraBot/1.0")
    }

    @Test("The privacy settings persist")
    @MainActor func privacySettingsPersist() {
        let defaults = UserDefaults(suiteName: "kylmora.tests.\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)
        #expect(settings.trackerRemoval == .privateOnly)
        #expect(settings.historyRetention == .manually)
        #expect(settings.cookieDeletion == .manually)
        #expect(settings.crashReportPolicy == .ask)
        #expect(settings.autoUpdatesFilterLists)
        settings.trackerRemoval = .always
        settings.historyRetention = .month
        settings.cookieDeletion = .afterWeek
        settings.historyDisabled = true
        settings.crashReportPolicy = .never
        settings.autoUpdatesFilterLists = false
        let again = Settings(defaults: defaults)
        #expect(again.trackerRemoval == .always)
        #expect(again.historyRetention == .month)
        #expect(again.cookieDeletion == .afterWeek)
        #expect(again.historyDisabled)
        #expect(again.crashReportPolicy == .never)
        #expect(again.autoUpdatesFilterLists == false)
    }
}
